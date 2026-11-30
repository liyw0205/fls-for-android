"""Exercise directory deletion HTTP against exact backends with disposable data."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import subprocess
import sys
import threading
import time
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
        raise RuntimeError("Directory fixture backend revision mismatch")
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
        from fls_manager import models
        save_config({"admin_token": "directory-fixture-token"})
        scripts = base / "scripts"
        (scripts / "partial/nested").mkdir(parents=True)
        (scripts / "partial/nested/one.py").write_bytes(b"private fixture content")
        (scripts / "completed").mkdir()
        (scripts / "completed/one.py").write_bytes(b"private fixture content")
        (scripts / "unrelated.py").write_bytes(b"keep")
        models.save_tasks([{"id": "linked", "name": "Linked", "command": "python partial/nested/one.py"}])
        task_bytes = models.TASK_FILE.read_bytes()
        calls, originals, deleted = [], {}, []
        recreated = False

        def unexpected(*values, **kwargs):
            raise AssertionError("Directory original read touched live state or external side effect")

        for target in ("requests.sessions.Session.request", "fls_manager.notify.send_one",
                       "fls_manager.task_runner.run_task_now"):
            overrides.enter_context(patch(target, side_effect=unexpected))
        if not args.legacy:
            from fls_manager import script_directory_delete_jobs as jobs
            from fls_manager import script_directory_delete_records as records
            from fls_manager import script_directory_delete_transaction as transaction
            delete_next = transaction.delete_next

            def limited(scope, checkpoint, key, lease):
                if scope["path"] == "partial" and checkpoint["request_id"] == scope["job_id"] and checkpoint["cursor"] == 1:
                    raise transaction.DirectoryDeleteTransactionError("attempt_limit")
                result = delete_next(scope, checkpoint, key, lease)
                deleted.append(scope["path"])
                return result

            overrides.enter_context(patch.object(transaction, "delete_next", limited))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def lost_reply(response):
            if request.method == "POST" and request.path.startswith("/api/scripts/directory-delete"):
                response = jsonify(ok=False, msg="fixture reply lost")
                response.status_code = 503
            if not args.legacy and request.path.startswith("/api/scripts/directory-delete/requests/") and response.status_code == 200:
                identifier = request.path.rsplit("/", 1)[1]
                row = records.read_receipt(identifier, app.secret_key)
                if row["state"] == "finished":
                    path = records._path("receipt", identifier)
                    originals.setdefault(path, path.read_bytes())
            return response

        control = Flask("directory-delete-evidence")

        @control.post("/recreate")
        def recreate():
            nonlocal recreated
            (scripts / "partial").mkdir()
            (scripts / "partial/new.py").write_bytes(b"later object")
            recreated = True
            if not args.legacy:
                for module, name in ((records, "read_scope"), (records, "read_checkpoint"),
                                     (jobs, "current_job"), (transaction, "verify_remaining"),
                                     (models, "load_tasks")):
                    overrides.enter_context(patch.object(module, name, side_effect=unexpected))
            return jsonify(ok=True)

        @control.get("/evidence")
        def evidence():
            return jsonify(requests=list(calls), deleted=list(deleted), recreated=recreated,
                receipt_count=len(originals), originals_unchanged=all(path.read_bytes() == raw for path, raw in originals.items()),
                task_bytes_unchanged=models.TASK_FILE.read_bytes() == task_bytes,
                unrelated_unchanged=(scripts / "unrelated.py").read_bytes() == b"keep",
                replacement_preserved=not recreated or (scripts / "partial/new.py").read_bytes() == b"later object",
                receipts_without_drafts=all(all(private not in raw for private in
                    (b'"path"', b"nested", b"one.py", b"private fixture", b"revision")) for raw in originals.values()))

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/directory-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        origin = f"http://127.0.0.1:{server.server_port}"
        print(json.dumps({"directory_ready": True, "revision": actual, "base_url": origin + "/directory-pair",
            "recreate_url": origin + "/recreate", "evidence_url": origin + "/evidence"}), flush=True)
        try:
            if args.self_test:
                from urllib.request import Request, urlopen
                from urllib.error import HTTPError

                def send(path, method="GET", body=None):
                    data = json.dumps(body).encode() if body is not None else None
                    req = Request(origin + path, data=data, method=method,
                        headers={"X-Token": "directory-fixture-token", "Content-Type": "application/json"})
                    try:
                        response = urlopen(req, timeout=10)
                    except HTTPError as error:
                        response = error
                    with response:
                        raw = response.read()
                        return response.status, json.loads(raw) if response.headers.get_content_type() == "application/json" else None

                route = "/directory-pair/api/scripts/directory-delete"
                status, _ = send(route + "/capabilities")
                assert status == (404 if args.legacy else 200), status
                if not args.legacy:
                    def wait(identifier):
                        deadline = time.monotonic() + 10
                        while time.monotonic() < deadline:
                            code, value = send(route + "/jobs/" + identifier)
                            assert code == 200, value
                            if not value["job"]["active"]:
                                return value["job"]
                            time.sleep(0.01)
                        raise AssertionError("Directory fixture worker remained active")

                    _, value = send(route + "/preview?path=partial")
                    body = {"request_id": "a" * 32, "path": "partial", "revision": value["preview"]["revision"], "confirm_references": True}
                    assert send(route, "POST", body)[0] == 503
                    assert wait("a" * 32)["deleted"] == 1
                    _, first = send(route + "/requests/" + "a" * 32)
                    assert first["receipt"]["status"] == "partial", first
                    _, value = send(route + "/jobs/" + "a" * 32 + "/remaining-preview")
                    body = {"request_id": "b" * 32, "revision": value["preview"]["revision"], "confirm_references": True}
                    assert send(route + "/jobs/" + "a" * 32 + "/continue", "POST", body)[0] == 503
                    assert wait("a" * 32)["status"] == "completed"
                    _, continued = send(route + "/requests/" + "b" * 32)
                    assert continued["receipt"]["status"] == "completed"
                    _, value = send(route + "/preview?path=completed")
                    body = {"request_id": "c" * 32, "path": "completed", "revision": value["preview"]["revision"], "confirm_references": False}
                    assert send(route, "POST", body)[0] == 503
                    assert wait("c" * 32)["status"] == "completed"
                    assert send(route + "/requests/" + "c" * 32)[0] == 200
                    assert send("/recreate", "POST", {})[0] == 200
                    assert send(route + "/requests/" + "a" * 32)[1] == first
                    assert send(route + "/requests/" + "b" * 32)[1] == continued
                result = send("/evidence")[1]
                assert result["originals_unchanged"] and result["task_bytes_unchanged"] and result["unrelated_unchanged"]
                assert result["receipts_without_drafts"] and result["replacement_preserved"]
                assert len(result["deleted"]) == (0 if args.legacy else 5), result
                assert result["receipt_count"] == (0 if args.legacy else 3), result
                print(json.dumps({"directory_self_test": True, "legacy": args.legacy, "evidence": result}), flush=True)
            else:
                sys.stdin.readline()
        finally:
            server.shutdown()
            worker.join(timeout=5)
            server.server_close()
            if not args.legacy:
                for running in threading.enumerate():
                    if running.name.startswith("fls-script-directory-delete-"):
                        running.join(timeout=5)
                        if running.is_alive():
                            raise AssertionError("Directory fixture left a running deletion worker")


if __name__ == "__main__":
    main()
