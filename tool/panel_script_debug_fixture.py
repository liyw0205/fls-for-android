"""Exercise exact debug routes and controlled real processes in temporary storage."""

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
    parser.add_argument("--backend", type=Path, required=True)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--action", choices=("start", "stop"), required=True)
    parser.add_argument("--case", choices=("normal", "lost", "terminal", "missing", "corrupt", "history", "legacy"), default="normal")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Debug fixture backend revision mismatch")
    subprocess.run(["git", "-C", str(backend), "diff", "--exit-code", "HEAD", "--", "fls_manager"], check=True)
    sys.path[:0] = [str(backend / "tests"), str(backend)]
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app

    class QuietHandler(WSGIRequestHandler):
        def log(self, *values):
            pass

    with isolated_fls_env(token=None) as base, ExitStack() as overrides:
        app = load_app()
        from fls_manager.config import save_config
        from fls_manager.routes.scripts import debug, native_debug
        actions = None
        if args.case != "legacy":
            from fls_manager import script_debug_actions as actions
        token = "debug-fixture-token"
        save_config({"admin_token": token})
        script = base / "scripts" / "fixture.py"
        script.write_text("print('controlled fixture')\n", encoding="utf-8")
        effects, release = base / "effects", base / "release"
        calls, launches, stops, signals, violations, originals = [], [], [], [], [], {}
        parent = "b" * 32
        hardened = False

        def unexpected(*values, **kwargs):
            violations.append("unexpected side effect or mutable read")
            raise AssertionError(violations[-1])

        for target in ("requests.sessions.Session.request", "fls_manager.notify.send_one", "fls_manager.task_runner.run_task_now"):
            overrides.enter_context(patch(target, side_effect=unexpected))

        def command(task):
            launches.append(True)
            waiting = args.action == "stop" and len(launches) == 1
            code = ("from pathlib import Path\nimport time\n"
                    f"p=Path({str(effects)!r})\n"
                    "with p.open('a') as f: f.write('started\\n')\n"
                    + (f"while not Path({str(release)!r}).exists(): time.sleep(.02)\n" if waiting else ""))
            return {"cmd": [sys.executable, "-c", code], "display_cmd": "controlled-debug-fixture", "cwd": str(base), "shell": False}

        overrides.enter_context(patch.object(debug, "debug_command_info", side_effect=command))
        stop, terminate = native_debug.request_debug_stop, debug.terminate_debug_process

        def stop_once(*values, **kwargs):
            stops.append(True)
            return stop(*values, **kwargs)

        def signal_once(*values, **kwargs):
            signals.append(True)
            return terminate(*values, **kwargs)

        overrides.enter_context(patch.object(native_debug, "request_debug_stop", side_effect=stop_once))
        overrides.enter_context(patch.object(debug, "terminate_debug_process", side_effect=signal_once))
        if args.case == "terminal":
            write = actions._write

            def fail_terminal(row, key):
                if row["action"] == args.action and row["state"] == "finished":
                    raise OSError("fixture terminal write failure")
                return write(row, key)

            overrides.enter_context(patch.object(actions, "_write", side_effect=fail_terminal))

        def wait_for(predicate):
            deadline = time.monotonic() + 10
            while not predicate():
                if time.monotonic() >= deadline:
                    raise RuntimeError("debug fixture process did not settle")
                time.sleep(.02)

        headers = {"X-Token": token}
        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def change_reply(response):
            body = request.get_json(silent=True) or {}
            if request.method != "POST" or body.get("record_result") is not True:
                return response
            identifier = body["request_id"]
            path = base / ".script_debug_requests" / (identifier + ".json")
            if args.case == "missing":
                path.unlink()
            elif args.case == "corrupt":
                row = json.loads(path.read_bytes())
                row["signature"] = "f" * 64
                path.write_text(json.dumps(row), encoding="utf-8")
            if args.case in ("lost", "missing", "corrupt", "terminal"):
                response = jsonify(ok=False, msg="fixture debug reply lost")
                response.status_code = 503
            return response

        control = Flask("debug-evidence")

        @control.post("/harden")
        def harden():
            nonlocal hardened
            if hardened:
                raise AssertionError("fixture hardened twice")
            release.touch()
            wait_for(lambda: not debug.debug_active_ids())
            if args.case == "history":
                another = app.test_client().post("/api/scripts/debug-runs", json={"path": "fixture.py", "request_id": "c" * 32}, headers=headers)
                if another.status_code != 202:
                    raise RuntimeError("Could not run later debug job")
                wait_for(lambda: not debug.debug_active_ids())
            debug.SCRIPT_DEBUG_RUNS_FILE.unlink(missing_ok=True)
            script.unlink(missing_ok=True)
            for path in (base / "logs").glob("script-debug-*.log"):
                path.unlink()
            if actions is not None:
                for path in (base / ".script_debug_requests").glob("*.json"):
                    originals[path] = path.read_bytes()
                overrides.enter_context(patch.object(actions, "_locked", side_effect=unexpected))
                overrides.enter_context(patch.object(actions, "_write", side_effect=unexpected))
            for name in ("_find_request", "_debug_current_record", "load_script_debug_runs", "tail_file", "request_debug_stop", "_start_script_debug_run"):
                overrides.enter_context(patch.object(native_debug, name, side_effect=unexpected))
            hardened = True
            return jsonify(ok=True)

        @control.get("/evidence")
        def evidence():
            return jsonify(calls=calls, launches=len(launches), stops=len(stops), signals=len(signals),
                effects=effects.read_text() if effects.exists() else "", violations=violations,
                unchanged=all(path.read_bytes() == raw for path, raw in originals.items()), hardened=hardened)

        server = worker = None
        try:
            if args.case != "legacy" and args.action == "stop":
                seeded = app.test_client().post("/api/scripts/debug-runs", json={"path": "fixture.py", "request_id": parent}, headers=headers)
                if seeded.status_code != 202:
                    raise RuntimeError("Could not seed controlled running debug job")
                wait_for(effects.exists)
            server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/debug-pair": app}), request_handler=QuietHandler)
            origin = "http://127.0.0.1:" + str(server.server_port)
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            print(json.dumps({"debug_ready": True, "revision": actual, "base_url": origin + "/debug-pair",
                "origin": origin, "target": parent, "token": token}), flush=True)
            if not args.self_test:
                sys.stdin.readline()
            else:
                import urllib.error
                import urllib.request

                def send(path, body=None):
                    req = urllib.request.Request(origin + path, data=None if body is None else json.dumps(body).encode(),
                        headers={**headers, "Content-Type": "application/json"})
                    try:
                        response = urllib.request.urlopen(req, timeout=10)
                    except urllib.error.HTTPError as error:
                        response = error
                    with response:
                        raw = response.read()
                        return response.status, json.loads(raw) if response.headers.get_content_type() == "application/json" else None

                root = "/debug-pair"
                headers["X-FLS-Installation"] = send(root + "/api/about/native/installation")[1]["installation"]["installation_id"]
                capability, _ = send(root + "/api/scripts/debug-action-capabilities")
                if args.case == "legacy":
                    assert capability == 404
                else:
                    assert capability == 200
                    body = {"request_id": "a" * 32, "record_result": True}
                    route = "/api/scripts/debug-runs"
                    if args.action == "start":
                        body["path"] = "fixture.py"
                    else:
                        route += "/" + parent + "/stop"
                    status, value = send(root + route, body)
                    assert status in ({503} if args.case in ("lost", "terminal", "missing", "corrupt") else {200, 202}), (status, value)
                    assert send("/harden", {})[0] == 200
                    status, value = send(root + "/api/scripts/debug-action-requests/" + "a" * 32)
                    assert status == {"missing": 404, "corrupt": 503}.get(args.case, 200), value
                    if status == 200:
                        assert value["receipt"]["status"] == ("unknown" if args.case == "terminal" else "accepted"), value
                proof = send("/evidence")[1]
                assert proof["unchanged"] and not proof["violations"], proof
                assert proof["launches"] == (0 if args.case == "legacy" else 2 if args.case == "history" else 1), proof
                assert proof["stops"] == (1 if args.action == "stop" and args.case != "legacy" else 0), proof
                print(json.dumps({"debug_self_test": True, "action": args.action, "case": args.case, "proof": proof}), flush=True)
        finally:
            release.touch()
            try:
                wait_for(lambda: not debug.debug_active_ids())
            finally:
                if worker is not None and worker.is_alive():
                    server.shutdown()
                    worker.join(5)
                if server is not None:
                    server.server_close()


if __name__ == "__main__":
    main()
