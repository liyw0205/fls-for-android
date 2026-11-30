"""Isolated real log routes with disposable logs and lost HTTP replies."""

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
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Log fixture backend revision mismatch")
    subprocess.run(["git", "-C", str(backend), "diff", "--exit-code", "HEAD", "--", "fls_manager"], check=True)
    sys.path[:0] = [str(backend / "tests"), str(backend)]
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
        save_config({"admin_token": "log-fixture-token"})
        calls, deletions, originals = [], [], {}

        def unexpected(*values, **kwargs):
            raise AssertionError("Log fixture touched commands, external network, or hardened mutable state")

        for target in ("requests.sessions.Session.request", "subprocess.Popen",
                       "fls_manager.notify.send_one", "fls_manager.task_runner.run_task_now"):
            overrides.enter_context(patch(target, side_effect=unexpected))
        selection = []
        if not args.legacy:
            from fls_manager import log_cleanup
            from fls_manager.log_access import file_version
            for group, count in (("One", 1), ("Many", 2), ("Unknown", 2)):
                for index in range(count):
                    path = base / "log" / (group.lower() + str(index) + ".log")
                    path.parent.mkdir(exist_ok=True)
                    path.write_text("===== 启动任务: " + group + " =====\nfixture\n", encoding="utf-8")
                    selection.append({"filename": path.name, "group": group, "size_bytes": path.stat().st_size,
                                      "modified_at": "fixture", "version": file_version(path.lstat())})
            real_delete, real_write = log_cleanup.delete_log_file, log_cleanup._write

            def delete(*values, **kwargs):
                deletions.append(str(values[0]))
                return real_delete(*values, **kwargs)

            def write(kind, row):
                if kind == "request" and any(item["filename"].startswith("unknown") and
                        item["status"] == "deleted" for item in row.get("items", [])):
                    raise OSError("fixture lost mutable persistence after direct deletion evidence")
                return real_write(kind, row)

            overrides.enter_context(patch.object(log_cleanup, "delete_log_file", side_effect=delete))
            overrides.enter_context(patch.object(log_cleanup, "_write", side_effect=write))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def lose_reply(response):
            if request.method == "POST" and (request.path == "/api/logs/cleanup" or request.path.endswith("/reconcile")):
                response = jsonify(ok=False, msg="fixture log response lost")
                response.status_code = 503
            if not args.legacy and request.path.startswith("/api/logs/cleanup/action-requests/") and response.status_code == 200:
                receipt = response.get_json()["receipt"]
                path = base / ".log_cleanup_requests" / (receipt["request_id"] + ".json")
                originals.setdefault(path, path.read_bytes())
            return response

        control = Flask("log-cleanup-evidence")

        @control.post("/mutate")
        def mutate():
            (base / "log" / "unknown1.log").write_bytes(b"changed fixture")
            (base / "log" / "one0.log").write_bytes(b"replacement must survive")
            return jsonify(ok=True)

        @control.post("/harden")
        def harden():
            for path in (base / ".log_cleanup").iterdir():
                path.unlink()
            for name in ("_read", "get_cleanup_request", "reconcile_cleanup", "delete_log_file"):
                overrides.enter_context(patch.object(log_cleanup, name, side_effect=unexpected))
            return jsonify(ok=True)

        @control.get("/evidence")
        def evidence():
            return jsonify(calls=calls, deletions=len(deletions), originals=len(originals),
                unchanged=all(path.read_bytes() == data for path, data in originals.items()),
                replacement_exists=(base / "log" / "one0.log").exists())

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/log-pair": app}), request_handler=QuietHandler)
        origin = "http://127.0.0.1:" + str(server.server_port)
        print(json.dumps({"log_ready": True, "revision": actual, "base_url": origin + "/log-pair",
                          "origin": origin, "selection": selection}), flush=True)
        try:
            if not args.self_test:
                server.serve_forever()
            else:
                worker = threading.Thread(target=server.serve_forever, daemon=True)
                worker.start()
                import urllib.error
                import urllib.request
                headers = {"X-Token": "log-fixture-token", "Content-Type": "application/json"}

                def send(path, body=None):
                    req = urllib.request.Request(origin + path, data=None if body is None else json.dumps(body).encode(), headers=headers)
                    try:
                        response = urllib.request.urlopen(req, timeout=10)
                    except urllib.error.HTTPError as error:
                        response = error
                    with response:
                        raw = response.read()
                        return response.status, json.loads(raw) if response.headers.get_content_type() == "application/json" else None

                root = "/log-pair/api/logs/cleanup"
                assert send(root + "/action-capabilities")[0] == (404 if args.legacy else 200)
                if args.legacy:
                    assert send(root + "/capabilities")[0] == 404
                else:
                    headers["X-FLS-Installation"] = send("/log-pair/api/about/native/installation")[1]["installation"]["installation_id"]
                    for index, group in enumerate(("One", "Many", "Unknown"), 1):
                        choice = {"groups": [group]} if group != "One" else {"files": [
                            {"filename": selection[0]["filename"], "version": selection[0]["version"]}]}
                        status, payload = send(root + "/preview", choice)
                        assert status == 200, payload
                        preview = payload["preview"]
                        identifier = str(index) * 32
                        assert send(root, {"request_id": identifier, "preview_id": preview["preview_id"],
                                          "digest": preview["digest"], "record_result": True})[0] == 503
                        status, original = send(root + "/action-requests/" + identifier)
                        assert status == 200 and original["receipt"]["counts"]["deleted"] == (2 if group == "Many" else 1), original
                        assert original["receipt"]["status"] == ("unknown" if group == "Unknown" else "completed")
                    assert send("/mutate", {})[0] == 200
                    assert send(root + "/requests/" + "3" * 32)[1]["request"]["status"] == "unknown"
                    assert send(root + "/requests/" + "3" * 32 + "/reconcile", {"request_id": "4" * 32, "record_result": True})[0] == 503
                    observed = send(root + "/action-requests/" + "4" * 32)[1]["receipt"]
                    assert observed["counts"] == dict(missing=1, conflict=1, unknown=0, skipped=0), observed
                    assert send(root + "/action-requests/" + "3" * 32)[1]["receipt"]["status"] == "unknown"
                    assert send("/harden", {})[0] == 200
                    for index in range(1, 5):
                        assert send(root + "/action-requests/" + str(index) * 32)[0] == 200
                proof = send("/evidence")[1]
                assert proof["deletions"] == (0 if args.legacy else 4), proof
                assert proof["originals"] == (0 if args.legacy else 4) and proof["unchanged"], proof
                print(json.dumps({"log_self_test": True, "legacy": args.legacy, "evidence": proof}), flush=True)
                server.shutdown()
                worker.join(5)
        finally:
            server.server_close()


if __name__ == "__main__":
    main()
