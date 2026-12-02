"""Loopback installation actions with real executors and immutable-result traps."""

import argparse
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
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
        raise RuntimeError("Installation fixture backend revision mismatch")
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
        from fls_manager.online_scripts import source, constants, tasks, install as worker
        from fls_manager.online_scripts.logs import online_install_log_file
        from fls_manager.routes.online_scripts import install, logs
        from fls_manager import models, storage
        token, parent = "route-component-token", "d" * 32
        save_config({"admin_token": token})
        calls, observations, violations, originals = [], [], [], {}
        starts, scheduler_calls, source_calls = [], [], []
        effects, actions, hardened = {}, None, False
        raw = b"#!/bin/sh\nprintf 'installed\\n'\n"

        class ScriptSource(BaseHTTPRequestHandler):
            def do_GET(self):
                source_calls.append(self.path)
                self.send_response(200)
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

            def log_message(self, *_):
                pass

        script_server = ThreadingHTTPServer(("127.0.0.1", 0), ScriptSource)
        script_thread = threading.Thread(target=script_server.serve_forever)
        script_thread.start()

        def stop_source():
            script_server.shutdown()
            script_server.server_close()
            script_thread.join(5)
            if script_thread.is_alive():
                raise RuntimeError("installation source fixture did not finish")

        overrides.callback(stop_source)
        item = {"id": "demo", "name": "Private script", "type": "raw",
            "link": f"http://127.0.0.1:{script_server.server_port}/demo.sh", "link_name": "demo.sh",
            "install": "true",
            "task_cron": [{"name": "Daily", "command": "echo fixture", "cron": ""}]}
        source.save_online_script_cache([item])
        item = install.get_online_script("demo")
        target = base / "scripts" / "demo.sh"
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(b"original\n")
        log = online_install_log_file(parent, item["name"])
        log.parent.mkdir(parents=True, exist_ok=True)
        log.write_text("downloaded\n", encoding="utf-8")
        startup = args.action == "install_start_retry"
        info = {"id": parent, "script_id": "demo", "script_name": item["name"], "log_file": str(log),
            "running": False, "status": "启动失败" if startup else "失败",
            "phase": "startup_receipt_failed" if startup else "importing_tasks", "returncode": None,
            "error": "fixture failure", "proxy_id": "", "force": True,
            "import_task": not startup, "enable_task": False,
            "selected_task_indexes": [] if startup else ["1"],
            "selected_tasks": [] if startup else item["task_cron"],
            "target_path": str(target), "start_time": 1, "retry_of": "",
            "script_fingerprint": install._online_install_script_fingerprint(item)}
        worker.capture_install_outputs(info, target)
        if args.action in ("install", "install_retry"):
            info.update(import_task=False, selected_task_indexes=[], selected_tasks=[], phase="downloading")
            target.unlink()
        constants.persist_online_install(info)

        def scheduler():
            scheduler_calls.append("reload")

        for owner in (tasks, install):
            overrides.enter_context(patch.object(owner, "reload_scheduler", side_effect=scheduler))
        headers = {"X-Token": token, "X-FLS-Installation": app.config["NATIVE_INSTALLATION"]["installation_id"]}
        route = "/api/online-scripts/" + args.action.replace("_", "-") + "/" + ("demo" if args.action == "install" else parent)
        def prepare_pending():
            if args.action == "install_task_confirm":
                real_write = storage._write_json_unlocked

                def lose_task_ack(path, data):
                    result = real_write(path, data)
                    if path == models.TASK_FILE:
                        raise OSError("controlled task acknowledgement loss")
                    return result

                with patch.object(storage, "_write_json_unlocked", side_effect=lose_task_ack):
                    response = app.test_client().post("/api/online-scripts/install-task-retry/" + parent, headers=headers)
                assert response.status_code == 503, response.json
            if args.action == "install_reload":
                with patch.object(tasks, "reload_scheduler", side_effect=RuntimeError("controlled pending scheduler")):
                    response = app.test_client().post("/api/online-scripts/install-task-retry/" + parent, headers=headers)
                assert response.status_code == 503, response.json
        if args.action == "install_stop":
            info.update(running=True, status="运行中", phase="installing")
            constants.persist_online_install(info)
            constants.ONLINE_INSTALL_RUNNING[parent] = info
            with constants.ONLINE_INSTALL_LOCK:
                constants.ONLINE_INSTALL_LOCK.claim(parent)

        def start(**options):
            starts.append(options["install_id"])
            worker.install_worker(**options)

        overrides.enter_context(patch.object(install, "start_install_thread", side_effect=start))

        def unexpected(*values, **kwargs):
            violations.append("unexpected current-state read or side effect")
            raise AssertionError(violations[-1])

        for name in ("fls_manager.notify.send_one", "fls_manager.task_runner.run_task_now"):
            overrides.enter_context(patch(name, side_effect=unexpected))
        if args.case != "legacy":
            from fls_manager import online_install_actions as actions
            observe = install.observe

            def observed(*values, **kwargs):
                observations.append([*values, kwargs.get("child_install_id")])
                return observe(*values, **kwargs)

            overrides.enter_context(patch.object(install, "observe", side_effect=observed))
            overrides.enter_context(patch.object(worker, "observe", side_effect=observed))
            if args.case == "unknown":
                write = actions._write

                def terminal(row, key):
                    if row["state"] == "finished":
                        raise OSError("controlled original install terminal write failure")
                    return write(row, key)

                overrides.enter_context(patch.object(actions, "_write", side_effect=terminal))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def lose_reply(response):
            if request.method == "POST" and getattr(g, "online_install_action", None) is not None:
                stored = constants.get_online_install_job(parent)
                effects.update(tasks=len(models.load_tasks()), target_downloaded=target.exists() and target.read_bytes() == raw,
                    stop_requested=bool(stored and stored.get("stop_requested")), still_running=bool(stored and stored.get("running")))
                if args.case == "lost":
                    response = jsonify(ok=False, msg="fixture installation reply lost")
                    response.status_code = 503
            return response

        prepare_pending()
        calls.clear()
        observations.clear()
        scheduler_calls.clear()

        control = Flask("install-evidence")

        @control.post("/harden")
        def harden():
            nonlocal hardened
            if hardened:
                raise AssertionError("fixture hardened twice")
            for path in (base / ".online_install_actions").glob("*.json"):
                originals[path] = path.read_bytes()
            constants.ONLINE_INSTALL_RUNNING.clear()
            constants.ONLINE_INSTALL_JOBS_FILE.unlink(missing_ok=True)
            source.save_online_script_cache([])
            if actions is not None:
                for name in ("_locked", "_write"):
                    overrides.enter_context(patch.object(actions, name, side_effect=unexpected))
            for owner, names in (
                (install, ("get_online_install_job", "_start_install_job", "reload_scheduler")),
                (logs, ("get_online_install_job", "tail_file")),
                (models, ("load_tasks",)),
                (source, ("read_cache_text", "save_online_script_cache")),
            ):
                for name in names:
                    overrides.enter_context(patch.object(owner, name, side_effect=unexpected))
            hardened = True
            return jsonify(ok=True)

        @control.get("/evidence")
        def evidence():
            return jsonify(calls=calls, observations=observations, starts=starts, scheduler_calls=scheduler_calls,
                source_calls=source_calls, effects=effects, violations=violations, hardened=hardened,
                unchanged=all(path.read_bytes() == data for path, data in originals.items()))

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/install-pair": app}), request_handler=QuietHandler)
        thread = threading.Thread(target=server.serve_forever)
        origin = f"http://127.0.0.1:{server.server_port}"
        thread.start()
        try:
            print(json.dumps({"install_ready": True, "revision": revision, "base_url": origin + "/install-pair",
                "origin": origin, "target": parent, "token": token}), flush=True)
            if not args.self_test:
                sys.stdin.readline()
                return
            import urllib.error
            import urllib.request

            def send(path, body=None):
                req = urllib.request.Request(origin + path,
                    data=None if body is None else json.dumps(body).encode(),
                    headers={**headers, "Content-Type": "application/json"})
                try:
                    response = urllib.request.urlopen(req, timeout=20)
                except urllib.error.HTTPError as error:
                    response = error
                with response:
                    payload = response.read()
                    if response.headers.get_content_type() == "application/json":
                        payload = json.loads(payload)
                    else:
                        payload = payload.decode("utf-8")
                    return response.status, payload

            if args.action == "install":
                status, catalog = send("/install-pair/api/online-scripts/catalog")
                assert status == 200 and catalog["items"][0]["has_install"] is True, catalog
                status, detail = send("/install-pair/api/online-scripts/detail/demo")
                assert status == 200 and detail["item"]["has_install"] is True, detail
            status, _ = send("/install-pair/api/online-scripts/install-action-capabilities")
            if args.case == "legacy":
                assert status == 404
            else:
                body = {"request_id": "a" * 32, "record_result": True}
                if args.action in ("install", "install_retry"):
                    body.update(proxy_id="", force=False)
                if args.action == "install":
                    body.update(import_task=False, enable_task=False, task_indexes=[])
                status, result = send("/install-pair" + route, body)
                assert status == (503 if args.case in ("lost", "unknown") else 200), (status, result)
                assert len(observations) == (2 if args.action == "install_task_retry" else 1), observations
                if args.action == "install_task_retry":
                    assert observations[0][2:4] == ["published", "unknown"], observations
                    assert observations[1][2:4] == ["published", "applied"], observations
                assert send("/harden", {})[0] == 200
                status, result = send("/install-pair/api/online-scripts/install-action-requests/" + "a" * 32)
                assert status == 200, result
                assert result["receipt"]["status"] == ("unknown" if args.case == "unknown" else observations[-1][0]), result
            proof = send("/evidence")[1]
            assert proof["unchanged"] and not proof["violations"], proof
            print(json.dumps({"install_self_test": True, "action": args.action, "case": args.case}), flush=True)
        finally:
            server.shutdown()
            thread.join(5)
            server.server_close()
            if thread.is_alive():
                raise RuntimeError("installation HTTP fixture did not finish")


if __name__ == "__main__":
    main()
