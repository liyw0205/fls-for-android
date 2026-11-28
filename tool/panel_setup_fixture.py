"""Serve a pinned, unconfigured FLS against temporary data on loopback only."""

import argparse
import json
from pathlib import Path
import subprocess
import sys
import threading


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--backend", required=True, type=Path)
    parser.add_argument("--revision", required=True)
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Setup fixture backend revision mismatch")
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

    with isolated_fls_env() as base:
        app = load_app()
        requests = []

        @app.before_request
        def record_request():
            # Record method/path only, never request bodies or credentials.
            requests.append({"method": request.method, "path": request.path})

        control = Flask("setup-evidence")

        @control.get("/evidence")
        def evidence():
            from fls_manager.config import initial_setup_required
            return jsonify(requests=requests, configured=not initial_setup_required())

        application = DispatcherMiddleware(control, {"/setup-pair": app})
        server = make_server("127.0.0.1", 0, application, request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        print(json.dumps({"setup_ready": True, "revision": actual,
                          "base_url": f"http://127.0.0.1:{server.server_port}/setup-pair",
                          "evidence_url": f"http://127.0.0.1:{server.server_port}/evidence",
                          "base_dir": str(base)}), flush=True)
        try:
            sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError("Setup fixture worker did not stop")


if __name__ == "__main__":
    main()
