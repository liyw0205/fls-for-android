"""Serve verified installation relations from an exact, disposable FLS backend."""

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
    parser.add_argument("--kind", choices=("dependency", "runtime"), default="dependency")
    parser.add_argument("--operation", choices=("install", "uninstall"), default="install")
    parser.add_argument("--broken", action="store_true")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.kind == "runtime" and args.operation != "install":
        raise ValueError("Runtime fixture only supports install history")
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Installation history fixture revision mismatch")
    subprocess.run(["git", "-C", str(backend), "diff", "--exit-code", "HEAD", "--", "fls_manager"], check=True)
    sys.path[:0] = [str(backend / "tests"), str(backend)]
    sys.dont_write_bytecode = True
    from flask import Flask, abort, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token=None) as base, ExitStack() as overrides:
        app = load_app()
        from fls_manager.config import save_config
        from fls_manager.install_records import INSTALL_JOBS_FILE, persist_install_job
        from fls_manager.native_sessions import create_native_session
        save_config({"admin_token": "environment-history-fixture-token"})
        parent, child = "history-parent", "history-child"
        prefix = "system-install" if args.kind == "runtime" else "deps-" + args.operation
        logs = {}
        for index, identifier in enumerate((parent, child)):
            path = base / "log" / f"{prefix}-history-demo-{identifier}.log"
            text = "original-install-log\n" if index == 0 else "retry-install-log\n"
            path.write_text(text, encoding="utf-8")
            logs[path] = path.read_bytes()
            persist_install_job({
                "id": identifier, "request_id": identifier, "kind": args.kind,
                "operation": args.operation, "package": "history-demo", "log_file": str(path),
                "status": "failed", "running": False, "finished": True, "returncode": index + 1,
                "error": "history fixture failure", "start_time": index + 1,
                "retry_of": parent if index == 1 else "",
            })
        if args.broken:
            records = json.loads(INSTALL_JOBS_FILE.read_text(encoding="utf-8"))
            records.pop(child)
            INSTALL_JOBS_FILE.write_text(json.dumps(records), encoding="utf-8")
        original_records = INSTALL_JOBS_FILE.read_bytes()
        calls = []

        def unexpected(*values, **kwargs):
            raise AssertionError("Installation history fixture attempted commands or external I/O")

        for target in ("subprocess.Popen", "fls_manager.routes.deps.InstallProcess",
                       "fls_manager.routes.runtime.InstallProcess", "requests.sessions.Session.request",
                       "fls_manager.notify.send_one", "fls_manager.task_runner.run_task_now"):
            overrides.enter_context(patch(target, side_effect=unexpected))
        overrides.enter_context(patch("fls_manager.routes.deps._installed_packages", return_value=[]))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path, "query": request.args.to_dict()})
            if request.method != "GET" and request.path != "/api/auth/session":
                abort(405)

        control = Flask("environment-history-evidence")

        @control.get("/evidence")
        def evidence():
            return jsonify(requests=list(calls), unchanged=INSTALL_JOBS_FILE.read_bytes() == original_records
                and all(path.read_bytes() == data for path, data in logs.items()))

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/history-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        origin = f"http://127.0.0.1:{server.server_port}"
        print(json.dumps({"environment_history_ready": True, "revision": actual,
            "base_url": origin + "/history-pair", "evidence_url": origin + "/evidence",
            "parent": parent, "child": child}), flush=True)
        try:
            if args.self_test:
                from urllib.request import Request, urlopen
                with app.app_context():
                    cookie, _csrf, _age = create_native_session("environment-history-fixture-token", remember=True, verified=True)
                headers = {"Cookie": "fls_native_session=" + cookie}
                for path in ("/api/deps/install-history", "/api/deps/install-log/" + parent):
                    with urlopen(Request(origin + "/history-pair" + path, headers=headers), timeout=10) as response:
                        row = json.load(response)
                        if "items" in row:
                            row = next(item for item in row["items"] if item["id"] == parent)
                        if args.broken:
                            assert row["retry_relations"] == [] and row["retry_relation_diagnostic"]
                            assert not row["recovery_available"]
                        else:
                            assert row["retry_relations"][0]["id"] == child
                            assert not row["retry_relation_diagnostic"]
                with urlopen(origin + "/evidence", timeout=10) as response:
                    proof = json.load(response)
                assert proof["unchanged"] and len(proof["requests"]) == 2
                print(json.dumps({"self_test": "success", "evidence": proof}), flush=True)
            else:
                sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError("Installation history fixture did not stop")


if __name__ == "__main__":
    main()
