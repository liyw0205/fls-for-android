"""Serve pinned action recovery routes with isolated data and lost POST replies."""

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
        raise RuntimeError('Action fixture backend revision mismatch')
    subprocess.run(['git', '-C', str(backend), 'diff', '--exit-code', 'HEAD', '--', 'fls_manager'], check=True)
    sys.path.insert(0, str(backend / 'tests'))
    sys.path.insert(0, str(backend))
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app
    from test_bulk_workflows import sample_task

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token=None) as base, ExitStack() as overrides:
        app = load_app()
        from fls_manager import models
        from fls_manager import proxy_checks
        from fls_manager.config import load_config, save_config
        save_config({'admin_token': 'recovery-fixture-token'})
        models.save_tasks([sample_task('task-a', env={'PRIVATE': 'must-not-return'}, config_path='conf/recovery.yml')])
        models.save_global_env({'PRIVATE_KEY': 'private-original'})
        config = base / 'scripts' / 'conf' / 'recovery.yml'
        config.parent.mkdir(parents=True, exist_ok=True)
        config.write_text('private=original\n', encoding='utf-8')
        calls, originals = [], {}
        launches, probes, sends = [], [], []

        def unexpected_send(*args, **kwargs):
            sends.append('unexpected')
            raise AssertionError('Configuration recovery must never send a notification')

        overrides.enter_context(patch('fls_manager.notify.send_one', side_effect=unexpected_send))

        def probe(_proxy, item):
            probes.append(item['mode'])
            return dict(status='succeeded', reachable=True, http_success=True,
                status_code=200, elapsed_ms=3, error_code='')

        def launch(check_id, proxy, key):
            launches.append(check_id)
            proxy_checks._run(check_id, proxy, key)

        overrides.enter_context(patch.object(proxy_checks, '_probe', side_effect=probe))
        overrides.enter_context(patch.object(proxy_checks, '_launch', side_effect=launch))

        @app.before_request
        def record():
            calls.append({'method': request.method, 'path': request.path})

        @app.after_request
        def lose_reply(response):
            if request.method == 'POST' and request.path.startswith(('/api/task/', '/api/collection/', '/api/tasks/', '/api/env/mutate', '/api/config/settings', '/api/config/apply', '/api/proxy/settings', '/api/proxy/checks', '/api/notify/settings')):
                for directory in ('task_bulk_requests', 'collection_save_requests', 'collection_delete_requests', 'global_env_requests', 'config_requests', 'proxy_requests', 'proxy_checks', 'notify_requests'):
                    for path in (base / 'data' / directory).glob('*.json'):
                        originals.setdefault(str(path), path.read_bytes())
                for path in (base / '.task_config_requests').glob('*.json'):
                    originals[str(path)] = path.read_bytes()
                request_id = (response.get_json(silent=True) or {}).get('request_id')
                if request.path != '/api/collection/save' and not (
                        request.path == '/api/env/mutate' and request_id == 'f' * 32
                        or request.path == '/api/config/settings' and request_id == '2' * 32):
                    response = jsonify(ok=False, msg='fixture response lost after commit')
                    response.status_code = 503
            return response

        control = Flask('action-evidence')
        env_snapshot = {}
        settings_snapshot = {}
        proxy_snapshot = {}
        check_snapshot = {}
        notify_snapshot = {}

        @control.get('/evidence')
        def evidence():
            env_files = {str(path): path.read_bytes() for path in (base / 'data').rglob('*')
                         if path.is_file() and (path.name == 'global_env.json' or path.parent.name == 'global_env_requests')}
            if not env_snapshot:
                env_snapshot.update(env_files)
            settings_files = {str(path): path.read_bytes() for path in (base / 'data').rglob('*')
                              if path.is_file() and (path.name in ('config.json', 'config_apply_state.json') or path.parent.name == 'config_requests')}
            if not settings_snapshot:
                settings_snapshot.update(settings_files)
            proxy_files = {str(path): path.read_bytes() for path in (base / 'data').rglob('*')
                           if path.is_file() and (path.name == 'proxies.json' or path.parent.name == 'proxy_requests')}
            if not proxy_snapshot:
                proxy_snapshot.update(proxy_files)
            check_files = {str(path): path.read_bytes() for path in (base / 'data/proxy_checks').glob('*.json')}
            if not check_snapshot:
                check_snapshot.update(check_files)
            notify_files = {str(path): path.read_bytes() for path in (base / 'data/notify_requests').glob('*.json')}
            if not notify_snapshot:
                notify_snapshot.update(notify_files)
            return jsonify(requests=list(calls), pinned=models.get_task('task-a').get('pinned'),
                config_saved=config.read_text(encoding='utf-8') == 'private=config-saved\n',
                env_saved=models.load_global_env() == {'PRIVATE_KEY': 'private-later'},
                env_files_unchanged=env_files == env_snapshot,
                settings_saved=load_config()['random_delay_seconds'] == 23,
                settings_token_rotated=load_config()['admin_token'] == 'private-rotated-fixture-token',
                settings_files_unchanged=settings_files == settings_snapshot,
                proxies_deleted=models.load_proxies() == [],
                proxy_files_unchanged=proxy_files == proxy_snapshot,
                check_files_unchanged=check_files == check_snapshot,
                check_launches=list(launches), check_probes=list(probes),
                notify_deleted=load_config().get('notify_items') == [] and load_config().get('notify_default_ids') == [],
                notify_files_unchanged=notify_files == notify_snapshot, notify_sends=list(sends),
                receipt_bytes_unchanged=all(Path(path).read_bytes() == raw for path, raw in originals.items()))

        server = make_server('127.0.0.1', 0, DispatcherMiddleware(control, {'/action-pair': app}), request_handler=QuietHandler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        print(json.dumps({'action_ready': True, 'revision': actual,
            'base_url': f'http://127.0.0.1:{server.server_port}/action-pair',
            'evidence_url': f'http://127.0.0.1:{server.server_port}/evidence'}), flush=True)
        try:
            sys.stdin.readline()
        finally:
            server.shutdown()
            server.server_close()
            worker.join(5)
            if worker.is_alive():
                raise RuntimeError('Action fixture did not stop')


if __name__ == '__main__':
    main()
