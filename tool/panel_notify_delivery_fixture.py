"""Serve isolated original-delivery receipts with two controlled send outcomes."""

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
    parser.add_argument('--backend', required=True, type=Path)
    parser.add_argument('--revision', required=True)
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(['git', '-C', str(backend), 'rev-parse', 'HEAD'], text=True).strip()
    if actual != args.revision:
        raise RuntimeError('Delivery fixture backend revision mismatch')
    subprocess.run(['git', '-C', str(backend), 'diff', '--exit-code', 'HEAD', '--', 'fls_manager'], check=True)
    sys.path.insert(0, str(backend / 'tests'))
    sys.path.insert(0, str(backend))
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    class HeldThread:
        jobs = []

        def __init__(self, *, target, args, daemon):
            self.target, self.args = target, args

        def start(self):
            self.jobs.append(self)

        @classmethod
        def finish(cls):
            while cls.jobs:
                job = cls.jobs.pop(0)
                job.target(*job.args)

    with isolated_fls_env(token=None) as base, ExitStack() as overrides:
        app = load_app()
        from fls_manager import notify, notify_deliveries as service
        from fls_manager.config import load_config, save_config
        from fls_manager.notify_transport import SendResult
        save_config({'admin_token': 'delivery-fixture-token', 'notify_default_ids': ['n'],
            'notify_items': [{'id': 'n', 'name': 'private channel', 'channel': 'webhook', 'enabled': True,
                'config': {'WEBHOOK_URL': 'https://private.example/secret', 'WEBHOOK_BODY': 'secret-body'}}]})
        calls, sends, originals = [], [], {}
        original_start = service.start_delivery

        def sender(item, title, content):
            sends.append(len(sends) + 1)
            return SendResult('unknown', 'timeout') if len(sends) == 1 else SendResult('succeeded', 'accepted')

        def start(data, key, **kwargs):
            return original_start(data, key, sender=sender, thread_factory=HeldThread, **kwargs)

        def unexpected(*args, **kwargs):
            raise AssertionError('Delivery recovery touched live state or performed external I/O')

        overrides.enter_context(patch.object(service, 'start_delivery', side_effect=start))
        overrides.enter_context(patch('fls_manager.notify.send_one', side_effect=unexpected))
        overrides.enter_context(patch('requests.sessions.Session.request', side_effect=unexpected))

        @app.before_request
        def record():
            calls.append({'method': request.method, 'path': request.path})

        @app.after_request
        def lose_reply(response):
            if request.method == 'POST' and request.path.startswith('/api/notify/deliveries/'):
                HeldThread.finish()
                for path in service.REQUEST_DIR.glob('*.json'):
                    originals.setdefault(str(path), path.read_bytes())
                response = jsonify(ok=False, msg='fixture reply lost after original attempt')
                response.status_code = 503
            return response

        control = Flask('delivery-evidence')

        @control.post('/remove-history')
        def remove_history():
            service.write_json(notify.NOTIFY_HISTORY_FILE, [])
            cfg = load_config()
            cfg.update(notify_items=[], notify_default_ids=[])
            save_config(cfg)
            for name in ('_history', '_public_receipt', '_read', 'notification_config', '_save', '_run'):
                overrides.enter_context(patch.object(service, name, side_effect=unexpected))
            return jsonify(ok=True)

        @control.get('/evidence')
        def evidence():
            return jsonify(requests=list(calls), sends=list(sends), receipt_count=len(originals),
                history_removed=json.loads(notify.NOTIFY_HISTORY_FILE.read_bytes()) == [],
                channels_removed=load_config().get('notify_items') == [],
                receipt_bytes_unchanged=all(Path(path).read_bytes() == raw for path, raw in originals.items()))

        server = make_server('127.0.0.1', 0, DispatcherMiddleware(control, {'/delivery-pair': app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        origin = f'http://127.0.0.1:{server.server_port}'
        print(json.dumps({'delivery_ready': True, 'revision': actual, 'base_url': origin + '/delivery-pair',
            'remove_url': origin + '/remove-history', 'evidence_url': origin + '/evidence'}), flush=True)
        try:
            sys.stdin.readline()
        finally:
            HeldThread.finish()
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError('Delivery fixture did not stop')


if __name__ == '__main__':
    main()
