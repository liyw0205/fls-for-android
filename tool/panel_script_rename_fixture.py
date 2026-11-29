"""Exact HTTP rename pairing with disposable files and interrupted replies."""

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
        raise RuntimeError("Rename fixture backend revision mismatch")
    subprocess.run(["git", "-C", str(backend), "diff", "--exit-code", "HEAD", "--", "fls_manager"], check=True)
    sys.path[:0] = [str(backend / "tests"), str(backend)]
    sys.dont_write_bytecode = True
    from flask import Flask, g, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token=None) as base, ExitStack() as overrides:
        app = load_app()
        from fls_manager.config import save_config
        from fls_manager import models, script_rename
        from fls_manager.routes.scripts import native_files
        save_config({"admin_token": "rename-fixture-token"})
        scripts = base / "scripts"
        scripts.mkdir(exist_ok=True)
        tasks = []
        cases = ("resume.py", "rollback-dir", "reload.py", "complete.py")
        for name in cases:
            source = scripts / name
            rel = name
            if name == "rollback-dir":
                source.mkdir()
                source = source / "child.py"
                rel += "/child.py"
            source.write_text("private fixture content", encoding="utf-8")
            tasks.append({"id": name, "name": name, "command": "task " + rel, "config_path": rel})
        models.save_tasks(tasks)
        calls, bodies, originals, interruptions = [], [], {}, set()
        counters = {"moves": 0, "task_writes": 0, "reloads": 0}
        replaced = False

        def unexpected(*values, **kwargs):
            raise AssertionError("Rename original query touched live state or external I/O")

        for target in ("requests.sessions.Session.request", "fls_manager.notify.send_one",
                       "fls_manager.task_runner.run_task_now"):
            overrides.enter_context(patch(target, side_effect=unexpected))

        def reload_scheduler():
            counters["reloads"] += 1
            body = getattr(g, "rename_body", {})
            if request.path == "/api/scripts/rename" and body.get("path") == "reload.py":
                raise RuntimeError("fixture scheduler unavailable")

        overrides.enter_context(patch("fls_manager.scheduler.reload_scheduler", side_effect=reload_scheduler))
        original_save, original_move, original_tasks = (
            script_rename.save_script_rename, script_rename._move_no_replace, models.mutate_tasks)

        def save(record):
            original_save(record)
            if (request.path == "/api/scripts/rename" and record["status"] == "moved"
                    and record["source"] in ("resume.py", "rollback-dir")
                    and record["source"] not in interruptions):
                interruptions.add(record["source"])
                raise OSError("fixture interrupted after durable move")

        def move(*values, **kwargs):
            counters["moves"] += 1
            return original_move(*values, **kwargs)

        def mutate(*values, **kwargs):
            counters["task_writes"] += 1
            return original_tasks(*values, **kwargs)

        overrides.enter_context(patch.object(script_rename, "save_script_rename", side_effect=save))
        overrides.enter_context(patch.object(script_rename, "_move_no_replace", side_effect=move))
        overrides.enter_context(patch.object(models, "mutate_tasks", side_effect=mutate))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        original_body = native_files._json_body

        def parse_body():
            body, error = original_body()
            if isinstance(body, dict) and request.path.startswith("/api/scripts/rename"):
                g.rename_body = body
                bodies.append({"action": body.get("action", "rename"),
                    "record_result": "record_result" in body, "request_id": "request_id" in body})
            return body, error

        overrides.enter_context(patch.object(native_files, "_json_body", side_effect=parse_body))

        @app.after_request
        def lose_reply(response):
            if request.method == "POST" and request.path.startswith("/api/scripts/rename"):
                for path in (base / "data/script_rename_requests").glob("*.json"):
                    originals.setdefault(str(path), path.read_bytes())
                if not args.legacy:
                    response = jsonify(ok=False, msg="fixture rename reply lost")
                    response.status_code = 503
            return response

        control = Flask("rename-pair-evidence")

        @control.post("/replace")
        def replace():
            nonlocal replaced
            models.save_tasks([])
            for name in cases:
                path = scripts / ("renamed-" + name)
                if path.is_dir():
                    (path / "child.py").write_text("later unrelated content", encoding="utf-8")
                else:
                    path.write_text("later unrelated content", encoding="utf-8")
            replaced = True
            if not args.legacy:
                from fls_manager import script_rename_actions
                for module, name in ((native_files, "_rename_operation_payload"),
                                     (native_files, "_rename_script"), (native_files, "_recover_script_rename"),
                                     (models, "load_tasks"), (script_rename, "get_script_rename"),
                                     (script_rename_actions, "_write"), (script_rename_actions, "_flush_result")):
                    overrides.enter_context(patch.object(module, name, side_effect=unexpected))
            return jsonify(ok=True)

        @control.get("/evidence")
        def evidence():
            return jsonify(requests=calls, bodies=bodies, counters=counters, replaced=replaced,
                receipt_count=len(originals),
                receipt_bytes_unchanged=all(Path(path).read_bytes() == raw for path, raw in originals.items()),
                receipts_without_drafts=all(all(value not in raw for value in
                    (b"resume.py", b"rollback-dir", b"reload.py", b"complete.py", b"private fixture", b"revision"))
                    for raw in originals.values()))

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/rename-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        origin = f"http://127.0.0.1:{server.server_port}"
        print(json.dumps({"rename_ready": True, "revision": actual, "base_url": origin + "/rename-pair",
            "replace_url": origin + "/replace", "evidence_url": origin + "/evidence"}), flush=True)
        try:
            if args.self_test:
                from urllib.request import Request, urlopen
                from urllib.error import HTTPError

                def send(path, body=None):
                    data = json.dumps(body).encode() if body is not None else None
                    req = Request(origin + path, data=data,
                        headers={"X-Token": "rename-fixture-token", "Content-Type": "application/json"})
                    try:
                        response = urlopen(req, timeout=10)
                    except HTTPError as error:
                        response = error
                    with response:
                        raw = response.read()
                        value = json.loads(raw) if response.headers.get_content_type() == "application/json" else None
                        return response.status, value

                assert send("/rename-pair/api/script-rename-actions/capabilities")[0] == (404 if args.legacy else 200)
                for index, name in enumerate(cases):
                    from urllib.parse import urlencode
                    query = urlencode({"path": name, "new_name": "renamed-" + name})
                    status, data = send("/rename-pair/api/scripts/rename/preview?" + query)
                    assert status == 200, (status, data)
                    preview = data["preview"]
                    body = {"path": name, "new_name": "renamed-" + name, "revision": preview["revision"],
                        "operation_id": hex(index + 10)[2:] * 32,
                        "references": [{"task_id": row["id"], **row["after"]} for row in preview["references"]]}
                    if not args.legacy:
                        body.update(record_result=True, request_id=body["operation_id"])
                    status, data = send("/rename-pair/api/scripts/rename", body)
                    assert status == (200 if args.legacy and index == 3 else 503), (status, data)
                for index, action in enumerate(("resume", "rollback", "resume" if args.legacy else "reload")):
                    body = {"action": action}
                    if not args.legacy:
                        body.update(record_result=True, request_id=str(index + 1) * 32)
                    status, data = send("/rename-pair/api/scripts/rename/" + hex(index + 10)[2:] * 32 + "/recovery", body)
                    assert status == (200 if args.legacy else 503), (status, data)
                assert send("/replace", {})[0] == 200
                if not args.legacy:
                    for digit in "abcd123":
                        status, data = send("/rename-pair/api/script-rename-actions/requests/" + digit * 32)
                        assert status == 200, (status, data)
                        row = data["receipt"]
                        assert row["saved"] is (None if digit in "ab" else True), row
                _, row = send("/evidence")
                assert row["receipt_count"] == (0 if args.legacy else 7), row
                assert row["receipt_bytes_unchanged"] and row["receipts_without_drafts"], row
                assert row["counters"] == {"moves": 5, "task_writes": 5 if args.legacy else 4, "reloads": 5}, row
                print(json.dumps({"self_test": "success", "evidence": row}), flush=True)
            else:
                sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError("Rename fixture did not stop")


if __name__ == "__main__":
    main()
