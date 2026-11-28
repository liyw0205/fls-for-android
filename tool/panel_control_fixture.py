"""Exercise explicit control against disposable, real HTTP owner processes."""

import argparse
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

    if args.worker:
        from fls_manager.paths import BASE_DIR
        from fls_manager.instance_lock import acquire_instance_lock, release_instance_lock
        from fls_manager.instance_identity import register_instance
        descriptor = acquire_instance_lock()
        if descriptor is None:
            raise RuntimeError("Fixture instance already owned")
        try:
            instance = register_instance(descriptor)
            with patch("fls_manager.app.dispatch_frontend_open_event"):
                app = load_app()

            @app.before_request
            def record_request():
                with (BASE_DIR / "requests.jsonl").open("a", encoding="ascii") as stream:
                    stream.write(json.dumps({"method": request.method, "path": request.path}) + "\n")

            server = make_server("127.0.0.1", args.port, DispatcherMiddleware(
                Flask("control-prefix"), {"/control-pair": app}), request_handler=QuietHandler)
            pending = BASE_DIR / (".ready-" + instance["boot_id"] + ".tmp")
            pending.write_text(json.dumps(instance), encoding="ascii")
            os.replace(pending, BASE_DIR / ("ready-" + instance["boot_id"]))
            server.serve_forever()
        finally:
            release_instance_lock(descriptor)
        return

    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Control fixture backend revision mismatch")
    subprocess.run(["git", "-C", str(backend), "diff", "--exit-code", "HEAD", "--", "fls_manager"], check=True)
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

        def start_owner():
            known = set(base.glob("ready-*"))
            process = subprocess.Popen([
                sys.executable, str(Path(__file__).resolve()), "--backend", str(backend),
                "--revision", actual, "--worker", "--port", str(port),
            ], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            processes.append(process)
            deadline = time.monotonic() + 15
            while not stopped.wait(0.02):
                ready = set(base.glob("ready-*")) - known
                if ready:
                    instance = json.loads(next(iter(ready)).read_text(encoding="ascii"))
                    instances.append(instance)
                    return
                if process.poll() is not None or time.monotonic() >= deadline:
                    raise RuntimeError("Fixture owner failed to serve")

        def replacement():
            try:
                while not stopped.wait(0.02):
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
                records.append(panel_control.get_request(receipt.stem.removeprefix("request-")))
            count = base / "start-count"
            return jsonify(requests=calls, instances=instances, operations=records,
                           starts=len(count.read_text().splitlines()) if count.exists() else 0,
                           original_exit=processes[0].poll(), failures=failures)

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
