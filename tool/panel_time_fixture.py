"""Serve a pinned backend with temporary time data and deterministic samples."""

import argparse
from contextlib import ExitStack
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import threading
from unittest.mock import patch


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--backend", required=True, type=Path)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--recovery-case", choices=("normal", "lost", "terminal", "missing", "corrupt", "legacy"))
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Time fixture backend revision mismatch")
    subprocess.run(["git", "-C", str(backend), "diff", "--exit-code", "HEAD", "--", "fls_manager"], check=True)
    sys.path.insert(0, str(backend / "tests"))
    sys.path.insert(0, str(backend))
    sys.dont_write_bytecode = True
    if args.recovery_case:
        return serve_recovery(args.recovery_case, actual)
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token="time-fixture-token") as base, ExitStack() as stack:
        from fls_manager.config import save_config, load_config
        from fls_manager import time_jobs

        save_config({"timezone_offset_hours": 0, "panel_time_offset_seconds": 300,
                     "fixture_extension": {"keep": True}})
        counts = {"samples": 0, "saves": 0, "applies": 0}
        calls = []
        lock = threading.Lock()
        original_save = time_jobs.save_config

        def sample():
            with lock:
                counts["samples"] += 1
            return datetime.now(timezone.utc)

        def save(values):
            with lock:
                counts["saves"] += 1
            return original_save(values)

        def apply():
            with lock:
                counts["applies"] += 1
                first = counts["applies"] == 1
            if first:
                raise RuntimeError("fixture scheduler failure")

        stack.enter_context(patch.object(time_jobs, "fetch_network_utc_time_supervised", side_effect=sample))
        stack.enter_context(patch.object(time_jobs, "save_config", side_effect=save))
        stack.enter_context(patch("fls_manager.scheduler.reload_scheduler", side_effect=apply))
        app = load_app()
        dropped = {"value": False}

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def lose_first_response(response):
            if request.method == "POST" and request.path == "/api/about/native/time-requests" and not dropped["value"]:
                dropped["value"] = True
                response = jsonify(ok=False, msg="fixture response lost")
                response.status_code = 503
            return response

        control = Flask("time-evidence")

        @control.get("/evidence")
        def evidence():
            cfg = load_config()
            with lock:
                counts_copy = dict(counts)
            return jsonify(counts=counts_copy, requests=list(calls),
                           extension_preserved=cfg["fixture_extension"] == {"keep": True},
                           timezone_offset_hours=cfg["timezone_offset_hours"],
                           jobs=time_jobs.list_requests()["items"])

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/time-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        print(json.dumps({"time_ready": True, "revision": actual,
                          "base_url": f"http://127.0.0.1:{server.server_port}/time-pair",
                          "evidence_url": f"http://127.0.0.1:{server.server_port}/evidence"}), flush=True)
        try:
            sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            for thread in threading.enumerate():
                if thread.name.startswith("fls-about-time-"):
                    thread.join(20)
                    if thread.is_alive():
                        raise RuntimeError("Time job outlived fixture")
            if worker.is_alive():
                raise RuntimeError("Time HTTP worker did not stop")


def serve_recovery(case, revision):
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token="time-fixture-token"), ExitStack() as stack:
        calls, failures = [], []
        counts = {"samples": 0, "saves": 0, "applies": 0}
        state = {"ready": False, "saved_bytes": None, "path": None}
        if case != "legacy":
            from fls_manager import time_jobs
            from fls_manager.config import save_config
            save_config({"timezone_offset_hours": 0, "panel_time_offset_seconds": 300})
            original_save, original_record = time_jobs.save_config, time_jobs._save

            def allowed(name):
                if state["ready"]:
                    failures.append(name)
                    raise AssertionError("Read-only recovery executed " + name)
                counts[name] += 1

            def sample():
                allowed("samples")
                return datetime.now(timezone.utc)

            def save(values):
                allowed("saves")
                return original_save(values)

            def apply():
                allowed("applies")

            def record(row):
                state["request_id"] = row["request_id"]
                if state["ready"]:
                    failures.append("record")
                    raise AssertionError("Recovery rewrote original record")
                if case == "terminal" and row["phase"] in ("completed", "unknown"):
                    raise OSError("Fixture terminal persistence lost after effect")
                return original_record(row)

            stack.enter_context(patch.object(time_jobs, "fetch_network_utc_time_supervised", side_effect=sample))
            stack.enter_context(patch.object(time_jobs, "save_config", side_effect=save))
            stack.enter_context(patch.object(time_jobs, "_save", side_effect=record))
            stack.enter_context(patch("fls_manager.scheduler.reload_scheduler", side_effect=apply))

        app = load_app()

        @app.before_request
        def record_call():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def complete_submission(response):
            if request.method != "POST" or request.path != "/api/about/native/time-requests":
                return response
            if response.status_code != 202:
                return response
            for thread in threading.enumerate():
                if thread.name.startswith("fls-about-time-"):
                    thread.join(20)
                    if thread.is_alive():
                        raise RuntimeError("Time operation did not finish")
            request_id = state["request_id"]
            path = time_jobs.STORE / ("request-" + request_id + ".json")
            if case == "missing":
                path.unlink()
            elif case == "corrupt":
                path.write_bytes(b'{"fixture":"bad signed record"}')
            state["path"] = path
            state["saved_bytes"] = hashlib.sha256(path.read_bytes()).hexdigest() if path.exists() else None
            # Change current settings independently; original GET must keep its own result.
            save_config({"timezone_offset_hours": -7, "panel_time_offset_seconds": 999})
            state["ready"] = True
            if case != "normal":
                response = jsonify(ok=False, msg="Fixture reply lost after effect")
                response.status_code = 503
            return response

        control = Flask("time-recovery-evidence")

        @control.get("/evidence")
        def evidence():
            path = state["path"]
            return jsonify(requests=list(calls), counts=dict(counts), failures=list(failures),
                           recovery_ready=state["ready"], saved_bytes=state["saved_bytes"],
                           current_bytes=hashlib.sha256(path.read_bytes()).hexdigest() if path and path.exists() else None)

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/time-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        print(json.dumps({"time_ready": True, "revision": revision,
                          "base_url": f"http://127.0.0.1:{server.server_port}/time-pair",
                          "evidence_url": f"http://127.0.0.1:{server.server_port}/evidence"}), flush=True)
        try:
            sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError("Time recovery HTTP worker did not stop")


if __name__ == "__main__":
    main()
