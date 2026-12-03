"""Serve recorded history logs from an exact backend using disposable data."""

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
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("History log backend revision mismatch")
    subprocess.run(["git", "-C", str(backend), "diff", "--exit-code", "HEAD", "--", "fls_manager"], check=True)
    sys.path.insert(0, str(backend / "tests"))
    sys.path.insert(0, str(backend))
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app
    from test_bulk_workflows import sample_task

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token=None) as base, ExitStack() as overrides:
        app = load_app()
        from fls_manager.config import save_config
        from fls_manager import models
        save_config({"admin_token": "history-log-fixture-token"})
        name = "previous run.log"
        text = "recorded previous run\ntoken=super-secret\nWARNING previous retry\n"
        logfile = base / "log" / name
        logfile.write_text(text, encoding="utf-8")
        (base / "log" / "current.log").write_text("different current log\n", encoding="utf-8")
        models.save_tasks([sample_task("daily", name="每日历史任务")])
        models.save_task_history([
            {"id": "old", "task_id": "daily", "task_name": "每日历史任务", "status": "success",
             "start_at": "2026-12-02 08:00:00", "duration_seconds": 3, "log_file": str(logfile)},
            {"id": "current", "task_id": "daily", "task_name": "最新运行", "status": "success",
             "start_at": "2026-12-03 08:00:00", "duration_seconds": 2,
             "log_file": str(base / "log" / "current.log")},
        ])
        tasks = models.load_tasks()
        history = models.load_task_history()
        logs = {path.name: path.read_bytes() for path in (base / "log").iterdir() if path.is_file()}
        calls = []

        def unexpected(*values, **kwargs):
            raise AssertionError("History log fixture attempted external I/O or task execution")

        overrides.enter_context(patch("requests.sessions.Session.request", side_effect=unexpected))
        overrides.enter_context(patch("fls_manager.notify.send_one", side_effect=unexpected))
        overrides.enter_context(patch("fls_manager.task_runner.run_task_now", side_effect=unexpected))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path,
                "query": request.args.to_dict(),
                "native_session": bool(request.cookies.get("fls_native_session")),
                "token_header": bool(request.headers.get("X-Token"))})

        control = Flask("history-log-evidence")

        @control.get("/evidence")
        def evidence():
            return jsonify(requests=list(calls),
                business_unchanged=models.load_tasks() == tasks and models.load_task_history() == history
                and {path.name: path.read_bytes() for path in (base / "log").iterdir() if path.is_file()} == logs)

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/history-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        origin = f"http://127.0.0.1:{server.server_port}"
        print(json.dumps({"history_ready": True, "revision": actual,
            "base_url": origin + "/history-pair", "evidence_url": origin + "/evidence", "name": name}), flush=True)
        try:
            if args.self_test:
                from urllib.request import Request, urlopen
                from urllib.parse import quote
                from fls_manager.native_sessions import create_native_session
                with app.app_context():
                    cookie, _csrf, _age = create_native_session("history-log-fixture-token", remember=True, verified=True)
                for path in ("/api/history", "/api/task/daily", "/api/logfile/" + quote(name) + "?format=json", "/api/logfile/" + quote(name) + "/download"):
                    with urlopen(Request(origin + "/history-pair" + path, headers={"Cookie": "fls_native_session=" + cookie}), timeout=10) as response:
                        data = response.read()
                        assert response.status == 200
                        assert b"super-secret" not in data
                        if path.startswith("/api/logfile/"):
                            assert b"recorded previous run" in data and b"different current log" not in data
                        else:
                            result = json.loads(data)
                            rows = result.get("items", result.get("history"))
                            assert next(row for row in rows if row["id"] == "old")["log_filename"] == name
                with urlopen(origin + "/evidence", timeout=10) as response:
                    result = json.load(response)
                assert result["business_unchanged"] and len(result["requests"]) == 4
                print(json.dumps({"self_test": "success", "evidence": result}), flush=True)
            else:
                sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError("History log fixture did not stop")


if __name__ == "__main__":
    main()
