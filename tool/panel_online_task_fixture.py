"""Isolated real HTTP task actions, immutable receipts and mutable-state traps."""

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
    parser.add_argument("--backend", type=Path, required=True)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--action", required=True)
    parser.add_argument("--case", choices=("normal", "lost", "unknown", "legacy"), default="normal")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    revision = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if revision != args.revision:
        raise RuntimeError("Task fixture backend revision mismatch")
    subprocess.run(["git", "-C", str(backend), "diff", "--exit-code", "HEAD", "--", "fls_manager"], check=True)
    sys.path[:0] = [str(backend / "tests"), str(backend)]
    sys.dont_write_bytecode = True
    from flask import Flask, g, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app

    class QuietHandler(WSGIRequestHandler):
        def log(self, *values):
            pass

    with isolated_fls_env(token=None) as base, ExitStack() as overrides:
        app = load_app()
        from fls_manager.config import save_config
        from fls_manager.online_scripts import source, constants, tasks
        from fls_manager.routes.online_scripts import install_select, task_link
        from fls_manager import models
        token = "route-component-token"
        save_config({"admin_token": token})
        identifier, parent, refresh = "a" * 32, "b" * 32, "c" * 32
        operation = constants.online_refresh_task_link_request_id(refresh, "demo") if args.action == "refresh_task_link" else parent
        calls, observations, violations, originals = [], [], [], {}
        scheduler_calls = []
        effect_state = {}
        source_calls = []
        actions = None
        hardened = False

        def unexpected(*values, **kwargs):
            violations.append("unexpected current-state read or side effect")
            raise AssertionError(violations[-1])

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def lose_reply(response):
            if request.method == "POST" and getattr(g, "online_task_action", None) is not None:
                effect_state.update(tasks=len(models.load_tasks()),
                    cache_tasks=sum(len(item.get("task_cron", [])) for item in source.load_online_script_cache()))
                if args.case == "lost":
                    response = jsonify(ok=False, msg="fixture task reply lost")
                    response.status_code = 503
            return response

        if args.case != "legacy":
            from tests.test_native_online_task_receipts import NativeOnlineTaskReceiptTests, task_source
            from fls_manager import online_task_actions as actions
            source_url, source_calls = overrides.enter_context(task_source())
            NativeOnlineTaskReceiptTests().seed(app, args.action, task_link_url=source_url)
            calls.clear()
            observe = actions.observe

            def observed(*values):
                observations.append(list(values))
                return observe(*values)

            overrides.enter_context(patch.object(install_select, "observe", side_effect=observed))
            overrides.enter_context(patch.object(task_link, "observe", side_effect=observed))
            if args.case == "unknown":
                write = actions._write

                def terminal(row, key, **kwargs):
                    if row["state"] == "finished":
                        raise OSError("controlled original task terminal write failure")
                    return write(row, key, **kwargs)

                overrides.enter_context(patch.object(actions, "_write", side_effect=terminal))
        else:
            source.save_online_script_cache([])

        def scheduler():
            scheduler_calls.append("reload")

        for owner in (tasks, install_select):
            overrides.enter_context(patch.object(owner, "reload_scheduler", side_effect=scheduler))
        for target in ("fls_manager.notify.send_one", "fls_manager.task_runner.run_task_now"):
            overrides.enter_context(patch(target, side_effect=unexpected))

        control = Flask("task-evidence")

        @control.post("/harden")
        def harden():
            nonlocal hardened
            if hardened:
                raise AssertionError("fixture hardened twice")
            for path in (base / ".online_task_actions").glob("*.json"):
                originals[path] = path.read_bytes()
            constants.ONLINE_TASK_IMPORT_REQUESTS_FILE.unlink(missing_ok=True)
            source.ONLINE_TASK_LINK_REQUESTS_FILE.unlink(missing_ok=True)
            constants.ONLINE_REFRESH_STATE_FILE.unlink(missing_ok=True)
            constants.ONLINE_REFRESH_HISTORY_FILE.unlink(missing_ok=True)
            source.save_online_script_cache([])
            if actions is not None:
                for name in ("_locked", "_write"):
                    overrides.enter_context(patch.object(actions, name, side_effect=unexpected))
            for owner, names in (
                (install_select, ("get_online_task_import_request", "reload_scheduler")),
                (task_link, ("_task_link_status_record", "fetch_task_link_tasks", "merge_task_link_tasks")),
                (source, ("read_cache_text", "save_online_script_cache")),
                (models, ("load_tasks",)),
            ):
                for name in names:
                    overrides.enter_context(patch.object(owner, name, side_effect=unexpected))
            hardened = True
            return jsonify(ok=True)

        @control.get("/evidence")
        def evidence():
            return jsonify(calls=calls, observations=observations, scheduler_calls=scheduler_calls,
                source_calls=source_calls, effect_state=effect_state, violations=violations, hardened=hardened,
                unchanged=all(path.read_bytes() == raw for path, raw in originals.items()))

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/task-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        origin = "http://127.0.0.1:" + str(server.server_port)
        worker.start()
        try:
            print(json.dumps({"task_ready": True, "revision": revision, "base_url": origin + "/task-pair",
                "origin": origin, "target": operation, "refresh": refresh, "token": token}), flush=True)
            if not args.self_test:
                sys.stdin.readline()
                return
            import urllib.error
            import urllib.request
            headers = {"X-Token": token, "Content-Type": "application/json"}

            def send(path, body=None):
                req = urllib.request.Request(origin + path,
                    data=None if body is None else json.dumps(body).encode(), headers=headers)
                try:
                    response = urllib.request.urlopen(req, timeout=15)
                except urllib.error.HTTPError as error:
                    response = error
                with response:
                    raw = response.read()
                    return response.status, json.loads(raw) if response.headers.get_content_type() == "application/json" else None

            root = "/task-pair/api/"
            headers["X-FLS-Installation"] = send(root + "about/native/installation")[1]["installation"]["installation_id"]
            capability, _ = send(root + "online-scripts/task-action-capabilities")
            if args.case == "legacy":
                assert capability == 404
            else:
                helper = NativeOnlineTaskReceiptTests()
                status, result = send("/task-pair" + helper.route(args.action), helper.body(args.action))
                assert status == (503 if args.case in ("lost", "unknown") else 200), (status, result)
                assert send("/harden", {})[0] == 200
                status, result = send(root + "online-scripts/task-action-requests/" + identifier)
                assert status == 200, (status, result)
                receipt = result["receipt"]
                assert receipt["status"] == ("unknown" if args.case == "unknown" else observations[-1][0]), receipt
                assert len(observations) == 1, observations
                assert len(source_calls) == (1 if args.action in ("task_link", "refresh_task_link") else 0), source_calls
            proof = send("/evidence")[1]
            assert proof["unchanged"] and not proof["violations"], proof
            print(json.dumps({"task_self_test": True, "action": args.action, "case": args.case}), flush=True)
        finally:
            server.shutdown()
            worker.join(5)
            server.server_close()
            if worker.is_alive():
                raise RuntimeError("task fixture did not finish")


if __name__ == "__main__":
    main()
