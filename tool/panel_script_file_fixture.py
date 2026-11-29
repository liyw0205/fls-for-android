"""Serve exact file contracts using disposable data and deliberately lost replies."""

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
        raise RuntimeError("File fixture backend revision mismatch")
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
        save_config({"admin_token": "file-fixture-token"})
        scripts = base / "scripts"
        scripts.mkdir(exist_ok=True)
        (scripts / "private.py").write_text("before", encoding="utf-8")
        calls, originals, legacy_protocol = [], {}, []
        replaced = False
        mutations = []

        def unexpected(*values, **kwargs):
            raise AssertionError("File recovery performed a live read, mutation or external I/O")

        overrides.enter_context(patch("requests.sessions.Session.request", side_effect=unexpected))
        overrides.enter_context(patch("fls_manager.notify.send_one", side_effect=unexpected))
        overrides.enter_context(patch("fls_manager.task_runner.run_task_now", side_effect=unexpected))
        from fls_manager.routes.scripts import native_files
        original_body = native_files._json_body

        def parse_body():
            body, error = original_body()
            if isinstance(body, dict) and request.path == "/api/scripts/file":
                legacy_protocol.append({"method": request.method,
                    "record_result": "record_result" in body, "request_id": "request_id" in body})
            return body, error

        overrides.enter_context(patch.object(native_files, "_json_body", side_effect=parse_body))
        original_mutate = getattr(native_files, "_mutate_script_file", None)
        if original_mutate is not None:
            def mutate(*values, **kwargs):
                mutations.append(request.method)
                return original_mutate(*values, **kwargs)
            overrides.enter_context(patch.object(native_files, "_mutate_script_file", side_effect=mutate))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def lose_reply(response):
            if not args.legacy and request.method in ("POST", "PUT", "DELETE") and request.path == "/api/scripts/file":
                for path in (base / "data/script_file_requests").glob("*.json"):
                    originals.setdefault(str(path), path.read_bytes())
                response = jsonify(ok=False, msg="fixture reply lost after file mutation")
                response.status_code = 503
            return response

        control = Flask("file-recovery-evidence")

        @control.post("/replace-files")
        def replace():
            nonlocal replaced
            for name in ("private.py", "new.py", "new-directory"):
                target = scripts / name
                if target.is_dir():
                    target.rmdir()
                target.write_text("a later unrelated object", encoding="utf-8")
            replaced = True
            if not args.legacy:
                from fls_manager import models, script_file_actions, script_files
                for module, name in ((native_files, "_mutate_script_file"), (native_files, "_path_target"),
                                     (native_files, "_delete_preview"), (models, "load_tasks"),
                                     (script_files, "script_file_snapshot"), (script_file_actions, "_write")):
                    overrides.enter_context(patch.object(module, name, side_effect=unexpected))
            return jsonify(ok=True)

        @control.get("/evidence")
        def evidence():
            return jsonify(requests=list(calls), mutations=list(mutations), replaced=replaced,
                legacy_protocol=list(legacy_protocol), receipt_count=len(originals),
                receipt_bytes_unchanged=all(Path(path).read_bytes() == raw for path, raw in originals.items()),
                receipts_without_drafts=all(all(value not in raw for value in
                    (b"private.py", b"new.py", b"new-directory", b"private-content", b"revision")) for raw in originals.values()))

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/file-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        origin = f"http://127.0.0.1:{server.server_port}"
        print(json.dumps({"file_ready": True, "revision": actual, "base_url": origin + "/file-pair",
            "replace_url": origin + "/replace-files", "evidence_url": origin + "/evidence"}), flush=True)
        try:
            if args.self_test:
                from urllib.request import Request, urlopen
                from urllib.error import HTTPError

                def send(path, method="GET", body=None):
                    data = json.dumps(body).encode() if body is not None else None
                    req = Request(origin + path, data=data, method=method,
                        headers={"X-Token": "file-fixture-token", "Content-Type": "application/json"})
                    try:
                        response = urlopen(req, timeout=10)
                    except HTTPError as error:
                        response = error
                    with response:
                        raw = response.read()
                        value = json.loads(raw) if response.headers.get_content_type() == "application/json" else None
                        return response.status, value

                status, _ = send("/file-pair/api/script-file-actions/capabilities")
                assert status == (404 if args.legacy else 200), status
                cases = [("POST", {"path": "new.py", "kind": "file", "content": "private-content"}),
                         ("POST", {"path": "new-directory", "kind": "directory", "content": ""})]
                _, snapshot = send("/file-pair/api/scripts/file?path=private.py")
                cases.append(("PUT", {"path": "private.py", "content": "private-content", "revision": snapshot["file"]["revision"]}))
                for index, (method, body) in enumerate(cases):
                    if not args.legacy:
                        body.update(record_result=True, request_id=hex(index + 10)[2:] * 32)
                    status, _ = send("/file-pair/api/scripts/file", method, body)
                    assert status == (503 if not args.legacy else 200 if method == "PUT" else 201), status
                _, preview = send("/file-pair/api/scripts/delete/preview?path=private.py")
                body = {"path": "private.py", "revision": preview["preview"]["revision"], "confirm_references": False}
                if not args.legacy:
                    body.update(record_result=True, request_id="d" * 32)
                status, _ = send("/file-pair/api/scripts/file", "DELETE", body)
                assert status == (200 if args.legacy else 503), status
                assert send("/replace-files", "POST", {})[0] == 200
                if not args.legacy:
                    for digit in "abcd":
                        status, row = send("/file-pair/api/script-file-actions/requests/" + digit * 32)
                        assert status == 200 and row["receipt"]["saved"] is True, (status, row)
                _, evidence_row = send("/evidence")
                assert evidence_row["receipt_count"] == (0 if args.legacy else 4)
                assert evidence_row["receipt_bytes_unchanged"] and evidence_row["receipts_without_drafts"]
                print(json.dumps({"self_test": "success", "evidence": evidence_row}), flush=True)
            else:
                sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError("File fixture did not stop")


if __name__ == "__main__":
    main()
