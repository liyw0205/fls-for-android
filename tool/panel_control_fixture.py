"""Exercise explicit control against disposable, real HTTP owner processes."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import threading
import time
from unittest.mock import patch


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--backend", required=True, type=Path)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--worker", action="store_true")
    parser.add_argument("--port", type=int)
    parser.add_argument("--recovery-case", choices=("normal", "lost", "terminal", "missing", "corrupt", "legacy"))
    parser.add_argument("--reader", action="store_true")
    parser.add_argument("--dispatcher")
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    sys.path[:0] = [str(backend), str(backend / "tests")]
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    if args.dispatcher:
        from fls_manager import panel_control
        save = panel_control._save

        def save_record(row):
            if row["phase"] in {"start_returned", "owner_released", "unknown"}:
                raise OSError("injected terminal write failure after owner release")
            return save(row)

        with patch.object(panel_control, "_save", save_record):
            panel_control.dispatch_request(args.dispatcher)
        return

    if args.worker:
        from fls_manager.paths import BASE_DIR
        from fls_manager.instance_lock import acquire_instance_lock, release_instance_lock
        from fls_manager.instance_identity import register_instance
        descriptor = None if args.reader else acquire_instance_lock()
        if descriptor is None and not args.reader:
            raise RuntimeError("Fixture instance already owned")
        try:
            instance = {"boot_id": "reader"} if args.reader else register_instance(descriptor)
            with patch("fls_manager.app.dispatch_frontend_open_event"):
                app = load_app()

            @app.before_request
            def record_request():
                with (BASE_DIR / "requests.jsonl").open("a", encoding="ascii") as stream:
                    stream.write(json.dumps({"method": request.method, "path": request.path}) + "\n")
                if (BASE_DIR / "query-only").exists():
                    if request.method != "GET" or not (
                        request.path == "/api/about/native/installation"
                        or request.path.startswith("/api/about/native/control-requests/")
                    ):
                        raise AssertionError("Recovery must only query installation and original ID")

            from fls_manager import panel_control
            if args.recovery_case == "terminal" and not args.reader:
                def launch(row):
                    from fls_manager.daemon_log import _detached_options
                    child = subprocess.Popen([
                        sys.executable, str(Path(__file__).resolve()), "--backend", str(backend),
                        "--revision", args.revision, "--dispatcher", row["request_id"],
                    ], cwd=str(BASE_DIR), env=dict(os.environ), stdin=subprocess.DEVNULL,
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **_detached_options())
                    threading.Thread(target=child.wait, daemon=True).start()
                panel_control._launch_dispatcher = launch

            if args.recovery_case:
                @app.after_request
                def lose_response(response):
                    if (request.method == "POST" and request.path == "/api/about/native/control-requests"
                            and response.status_code == 202 and args.recovery_case != "normal"):
                        response.set_data(json.dumps({"ok": False, "msg": "Control reply lost after acceptance"}))
                        response.status_code = 503
                    return response

            # Reads of the saved request must never launch a control command or Git.
            from fls_manager import source_update
            def forbid_query_execution():
                if (BASE_DIR / "query-only").exists():
                    with (BASE_DIR / "forbidden-executions").open("a", encoding="ascii") as stream:
                        stream.write("execution\n")
                    raise AssertionError("Recovery GET attempted an execution")
            launch_control = panel_control._launch_dispatcher
            def guarded_launch(row):
                forbid_query_execution()
                return launch_control(row)
            panel_control._launch_dispatcher = guarded_launch
            run_git = source_update.SourceOperation.run_git
            def guarded_git(*values, **options):
                forbid_query_execution()
                return run_git(*values, **options)
            source_update.SourceOperation.run_git = guarded_git
            start_panel = panel_control._start_panel
            def guarded_start(*values, **options):
                forbid_query_execution()
                return start_panel(*values, **options)
            panel_control._start_panel = guarded_start

            server = make_server("127.0.0.1", args.port, DispatcherMiddleware(
                Flask("control-prefix"), {"/control-pair": app}), request_handler=QuietHandler)
            pending = BASE_DIR / (".ready-" + instance["boot_id"] + ".tmp")
            pending.write_text(json.dumps(instance), encoding="ascii")
            os.replace(pending, BASE_DIR / ("ready-" + instance["boot_id"]))
            server.serve_forever()
        finally:
            if descriptor is not None:
                release_instance_lock(descriptor)
        return

    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Control fixture backend revision mismatch")
    subprocess.run(["git", "-C", str(backend), "diff", "--exit-code", "HEAD", "--", "fls_manager"], check=True)
    if args.recovery_case == "legacy":
        with isolated_fls_env(token="control-fixture-token"):
            with patch("fls_manager.app.dispatch_frontend_open_event"):
                app = load_app()
            calls = []
            @app.before_request
            def legacy_request():
                calls.append({"method": request.method, "path": request.path})
            evidence_app = Flask("control-legacy-evidence")
            @evidence_app.get("/evidence")
            def legacy_evidence():
                return jsonify(requests=calls)
            server = make_server("127.0.0.1", 0, DispatcherMiddleware(
                evidence_app, {"/control-pair": app}), request_handler=QuietHandler)
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            print(json.dumps({"control_ready": True, "revision": actual,
                              "base_url": f"http://127.0.0.1:{server.server_port}/control-pair",
                              "evidence_url": f"http://127.0.0.1:{server.server_port}/evidence"}), flush=True)
            try:
                sys.stdin.readline()
            finally:
                server.shutdown()
                server.server_close()
                thread.join(5)
        return
    with isolated_fls_env(token="control-fixture-token") as base:
        from fls_manager import panel_control
        with socket.socket() as reservation:
            reservation.bind(("127.0.0.1", 0))
            port = reservation.getsockname()[1]
        script = base / ("fls.bat" if os.name == "nt" else "fls.sh")
        # The real detached dispatcher executes only this harmless signal script.
        # Its coordinator launches and tracks the replacement fixture process.
        script.write_text("@echo off\r\necho start>>start-count\r\n" if os.name == "nt"
                          else "#!/bin/sh\nprintf 'start\\n' >> start-count\n", encoding="ascii")
        processes, instances = [], []
        stopped = threading.Event()
        failures = []
        recovery_state = {"ready": False, "original": None, "snapshots": {}}

        def start_owner(*, reader=False):
            known = set(base.glob("ready-*"))
            process = subprocess.Popen([
                sys.executable, str(Path(__file__).resolve()), "--backend", str(backend),
                "--revision", actual, "--worker", "--port", str(port),
                *(["--recovery-case", args.recovery_case] if args.recovery_case else []),
                *(["--reader"] if reader else []),
            ], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            processes.append(process)
            deadline = time.monotonic() + 15
            while not stopped.wait(0.02):
                ready = set(base.glob("ready-*")) - known
                if ready:
                    instance = json.loads(next(iter(ready)).read_text(encoding="ascii"))
                    if not reader:
                        instances.append(instance)
                    return
                if process.poll() is not None or time.monotonic() >= deadline:
                    raise RuntimeError("Fixture owner failed to serve")

        def replacement():
            try:
                while not stopped.wait(0.02):
                    if args.recovery_case:
                        if processes[0].poll() is None or panel_control._held(panel_control.DISPATCH):
                            continue
                        paths = list(panel_control.STORE.glob("request-*.json"))
                        if len(paths) != 1:
                            raise RuntimeError("Missing original control record")
                        receipt = paths[0]
                        row = panel_control.get_request(receipt.stem.removeprefix("request-"))
                        recovery_state["original"] = row
                        if args.recovery_case == "missing":
                            receipt.unlink()
                        elif args.recovery_case == "corrupt":
                            payload = json.loads(receipt.read_text(encoding="ascii"))
                            payload["signature"] = "0" * 64
                            receipt.write_text(json.dumps(payload), encoding="ascii")
                        recovery_state["snapshots"] = {
                            path.name: hashlib.sha256(path.read_bytes()).hexdigest()
                            for path in panel_control.STORE.glob("request-*.json")
                        }
                        (base / "query-only").touch()
                        start_owner(reader=row["action"] == "stop")
                        recovery_state["ready"] = True
                        return
                    if (base / "start-count").exists() and processes[0].poll() is not None:
                        start_owner()
                        return
            except Exception as exc:
                failures.append(type(exc).__name__)

        evidence_app = Flask("control-evidence")

        @evidence_app.get("/evidence")
        def evidence():
            log = base / "requests.jsonl"
            calls = [json.loads(line) for line in log.read_text(encoding="ascii").splitlines()] if log.exists() else []
            records = []
            for receipt in panel_control.STORE.glob("request-*.json"):
                try:
                    records.append(panel_control.get_request(receipt.stem.removeprefix("request-")))
                except panel_control.ControlError as error:
                    records.append({"error": error.code})
            count = base / "start-count"
            snapshots = {path.name: hashlib.sha256(path.read_bytes()).hexdigest()
                         for path in panel_control.STORE.glob("request-*.json")}
            return jsonify(requests=calls, instances=instances, operations=records,
                           starts=len(count.read_text().splitlines()) if count.exists() else 0,
                           original_exit=processes[0].poll(), failures=failures,
                           recovery_ready=recovery_state["ready"], original=recovery_state["original"],
                           forbidden_executions=(base / "forbidden-executions").exists(),
                           saved_bytes=recovery_state["snapshots"], current_bytes=snapshots)

        coordinator = None
        server = None
        try:
            start_owner()
            coordinator = threading.Thread(target=replacement, daemon=True)
            coordinator.start()
            server = make_server("127.0.0.1", 0, evidence_app, request_handler=QuietHandler)
            serving = threading.Thread(target=server.serve_forever, daemon=True)
            serving.start()
            print(json.dumps({"control_ready": True, "revision": actual,
                              "base_url": f"http://127.0.0.1:{port}/control-pair",
                              "evidence_url": f"http://127.0.0.1:{server.server_port}/evidence"}), flush=True)
            sys.stdin.readline()
        finally:
            stopped.set()
            if coordinator is not None:
                coordinator.join(20)
                if coordinator.is_alive():
                    raise RuntimeError("Fixture coordinator did not stop")
            if server is not None:
                server.shutdown()
                server.server_close()
                serving.join(5)
            for process in processes:
                if process.poll() is None:
                    process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=5)
            # The request's dispatcher is independently owned; let it release
            # its tracked lease before removing this temporary root.
            deadline = time.monotonic() + 5
            while panel_control._held(panel_control.DISPATCH) and time.monotonic() < deadline:
                time.sleep(0.02)
            if panel_control._held(panel_control.DISPATCH):
                raise RuntimeError("Fixture control dispatcher did not stop")
            if failures:
                raise RuntimeError("Fixture replacement failed")


if __name__ == "__main__":
    main()
