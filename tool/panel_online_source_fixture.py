"""Exercise original source-management results through an isolated real HTTP app."""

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
    parser.add_argument("--action", choices=("source_save", "refresh", "refresh_retry", "refresh_confirm", "refresh_recover"), required=True)
    parser.add_argument("--case", choices=("normal", "lost", "terminal", "missing", "corrupt", "legacy"), default="normal")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Source fixture backend revision mismatch")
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
        from fls_manager.online_scripts import source, constants
        from fls_manager.routes.online_scripts import source_json, refresh
        actions = None
        if args.case != "legacy":
            from fls_manager import online_source_actions as actions
        token, identifier, parent = "source-fixture-token", "a" * 32, "b" * 32
        save_config({"admin_token": token})
        source.save_online_script_cache([])
        calls, effects, violations, originals = [], [], [], {}
        hardened = False

        def unexpected(*values, **kwargs):
            violations.append("unexpected mutable read or side effect")
            raise AssertionError(violations[-1])

        for target in ("requests.sessions.Session.request", "fls_manager.notify.send_one", "fls_manager.task_runner.run_task_now"):
            overrides.enter_context(patch(target, side_effect=unexpected))

        def join_refresh():
            for worker in threading.enumerate():
                if worker.name == "fls-online-scripts-refresh":
                    worker.join(10)
                    if worker.is_alive():
                        raise RuntimeError("source fixture worker did not exit")

        if args.action in ("refresh_retry", "refresh_confirm", "refresh_recover"):
            fingerprint = source.online_script_cache_fingerprint()
            constants.update_online_refresh_state(id="c" * 32, request_id=parent, running=False,
                status="失败" if args.action == "refresh_retry" else "结果未知", error="controlled original failure",
                expected_cache_fingerprint=fingerprint, published_cache_fingerprint=fingerprint,
                source_fingerprint=source.online_script_source_fingerprint())
            if args.action == "refresh_recover":
                constants.ONLINE_REFRESH_HISTORY_FILE.write_text("{}", encoding="utf-8")

        class Download:
            status_code = 200
            headers = {}

            def iter_content(self, **kwargs):
                yield b"[]"

            def close(self):
                pass

        def download(*values, **kwargs):
            effects.append("download")
            return Download()

        overrides.enter_context(patch.object(source.requests, "get", side_effect=download))
        tracked = {
            "source_save": (source_json, "save_online_script_cache"),
            "refresh_confirm": (refresh, "confirm_online_refresh_result"),
            "refresh_recover": (refresh, "recover_online_refresh_receipt"),
        }
        if args.action in tracked:
            owner, name = tracked[args.action]
            original_effect = getattr(owner, name)

            def effect(*values, **kwargs):
                effects.append(args.action)
                return original_effect(*values, **kwargs)

            overrides.enter_context(patch.object(owner, name, side_effect=effect))

        if args.case == "terminal":
            write = actions._write

            def terminal(row, key):
                if row["state"] == "finished":
                    raise OSError("controlled terminal source write failure")
                return write(row, key)

            overrides.enter_context(patch.object(actions, "_write", side_effect=terminal))

        @app.before_request
        def record():
            calls.append({"method": request.method, "path": request.path})

        @app.after_request
        def change_reply(response):
            if request.method not in ("POST", "PUT"):
                return response
            context = getattr(g, "online_source_action", None)
            if context is None:
                return response
            path = base / ".online_source_requests" / (context.row["request_id"] + ".json")
            if args.case == "missing":
                path.unlink()
            elif args.case == "corrupt":
                row = json.loads(path.read_bytes())
                row["signature"] = "f" * 64
                path.write_text(json.dumps(row), encoding="utf-8")
            if args.case in ("lost", "terminal", "missing", "corrupt"):
                response = jsonify(ok=False, msg="fixture source reply lost")
                response.status_code = 503
            return response

        control = Flask("source-evidence")

        @control.post("/harden")
        def harden():
            nonlocal hardened
            if hardened:
                raise AssertionError("fixture hardened twice")
            join_refresh()
            source.save_online_script_cache([{"id": "later", "name": "changed current source", "type": "raw", "link": "https://example.invalid/later.sh"}])
            constants.ONLINE_REFRESH_STATE_FILE.unlink(missing_ok=True)
            constants.ONLINE_REFRESH_HISTORY_FILE.unlink(missing_ok=True)
            if actions is not None:
                for path in (base / ".online_source_requests").glob("*.json"):
                    originals[path] = path.read_bytes()
                for name in ("_locked", "_write"):
                    overrides.enter_context(patch.object(actions, name, side_effect=unexpected))
            for owner, names in (
                (source_json, ("read_cache_text", "save_online_script_cache")),
                (refresh, ("get_online_refresh_state", "get_online_refresh_history_page", "start_refresh_thread",
                           "confirm_online_refresh_result", "recover_online_refresh_receipt", "reserve_online_refresh")),
                (source, ("read_cache_text", "save_online_script_cache")),
            ):
                for name in names:
                    overrides.enter_context(patch.object(owner, name, side_effect=unexpected))
            hardened = True
            return jsonify(ok=True)

        @control.get("/evidence")
        def evidence():
            return jsonify(calls=calls, effects=effects, violations=violations, hardened=hardened,
                unchanged=all(path.read_bytes() == raw for path, raw in originals.items()))

        server = worker = None
        try:
            server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/source-pair": app}), request_handler=QuietHandler)
            origin = "http://127.0.0.1:" + str(server.server_port)
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            print(json.dumps({"source_ready": True, "revision": actual, "base_url": origin + "/source-pair",
                "origin": origin, "target": parent, "token": token}), flush=True)
            if not args.self_test:
                sys.stdin.readline()
            else:
                import urllib.error
                import urllib.request
                headers = {"X-Token": token, "Content-Type": "application/json"}

                def send(path, body=None, method=None):
                    req = urllib.request.Request(origin + path, data=None if body is None else json.dumps(body).encode(), headers=headers, method=method)
                    try:
                        response = urllib.request.urlopen(req, timeout=15)
                    except urllib.error.HTTPError as error:
                        response = error
                    with response:
                        raw = response.read()
                        return response.status, json.loads(raw) if response.headers.get_content_type() == "application/json" else None

                root = "/source-pair"
                headers["X-FLS-Installation"] = send(root + "/api/about/native/installation")[1]["installation"]["installation_id"]
                capability, _ = send(root + "/api/online-scripts/source-action-capabilities")
                if args.case == "legacy":
                    assert capability == 404
                else:
                    assert capability == 200
                    body = {"request_id": identifier, "record_result": True}
                    route = root + "/api/online-scripts/"
                    if args.action == "source_save":
                        route += "source"
                        body.update(json_text='[{"id":"demo","name":"private source","type":"raw","link":"https://example.invalid/private.sh"}]',
                            cache_revision=send(route)[1]["cache_revision"])
                    else:
                        route += args.action.replace("_", "-")
                        if args.action != "refresh":
                            route += "/" + parent
                        if args.action in ("refresh", "refresh_retry"):
                            body["proxy_id"] = ""
                    status, result = send(route, body, "PUT" if args.action == "source_save" else "POST")
                    assert status in ({503} if args.case in ("lost", "terminal", "missing", "corrupt") else {200, 202}), (status, result)
                    assert send("/harden", {})[0] == 200
                    status, result = send(root + "/api/online-scripts/source-action-requests/" + identifier)
                    assert status == {"missing": 404, "corrupt": 503}.get(args.case, 200), (status, result)
                    if status == 200:
                        expected = "unknown" if args.case == "terminal" else {
                            "source_save": "saved", "refresh": "accepted", "refresh_retry": "accepted",
                            "refresh_confirm": "confirmed", "refresh_recover": "repaired"}[args.action]
                        assert result["receipt"]["status"] == expected, result
                proof = send("/evidence")[1]
                assert proof["unchanged"] and not proof["violations"], proof
                assert len(proof["effects"]) == (0 if args.case == "legacy" else 1), proof
                print(json.dumps({"source_self_test": True, "action": args.action, "case": args.case, "proof": proof}), flush=True)
        finally:
            join_refresh()
            if worker is not None and worker.is_alive():
                server.shutdown()
                worker.join(5)
            if server is not None:
                server.server_close()


if __name__ == "__main__":
    main()
