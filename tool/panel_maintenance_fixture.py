"""Serve the exact backend with a disposable source repository on loopback."""

import argparse
import json
from pathlib import Path
import subprocess
import sys
import threading


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--backend", required=True, type=Path)
    parser.add_argument("--revision", required=True)
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(["git", "-C", str(backend), "rev-parse", "HEAD"], text=True).strip()
    if actual != args.revision:
        raise RuntimeError("Maintenance fixture backend revision mismatch")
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

    with isolated_fls_env(token="maintenance-fixture-token") as base:
        def git(*values):
            return subprocess.check_output(["git", "-C", str(base), *values], stderr=subprocess.DEVNULL, text=True).strip()

        git("init", "-q")
        git("config", "user.email", "fixture@example.invalid")
        git("config", "user.name", "Fixture")
        for index in range(12):
            (base / "source.txt").write_text(str(index), encoding="utf-8")
            git("add", "source.txt")
            git("commit", "-q", "-m", f"Local source {index}")
        head = git("rev-parse", "HEAD")
        git("remote", "add", "origin", "disabled://private.invalid/not-accessed")
        (base / "source.txt").write_text("user changes", encoding="utf-8")
        (base / "version.json").write_text(json.dumps({"version": "startup-fixture", "versionCode": 17}), encoding="utf-8")
        index_before = (base / ".git" / "index").read_bytes()
        app = load_app()
        (base / "version.json").write_text(json.dumps({"version": "source-fixture", "versionCode": 18}), encoding="utf-8")
        calls, commands = [], []
        from fls_manager import service_info
        read_git = service_info._read_git

        def record(args, deadline):
            commands.append(args[0])
            return read_git(args, deadline)
        service_info._read_git = record

        @app.before_request
        def record_request():
            calls.append({"method": request.method, "path": request.path})

        control = Flask("maintenance-evidence")

        @control.get("/evidence")
        def evidence():
            return jsonify(requests=calls, commands=commands, head=head,
                           source_unchanged=(base / "source.txt").read_text(encoding="utf-8") == "user changes",
                           index_unchanged=(base / ".git" / "index").read_bytes() == index_before)

        server = make_server("127.0.0.1", 0, DispatcherMiddleware(control, {"/maintenance-pair": app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        print(json.dumps({"maintenance_ready": True, "revision": actual,
                          "base_url": f"http://127.0.0.1:{server.server_port}/maintenance-pair",
                          "evidence_url": f"http://127.0.0.1:{server.server_port}/evidence"}), flush=True)
        try:
            sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError("Maintenance fixture worker did not stop")


if __name__ == "__main__":
    main()
