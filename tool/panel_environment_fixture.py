"""Real isolated environment HTTP routes; no package manager or business command."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import subprocess
import sys
import threading
import time
from unittest.mock import patch


class ControlledProcess:
    def __init__(self, code=0, waiting=False):
        self.code = code
        self.release = threading.Event()
        self.terminated = 0
        if not waiting:
            self.release.set()

    def poll(self):
        return self.code if self.release.is_set() else None

    def wait(self, timeout=None):
        if not self.release.wait(20 if timeout is None else timeout):
            raise RuntimeError("Environment fixture process gate expired")
        return self.code

    def terminate(self):
        self.terminated += 1
        self.release.set()

    def kill(self):
        self.terminate()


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
        raise RuntimeError("Environment fixture backend revision mismatch")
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
        from fls_manager.install_records import persist_install_job
        from fls_manager.routes import deps, runtime
        from fls_manager.state import DEPS_RUNNING
        save_config({"admin_token": "environment-fixture-token"})
        parent_id = "b" * 32
        persist_install_job({"id": parent_id, "request_id": parent_id, "kind": "dependency",
            "package": "fixture", "operation": "install", "status": "unknown", "running": False,
            "finished": True, "returncode": None, "retry_confirmation_required": True})
        calls, launches, processes, handles, originals = [], [], [], [], {}

        def unexpected(*values, **kwargs):
            raise AssertionError("Environment fixture touched commands or mutable original-query state")

        def launch(*values, **kwargs):
            route = request.path
            if request.method != "POST" or not route.startswith(("/api/deps/install", "/api/deps/uninstall", "/api/install/runtime/")):
                raise AssertionError("Unexpected fixture command creation")
            body = request.get_json()
            process = ControlledProcess(2 if route.endswith("/uninstall") else 0,
                                        waiting=body.get("name") == "waiting-fixture")
            processes.append(process)
            handles.append(kwargs["stdout"])
            launches.append(route)
            return process

        for target in ("requests.sessions.Session.request", "subprocess.Popen",
                       "fls_manager.notify.send_one", "fls_manager.task_runner.run_task_now"):
            overrides.enter_context(patch(target, side_effect=unexpected))
        if args.legacy:
            overrides.enter_context(patch("subprocess.Popen", side_effect=launch))
        else:
            overrides.enter_context(patch.object(deps, "InstallProcess", side_effect=launch))
            overrides.enter_context(patch.object(runtime, "InstallProcess", side_effect=launch))
        overrides.enter_context(patch.object(runtime, "runtime_install_command", return_value="fixture-command"))
        overrides.enter_context(patch.object(deps, "_installed_packages", return_value=[{"name": "uninstall-fixture", "version": "1"}]))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def lose_reply(response):
            if request.method == "POST" and request.path.startswith(("/api/deps/install", "/api/deps/uninstall", "/api/install/runtime/")):
                response = jsonify(ok=False, msg="fixture environment response lost")
                response.status_code = 503
            if not args.legacy and request.path.startswith("/api/deps/action-requests/") and response.status_code == 200:
                receipt = response.get_json()["receipt"]
                if receipt["state"] == "recorded":
                    path = base / ".environment_requests" / (receipt["request_id"] + ".json")
                    originals.setdefault(path, path.read_bytes())
            return response

        control = Flask("environment-evidence")

        @control.post("/harden")
        def harden():
            for process in processes:
                process.release.set()
            for worker in threading.enumerate():
                if worker.name.startswith("fls-environment-result-"):
                    worker.join(5)
                    if worker.is_alive():
                        raise AssertionError("Environment observer did not finish")
            DEPS_RUNNING.clear()
            for path in (base / "data").glob("*install*jobs.json"):
                path.unlink()
            for path in (base / "logs").glob("*.log"):
                path.unlink()
            for name in ("get_install_job", "list_install_jobs", "deps_install_result", "_installed_packages", "_poll_install_process"):
                overrides.enter_context(patch.object(deps, name, side_effect=unexpected))
            return jsonify(ok=True)

        @control.get("/evidence")
        def evidence():
            return jsonify(calls=calls, launches=launches, signals=sum(p.terminated for p in processes),
                originals=len(originals), unchanged=all(path.read_bytes() == data for path, data in originals.items()))

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/environment-pair": app}), request_handler=QuietHandler)
        origin = "http://127.0.0.1:" + str(server.server_port)
        print(json.dumps({"environment_ready": True, "revision": actual,
            "base_url": origin + "/environment-pair", "origin": origin}), flush=True)
        try:
            if not args.self_test:
                server.serve_forever()
            else:
                worker = threading.Thread(target=server.serve_forever, daemon=True)
                worker.start()
                import urllib.error
                import urllib.request
                headers = {"X-Token": "environment-fixture-token"}

                def send(path, body=None):
                    req = urllib.request.Request(origin + path,
                        data=None if body is None else json.dumps(body).encode(),
                        headers={**headers, "Content-Type": "application/json"})
                    try:
                        response = urllib.request.urlopen(req, timeout=10)
                    except urllib.error.HTTPError as error:
                        response = error
                    with response:
                        raw = response.read()
                        return response.status, json.loads(raw) if response.headers.get_content_type() == "application/json" else None

                root = "/environment-pair"
                if not args.legacy:
                    headers["X-FLS-Installation"] = send(root + "/api/about/native/installation")[1]["installation"]["installation_id"]
                status, _ = send(root + "/api/deps/action-capabilities")
                assert status == (404 if args.legacy else 200)
                records = []
                for identifier, route, extra in (
                    ("1" * 32, "/api/deps/install", {"name": "install-fixture"}),
                    ("2" * 32, "/api/deps/uninstall", {"name": "uninstall-fixture"}),
                    ("3" * 32, "/api/install/runtime/node", {}),
                    ("4" * 32, "/api/deps/install-recovery-confirm/" + parent_id, {"confirm_not_running": True}),
                    ("5" * 32, "/api/deps/install-retry/" + parent_id, {}),
                    ("d" * 32, "/api/deps/install", {"name": "waiting-fixture"}),
                    ("e" * 32, "/api/deps/install-cancel/" + "d" * 32, {}),
                ):
                    body = {"request_id": identifier, **extra, **({} if args.legacy else {"record_result": True})}
                    if args.legacy and "install-recovery-confirm" in route:
                        body["request_id"] = parent_id
                    assert send(root + route, body)[0] == 503
                    records.append(identifier)
                if not args.legacy:
                    for identifier in records:
                        for attempt in range(100):
                            status, row = send(root + "/api/deps/action-requests/" + identifier)
                            assert status == 200, row
                            if row["receipt"]["state"] == "recorded":
                                break
                            time.sleep(.01)
                        assert row["receipt"]["state"] == "recorded", row
                        expected = {"1": "succeeded", "2": "failed", "3": "succeeded",
                                    "4": "confirmed", "5": "succeeded", "d": "succeeded", "e": "accepted"}
                        assert row["receipt"]["status"] == expected[identifier[0]], row
                    assert send("/harden", {})[0] == 200
                    for identifier in records:
                        assert send(root + "/api/deps/action-requests/" + identifier)[0] == 200
                proof = send("/evidence")[1]
                assert len(proof["launches"]) == 5 and proof["signals"] == 1, proof
                assert proof["originals"] == (0 if args.legacy else 7) and proof["unchanged"], proof
                print(json.dumps({"environment_self_test": True, "legacy": args.legacy, "evidence": proof}), flush=True)
                server.shutdown()
                worker.join(5)
        finally:
            server.server_close()
            for process in processes:
                process.release.set()
            for worker in threading.enumerate():
                if worker.name.startswith("fls-environment-result-"):
                    worker.join(5)
            for handle in handles:
                handle.close()


if __name__ == "__main__":
    main()
