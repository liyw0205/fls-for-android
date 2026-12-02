"""Serve script downloads from an exact backend with disposable local data."""

import argparse
from contextlib import ExitStack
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
    parser.add_argument("--legacy", action="store_true")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Download fixture backend revision mismatch")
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
        from fls_manager.config import save_config
        save_config({"admin_token": "download-fixture-token"})
        name = "跨区域归档数据与完整性核对结果.bin"
        data = bytes(range(256)) * 12289
        scripts = base / "scripts"
        scripts.mkdir(exist_ok=True)
        target = scripts / name
        target.write_bytes(data)
        calls = []

        def unexpected(*values, **kwargs):
            raise AssertionError("Download fixture attempted external I/O or task execution")

        overrides.enter_context(patch("requests.sessions.Session.request", side_effect=unexpected))
        overrides.enter_context(patch("fls_manager.notify.send_one", side_effect=unexpected))
        overrides.enter_context(patch("fls_manager.task_runner.run_task_now", side_effect=unexpected))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path,
                "query": request.args.to_dict(),
                "native_session": bool(request.cookies.get("fls_native_session")),
                "token_header": bool(request.headers.get("X-Token")),
                "csrf_header": bool(request.headers.get("X-CSRF-Token"))})

        control = Flask("download-evidence")

        @control.get("/evidence")
        def evidence():
            return jsonify(requests=list(calls),
                scripts_unchanged=list(scripts.iterdir()) == [target] and target.read_bytes() == data,
                sha256=hashlib.sha256(data).hexdigest(), size=len(data))

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/download-pair": app}),
                             request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        origin = f"http://127.0.0.1:{server.server_port}"
        print(json.dumps({"download_ready": True, "revision": actual,
            "base_url": origin + "/download-pair", "evidence_url": origin + "/evidence",
            "name": name, "size": len(data)}), flush=True)
        try:
            if args.self_test:
                from urllib.request import Request, urlopen
                from urllib.parse import urlencode
                from urllib.error import HTTPError
                from fls_manager.native_sessions import create_native_session

                with app.app_context():
                    session, _csrf, _age = create_native_session("download-fixture-token", remember=True, verified=True)
                route = origin + "/download-pair/api/scripts/download?" + urlencode({"path": name})
                try:
                    response = urlopen(Request(route, headers={"Cookie": "fls_native_session=" + session}), timeout=10)
                except HTTPError as error:
                    response = error
                with response:
                    raw = response.read()
                    assert response.status == (404 if args.legacy else 200), response.status
                    if not args.legacy:
                        assert raw == data and int(response.headers["Content-Length"]) == len(data)
                with urlopen(origin + "/evidence", timeout=10) as response:
                    result = json.load(response)
                assert result["scripts_unchanged"] and len(result["requests"]) == 1
                assert result["requests"][0]["native_session"]
                print(json.dumps({"self_test": "success", "evidence": result}), flush=True)
            else:
                sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError("Download fixture did not stop")


if __name__ == "__main__":
    main()
