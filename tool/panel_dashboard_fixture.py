"""Serve the pinned overview API against isolated business data."""

import argparse
from collections import namedtuple
from contextlib import ExitStack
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
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Dashboard fixture backend revision mismatch")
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

    with isolated_fls_env(token="dashboard-fixture-token") as base, ExitStack() as stack:
        from fls_manager import models
        from fls_manager.routes import dashboard

        models.save_tasks([
            {"id": "daily", "name": "Daily", "command": "python daily.py", "enabled": True},
            {"id": "archive", "name": "Archive", "command": "python archive.py", "enabled": False},
        ])
        models.save_task_history([
            {"id": f"incident-{i}", "task_id": "daily", "task_name": "Daily token=fixture-private-token",
             "status": ("failed", "timeout", "start_failed", "unknown", "success")[i % 5],
             "start_at": f"2026-11-29 12:{i:02}:00", "duration_seconds": 15,
             "command": "private-command", "log_file": "/private/log", "env": {"SECRET": "drop"},
             "message": "private raw error /private/log token=fixture-private-token"}
            for i in range(15, 0, -1)
        ])
        usage = namedtuple("Usage", "total used free")
        stack.enter_context(patch.object(dashboard, "read_mem_info", return_value={"MemTotal": 8192, "MemAvailable": 0}))
        stack.enter_context(patch.object(dashboard.shutil, "disk_usage", return_value=usage(10000, 4000, 5000)))
        stack.enter_context(patch.object(dashboard, "get_process_rss", return_value=1234))
        stack.enter_context(patch.object(dashboard, "get_load_avg_text", return_value="1 / 2 / 3"))
        app = load_app()
        calls = []

        def snapshot():
            return {str(path.relative_to(base)): path.read_bytes() for path in (base / "data").rglob("*.json")}

        before = snapshot()

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        control = Flask("dashboard-evidence")

        @control.get("/evidence")
        def evidence():
            return jsonify(requests=list(calls), json_unchanged=before == snapshot())

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/dashboard-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        print(json.dumps({"dashboard_ready": True, "revision": actual,
                          "base_url": f"http://127.0.0.1:{server.server_port}/dashboard-pair",
                          "evidence_url": f"http://127.0.0.1:{server.server_port}/evidence"}), flush=True)
        try:
            sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError("Dashboard HTTP worker did not stop")


if __name__ == "__main__":
    main()
