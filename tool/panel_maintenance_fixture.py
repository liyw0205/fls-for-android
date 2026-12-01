"""Serve the exact backend with a disposable source repository on loopback."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import subprocess
import sys
import threading
import tempfile
import time


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--backend", required=True, type=Path)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--source-jobs", action="store_true")
    parser.add_argument("--recovery-case", choices=("normal", "lost", "terminal", "missing", "corrupt"))
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Maintenance fixture backend revision mismatch")
    subprocess.run(["git", "-C", str(backend), "diff", "--exit-code", "HEAD", "--", "fls_manager"], check=True)
    sys.path.insert(0, str(backend / "tests"))
    sys.path.insert(0, str(backend))
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token="maintenance-fixture-token") as base, ExitStack() as startup:
        def git(*values):
            return subprocess.check_output(["git", "-C", str(base), *values], stderr=subprocess.DEVNULL, text=True).strip()

        git("init", "-q")
        git("config", "user.email", "fixture@example.invalid")
        git("config", "user.name", "Fixture")
        for index in range(12):
            (base / "source.txt").write_text(str(index), encoding="utf-8")
            git("add", "source.txt")
            git("commit", "-q", "-m", f"Local source {index}")
        head = git("rev-parse", "HEAD")
        target = git("rev-parse", "HEAD~1")
        remote = str(base)
        if args.recovery_case:
            remote = startup.enter_context(tempfile.TemporaryDirectory(prefix="source-recovery-remote-"))
            subprocess.run(["git", "clone", "-q", "--bare", str(base), remote], check=True)
        git("remote", "add", "origin", remote if args.source_jobs else "disabled://private.invalid/not-accessed")
        if not args.source_jobs:
            (base / "source.txt").write_text("user changes", encoding="utf-8")
        (base / "version.json").write_text(json.dumps({"version": "startup-fixture", "versionCode": 17}), encoding="utf-8")
        index_before = (base / ".git" / "index").read_bytes()
        from fls_manager.instance_lock import acquire_instance_lock, release_instance_lock
        from fls_manager.instance_identity import register_instance
        descriptor = acquire_instance_lock()
        if descriptor is None:
            raise RuntimeError("Fixture instance lock is busy")
        startup.callback(release_instance_lock, descriptor)
        instance = register_instance(descriptor)
        marker = base / ".fls-instance.json"
        marker_before = marker.read_bytes(), marker.stat().st_mtime_ns
        app = load_app()
        (base / "version.json").write_text(json.dumps({"version": "source-fixture", "versionCode": 18}), encoding="utf-8")
        calls, commands, source_commands, violations = [], [], [], []
        sealed, saved_files, changed_head = False, None, None
        from fls_manager import service_info, source_update, source_jobs
        save = source_jobs._save

        def save_record(row):
            if args.recovery_case == "terminal" and row["status"] == "succeeded":
                raise OSError("terminal checkpoint lost after source effect")
            return save(row)
        if args.recovery_case:
            source_jobs._save = save_record

        def files():
            return {path.name: path.read_bytes() for path in source_jobs.STORE.iterdir()}
        read_git = service_info._read_git

        def record(args, deadline):
            if sealed:
                violations.append("metadata")
                raise AssertionError("Recovery query executed metadata Git")
            commands.append(args[0])
            return read_git(args, deadline)
        service_info._read_git = record
        run_git = source_update.SourceOperation.run_git

        def source_record(operation, values, **kwargs):
            if sealed:
                violations.append("source")
                raise AssertionError("Recovery query executed source Git")
            source_commands.append(values[0])
            return run_git(operation, values, **kwargs)
        source_update.SourceOperation.run_git = source_record

        @app.before_request
        def record_request():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def capture_submission(response):
            nonlocal sealed, saved_files, changed_head
            if not args.recovery_case or request.method != "POST" or request.path != "/api/about/native/source-jobs":
                return response
            payload = response.get_json(silent=True)
            if response.status_code not in {200, 202} or not payload or "job" not in payload:
                raise RuntimeError("Recovery fixture submission was not accepted")
            request_id = payload["job"]["request_id"]
            deadline = time.monotonic() + 15
            while source_jobs._held(source_jobs.STORE / ("owner-" + request_id + ".lock")):
                if time.monotonic() >= deadline:
                    raise RuntimeError("Recovery fixture job did not release owner")
                time.sleep(0.01)
            changed_head = git("rev-parse", "HEAD")
            git("checkout", "-q", "--detach", head)
            path = source_jobs.STORE / ("request-" + request_id + ".json")
            if args.recovery_case == "missing":
                path.unlink()
            elif args.recovery_case == "corrupt":
                path.write_bytes(b'{"signature":"corrupt"}')
            saved_files = files()
            sealed = True
            if args.recovery_case in {"lost", "terminal", "missing", "corrupt"}:
                return app.response_class("reply lost after execution", status=502)
            return response

        control = Flask("maintenance-evidence")

        @control.get("/evidence")
        def evidence():
            return jsonify(requests=calls, commands=commands, source_commands=source_commands,
                           violations=violations, checkpoint_files_unchanged=saved_files is not None and saved_files == files(),
                           executed_head=changed_head,
                           instance=instance,
                           instance_marker_unchanged=(marker.read_bytes(), marker.stat().st_mtime_ns) == marker_before,
                           head=git("rev-parse", "HEAD"), source_value=(base / "source.txt").read_text(encoding="utf-8"),
                           source_unchanged=(base / "source.txt").read_text(encoding="utf-8") == "user changes",
                           index_unchanged=(base / ".git" / "index").read_bytes() == index_before)

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/maintenance-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        print(json.dumps({"maintenance_ready": True, "revision": actual,
                          "base_url": f"http://127.0.0.1:{server.server_port}/maintenance-pair",
                          "head": head, "target": target,
                          "evidence_url": f"http://127.0.0.1:{server.server_port}/evidence"}), flush=True)
        try:
            sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError("Maintenance fixture worker did not stop")


if __name__ == "__main__":
    main()
