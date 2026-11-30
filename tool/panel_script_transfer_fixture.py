"""Isolated HTTP transfer fixture: real routes/workers, local bytes and Git only."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import subprocess
import sys
import threading
import time
from types import SimpleNamespace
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
        raise RuntimeError("Transfer fixture backend revision mismatch")
    subprocess.run(["git", "-C", str(backend), "diff", "--exit-code", "HEAD", "--", "fls_manager"], check=True)
    sys.path[:0] = [str(backend / "tests"), str(backend)]
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app
    from test_native_script_pull_api import FakeResponse
    from test_native_script_repo_pull_api import NativeScriptRepoPullApiTests

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token=None) as base, ExitStack() as overrides:
        app = load_app()
        from fls_manager.config import save_config
        from fls_manager.routes.scripts import native_pull, native_repo_pull, native_import
        save_config({"admin_token": "transfer-fixture-token"})
        scripts = base / "scripts"
        scripts.mkdir(exist_ok=True)
        (scripts / "unrelated.py").write_bytes(b"keep")
        source = NativeScriptRepoPullApiTests()._source_repo(base)
        calls, originals, fetches, clones, submitted = [], {}, [], [], {}
        paused = False
        release = threading.Event()
        release.set()
        hardened = False

        def unexpected(*values, **kwargs):
            raise AssertionError("Transfer original query accessed mutable state or external effects")

        for target in ("requests.sessions.Session.request", "fls_manager.notify.send_one",
                       "fls_manager.task_runner.run_task_now"):
            overrides.enter_context(patch(target, side_effect=unexpected))

        def fetch(url, **kwargs):
            fetches.append("cancel" if "cancel" in url else "complete")
            def chunks():
                if "cancel" in url and not release.wait(20):
                    raise RuntimeError("Fixture download gate expired")
                yield b"fixture"
            return FakeResponse(chunks(), 7)

        def clone(url, target, _proxy_id, *, progress=False):
            cancelled = "cancel" in url
            clones.append("cancel" if cancelled else "complete")
            command = ["git", "clone", "--no-hardlinks", str(source.parent), str(target)]
            if cancelled:
                return [sys.executable, "-c", "import time; time.sleep(20)"]
            return command

        copy_upload = native_import._copy_upload
        def copy(*values, **kwargs):
            if paused and not release.wait(20):
                raise RuntimeError("Fixture import gate expired")
            return copy_upload(*values, **kwargs)

        overrides.enter_context(patch.object(native_pull, "requests", SimpleNamespace(get=fetch)))
        overrides.enter_context(patch.object(native_repo_pull, "build_repo_pull_command", side_effect=clone))
        overrides.enter_context(patch.object(native_import, "_copy_upload", side_effect=copy))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def lost_reply(response):
            if request.method == "POST" and request.path.startswith(("/api/scripts/pull", "/api/scripts/repo-pull", "/api/scripts/import")):
                payload = response.get_json(silent=True)
                if isinstance(payload, dict) and isinstance(payload.get("job"), dict):
                    job = payload["job"]
                    submitted[job["request_id"]] = job["id"]
                response = jsonify(ok=False, msg="fixture transfer reply lost")
                response.status_code = 503
            if not args.legacy and request.path.startswith("/api/scripts/transfer-action-requests/") and response.status_code == 200:
                identifier = request.path.rsplit("/", 1)[1]
                if response.get_json()["receipt"]["state"] == "recorded":
                    path = base / ".script_transfer_requests" / (identifier + ".json")
                    originals.setdefault(path, path.read_bytes())
            return response

        control = Flask("transfer-evidence")

        @control.post("/pause")
        def pause():
            nonlocal paused
            paused = True
            release.clear()
            return jsonify(ok=True)

        @control.post("/release")
        def resume():
            nonlocal paused
            paused = False
            release.set()
            return jsonify(ok=True)

        @control.post("/harden")
        def harden():
            nonlocal hardened
            for history in (base / "data").glob("script_*_jobs.json"):
                history.unlink()
            for target in scripts.iterdir():
                if target.name.startswith("complete"):
                    if target.is_dir():
                        (target / "later.txt").write_bytes(b"replacement")
                    else:
                        target.write_bytes(b"replacement")
            for module in (native_pull, native_repo_pull, native_import):
                for name in ("_ensure_loaded", "start_directory_job"):
                    overrides.enter_context(patch.object(module, name, side_effect=unexpected))
            hardened = True
            return jsonify(ok=True)

        @control.get("/evidence")
        def evidence():
            return jsonify(requests=list(calls), downloads=list(fetches), clones=list(clones), hardened=hardened,
                submitted=dict(submitted),
                receipt_count=len(originals), originals_unchanged=all(path.read_bytes() == raw for path, raw in originals.items()),
                unrelated_unchanged=(scripts / "unrelated.py").read_bytes() == b"keep",
                private_inputs_absent=all(all(value not in raw for value in (b"private", b"fixture.py", b'"path"', b'"url"')) for raw in originals.values()))

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/transfer-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        origin = f"http://127.0.0.1:{server.server_port}"
        print(json.dumps({"transfer_ready": True, "revision": actual, "base_url": origin + "/transfer-pair",
            "origin": origin, "evidence_url": origin + "/evidence"}), flush=True)
        try:
            if args.self_test:
                from urllib.request import Request, urlopen
                from urllib.error import HTTPError
                headers = {"X-Token": "transfer-fixture-token"}
                def send(path, body=None, upload=False):
                    if upload:
                        boundary = "transfer-selftest"
                        fields = "".join(f"--{boundary}\r\nContent-Disposition: form-data; name=\"{key}\"\r\n\r\n{value}\r\n" for key, value in body.items())
                        data = (fields + f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="fixture.py"\r\nContent-Type: text/plain\r\n\r\nfixture\r\n--{boundary}--\r\n').encode()
                        content_type = f"multipart/form-data; boundary={boundary}"
                    else:
                        data = json.dumps(body).encode() if body is not None else None
                        content_type = "application/json"
                    req = Request(origin + path, data=data, headers={**headers, "Content-Type": content_type})
                    try:
                        response = urlopen(req, timeout=10)
                    except HTTPError as error:
                        response = error
                    with response:
                        raw = response.read()
                        return response.status, json.loads(raw) if response.headers.get_content_type() == "application/json" else None
                code, _ = send("/transfer-pair/api/scripts/transfer-action-capabilities")
                assert code == (404 if args.legacy else 200), code
                if not args.legacy:
                    _, identity = send("/transfer-pair/api/about/native/installation")
                    headers["X-FLS-Installation"] = identity["installation"]["installation_id"]
                def wait(identifier, route):
                    deadline = time.monotonic() + 10
                    while time.monotonic() < deadline:
                        code, value = send("/transfer-pair/api/scripts/" + route + "/" + identifier)
                        if code == 200 and value["job"]["status"] in ("complete", "cancelled", "failed", "unknown"):
                            return value["job"]
                        time.sleep(0.01)
                    raise AssertionError("Transfer worker did not finish")
                recorded = []
                for index, route in enumerate(("pull", "repo-pull", "import")):
                    for cancel in (False, True):
                        identifier = str(index * 2 + int(cancel) + 1) * 32
                        prefix = "cancel" if cancel else "complete"
                        if cancel:
                            send("/pause", {})
                        body = {"request_id": identifier, "path": f"{prefix}-{route}", **({} if args.legacy else {"record_result": "true" if route == "import" else True})}
                        if route != "import":
                            body["url"] = f"https://example.invalid/{prefix}.git" if route == "repo-pull" else f"https://example.invalid/{prefix}.py"
                        assert send("/transfer-pair/api/scripts/" + route, body, upload=route == "import")[0] == 503
                        job_id = submitted[identifier]
                        if cancel:
                            cancel_id = chr(ord("a") + index) * 32
                            cancel_body = {} if args.legacy else {"request_id": cancel_id, "record_result": True}
                            assert send(f"/transfer-pair/api/scripts/{route}/{job_id}/cancel", cancel_body)[0] == 503
                            send("/release", {})
                            if not args.legacy:
                                recorded.append(cancel_id)
                        job = wait(job_id, route)
                        assert job["status"] == ("cancelled" if cancel else "complete"), job
                        if not args.legacy:
                            recorded.append(identifier)
                before = {}
                for identifier in recorded:
                    code, result = send("/transfer-pair/api/scripts/transfer-action-requests/" + identifier)
                    assert code == 200 and result["receipt"]["state"] == "recorded", result
                    before[identifier] = result
                if not args.legacy:
                    assert send("/harden", {})[0] == 200
                for identifier, original in before.items():
                    assert send("/transfer-pair/api/scripts/transfer-action-requests/" + identifier)[1] == original
                result = send("/evidence")[1]
                assert result["originals_unchanged"] and result["private_inputs_absent"] and result["unrelated_unchanged"]
                assert result["receipt_count"] == (0 if args.legacy else 9), result
                assert len([call for call in result["requests"] if call["method"] == "POST" and call["path"].startswith("/api/scripts/")]) == 9
                print(json.dumps({"transfer_self_test": True, "legacy": args.legacy, "evidence": result}), flush=True)
            else:
                sys.stdin.readline()
        finally:
            release.set()
            server.shutdown()
            worker.join(timeout=5)


if __name__ == "__main__":
    main()
