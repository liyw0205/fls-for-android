"""Serve exact task save contracts with isolated data and lost write replies."""

import argparse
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
    parser.add_argument("--legacy", action="store_true")
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Task save fixture backend revision mismatch")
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

    with isolated_fls_env(token=None) as base, ExitStack() as overrides:
        app = load_app()
        from fls_manager import models
        from fls_manager.config import save_config
        save_config({"admin_token": "task-save-fixture-token"})
        calls, reloads, originals, legacy_protocol = [], [], {}, []

        def unexpected(*args, **kwargs):
            raise AssertionError("Task save recovery performed a live read, mutation or external I/O")

        def reload():
            reloads.append(len(reloads) + 1)
            if len(reloads) == 2 and not args.legacy:
                raise RuntimeError("controlled scheduler failure")

        overrides.enter_context(patch("fls_manager.routes.tasks.pages.reload_scheduler", side_effect=reload))
        overrides.enter_context(patch("fls_manager.notify.send_one", side_effect=unexpected))
        overrides.enter_context(patch("fls_manager.task_runner.run_task_now", side_effect=unexpected))
        overrides.enter_context(patch("requests.sessions.Session.request", side_effect=unexpected))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})
            if args.legacy and request.method in ("POST", "PUT") and request.path.startswith("/api/tasks"):
                body = request.get_json()
                legacy_protocol.append({"method": request.method,
                    "record_result": "record_result" in body, "request_id": "request_id" in body})

        @app.after_request
        def lose_reply(response):
            if not args.legacy and request.method in ("POST", "PUT") and request.path.startswith("/api/tasks"):
                for path in (base / "data/task_save_requests").glob("*.json"):
                    originals.setdefault(str(path), path.read_bytes())
                response = jsonify(ok=False, msg="fixture reply lost after save")
                response.status_code = 503
            return response

        control = Flask("task-save-evidence")
        removed = False

        @control.post("/remove-tasks")
        def remove_tasks():
            nonlocal removed
            if args.legacy:
                return jsonify(ok=False), 409
            from fls_manager import task_saves
            models.save_tasks([])
            removed = True
            overrides.enter_context(patch.object(task_saves, "save_task", side_effect=unexpected))
            overrides.enter_context(patch.object(task_saves, "_write", side_effect=unexpected))
            overrides.enter_context(patch("fls_manager.routes.tasks.pages.load_tasks", side_effect=unexpected))
            overrides.enter_context(patch.object(models, "load_tasks", side_effect=unexpected))
            overrides.enter_context(patch.object(models, "mutate_tasks", side_effect=unexpected))
            return jsonify(ok=True)

        @control.get("/evidence")
        def evidence():
            return jsonify(requests=list(calls), reloads=list(reloads), tasks_removed=removed,
                legacy_protocol=list(legacy_protocol),
                legacy_commands=[task["command"] for task in models.load_tasks()] if args.legacy else [],
                receipt_count=len(originals),
                receipt_bytes_unchanged=all(Path(path).read_bytes() == raw for path, raw in originals.items()),
                receipts_without_drafts=all(all(secret not in raw for secret in
                    (b"private.py", b"SECRET", b"private-value", b"private-name", b"later.py")) for raw in originals.values()))

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/task-save-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        origin = f"http://127.0.0.1:{server.server_port}"
        print(json.dumps({"task_save_ready": True, "revision": actual,
            "base_url": origin + "/task-save-pair", "remove_url": origin + "/remove-tasks",
            "evidence_url": origin + "/evidence"}), flush=True)
        try:
            sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError("Task save fixture did not stop")


if __name__ == "__main__":
    main()
