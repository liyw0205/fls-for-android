"""Serve one interrupted real data transaction with its original native session."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import signal
import subprocess
import sys
from unittest.mock import patch


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--backend', type=Path, required=True)
    parser.add_argument('--revision', required=True)
    parser.add_argument('--mode', choices=('normal', 'lost', 'fail-result', 'orphan', 'missing', 'expired', 'legacy'), default='normal')
    parser.add_argument('--self-test', action='store_true')
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    revision = subprocess.check_output(['git', '-C', str(backend), 'rev-parse', 'HEAD'], text=True).strip()
    if revision != args.revision:
        raise RuntimeError('Data recovery fixture revision mismatch')
    subprocess.run(['git', '-C', str(backend), 'diff', '--exit-code', 'HEAD', '--', 'fls_manager'], check=True)
    sys.path[:0] = [str(backend / 'tests'), str(backend)]
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from tests.test_notify_action_recovery import isolated_app
    from tests.test_bulk_workflows import TOKEN

    class InterruptedCommit(BaseException):
        pass

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_app() as (app, base), ExitStack() as overrides:
        import os
        from fls_manager import backup_actions, backup_commit
        from fls_manager.config import save_config
        from fls_manager.routes.backup import native_api as api, restore
        calls, snapshots = [], {}

        @app.after_request
        def observe(response):
            if '-action-requests/' in request.path and response.status_code == 200:
                identifier = response.json['receipt']['request_id']
                path = base / '.backup_action_requests' / (identifier + '.json')
                snapshots.setdefault(path, path.read_bytes())
            if (args.mode == 'lost' and request.method == 'POST'
                    and request.path.startswith('/api/backup/native/')
                    and 200 <= response.status_code < 300):
                response = jsonify(ok=False, msg='fixture response lost after effect')
                response.status_code = 503
            call = request.environ.get('data_pair_call')
            if call is not None:
                call['status'] = response.status_code
            return response

        save_config({'admin_token': TOKEN})
        os.environ.pop('FLS_TOKEN', None)
        client = app.test_client()
        response = client.post('/api/auth/session', json={'token': TOKEN})
        assert response.status_code == 200 and response.json['authenticated']
        csrf = response.json['csrf_token']
        cookie = 'fls_native_session=' + client.get_cookie('fls_native_session').value
        installation = app.config['NATIVE_INSTALLATION']['installation_id']
        target = 'a' * 32
        if args.mode != 'legacy':
            from fls_manager import backup_recovery_auth as grants
            with app.test_request_context('/api/backup/native/restores', method='POST',
                    headers={'Cookie': cookie, 'X-CSRF-Token': csrf}):
                owner = grants.capture_owner(base)

        api._release_process_lease(api._try_process_lease(api.RESTORE_PROCESS_LOCK_PATH))
        api._ensure_private_directory(api.RESTORE_DIR)
        api._write_native_restore(dict(
            version=1, request_id=target, preflight_id='b' * 32, archive_sha256='c' * 64,
            archive_size_bytes=12, filename='full.tar.gz', restore_items=['data'],
            restore_dependencies=False, state='committing', live_state_unchanged=False,
            scheduler_state='pending', scheduler_operation_id='', scheduler_error='',
            dependency_state='not_requested', dependency_operation_id='', dependency_error='',
            dependency_output='', error='', created_at=1, updated_at=2))
        context, _ = backup_actions.prepare_restore(target, 'submit', {}, app.secret_key, restore_id=target)
        backup_actions.finish(context, 'accepted', 'restore_submitted')
        original_path = base / '.backup_action_requests' / (target + '.json')
        original_bytes = original_path.read_bytes()
        config_bytes = (base / 'data/config.json').read_bytes()
        archive = base / 'archive-data'
        archive.mkdir()
        (archive / 'config.json').write_bytes(b'{"theme":"dark"}')
        entry = restore._stage_restore_directory(archive, restore.DATA_DIR)
        rename = backup_commit._rename

        def interrupt(source, destination, identity):
            rename(source, destination, identity)
            raise InterruptedCommit()

        def authorize(row):
            grants.issue_grant(base, row, owner, key=app.secret_key)

        with app.app_context(), patch.object(backup_commit, '_rename', side_effect=interrupt):
            try:
                restore._commit_restore_directories([entry], preserve_runtime_identity=True,
                    request_id=target, **({'before_move': authorize} if args.mode != 'legacy' else {}))
            except InterruptedCommit:
                pass
            else:
                raise AssertionError('Data fixture did not interrupt a real rename')
        assert not (base / 'data').exists()
        assert (entry['workspace'] / 'previous/config.json').read_bytes() == config_bytes
        if args.mode == 'orphan':
            api._native_restore_path(target).write_bytes(b'{damaged-original')
        elif args.mode == 'missing':
            api._native_restore_path(target).unlink()
        elif args.mode == 'expired':
            from fls_manager import backup_recovery_requests
            grant = grants.read_grant(base, target, key=app.secret_key)
            overrides.enter_context(patch.object(backup_recovery_requests.time, 'time', return_value=grant['expires_at']))

        real_write = backup_actions._write

        def write(row, key):
            if args.mode == 'fail-result' and row['request_id'] != target and row['state'] == 'finished':
                raise OSError('Fixture result publication failed after directory effect')
            return real_write(row, key)

        overrides.enter_context(patch.object(backup_actions, '_write', side_effect=write))

        def unexpected(*values, **options):
            raise AssertionError('Fixture attempted external execution')

        for name in ('requests.sessions.Session.request', 'fls_manager.notify.send_one',
                     'fls_manager.task_runner.run_task_now',
                     'fls_manager.routes.backup.native_api.DependencyProcess'):
            overrides.enter_context(patch(name, side_effect=unexpected))

        control = Flask('data-recovery-proof')

        @control.get('/proof')
        def proof():
            journal = backup_commit.read(base, target)
            config = base / 'data/config.json'
            return jsonify(calls=calls, target=target, mode=args.mode,
                data_present=config.exists(), original_config_restored=config.exists() and config.read_bytes() == config_bytes,
                journal_state=None if journal is None else journal['state'],
                original_unchanged=original_path.read_bytes() == original_bytes,
                queried_results_unchanged=all(path.read_bytes() == content for path, content in snapshots.items()),
                action_records=len(list((base / '.backup_action_requests').glob('*.json'))),
                previous_present=(entry['workspace'] / 'previous').exists())

        application = DispatcherMiddleware(control, {'/data-pair': app})

        def observed(environ, start_response):
            path = environ.get('PATH_INFO', '')
            if path.startswith('/data-pair/'):
                call = dict(method=environ['REQUEST_METHOD'], path=path[len('/data-pair'):],
                    cookie=bool(environ.get('HTTP_COOKIE')), csrf=bool(environ.get('HTTP_X_CSRF_TOKEN')),
                    installation=environ.get('HTTP_X_FLS_INSTALLATION'),
                    scope=environ.get('HTTP_X_FLS_RECOVERY_RESTORE'), token=bool(environ.get('HTTP_X_TOKEN')))
                calls.append(call)
                environ['data_pair_call'] = call
            return application(environ, start_response)

        server = make_server('127.0.0.1', 0, observed, request_handler=QuietHandler)
        origin = 'http://127.0.0.1:' + str(server.server_port)

        def terminate(signum, frame):
            raise SystemExit(0)

        signal.signal(signal.SIGTERM, terminate)
        try:
            if not args.self_test:
                print(json.dumps(dict(data_ready=True, revision=revision, origin=origin,
                    base_url=origin + '/data-pair', cookie=cookie, csrf=csrf,
                    installation=installation, target=target)), flush=True)
                server.serve_forever()
            else:
                import threading
                import urllib.error
                import urllib.request
                threading.Thread(target=server.serve_forever, daemon=True).start()
                headers = {'Cookie': cookie, 'X-CSRF-Token': csrf, 'X-FLS-Installation': installation,
                           'Content-Type': 'application/json'}

                def send(path, body=None):
                    req = urllib.request.Request(origin + path, headers=headers,
                        data=None if body is None else json.dumps(body).encode())
                    try:
                        response = urllib.request.urlopen(req, timeout=20)
                    except urllib.error.HTTPError as error:
                        response = error
                    with response:
                        return response.status, json.loads(response.read())

                prefix = '/data-pair/api'
                assert send(prefix + '/about/native/installation')[0] == 503
                allowed = args.mode not in ('legacy', 'expired')
                status, original = send(prefix + '/backup/native/restore-action-requests/' + target)
                assert status == (200 if allowed else 503), original
                headers['X-FLS-Recovery-Restore'] = target
                assert send(prefix + '/about/native/installation')[0] == (200 if allowed else 503)
                assert send(prefix + '/tasks')[0] == 503
                if allowed:
                    status, row = send(prefix + '/backup/native/directory-maintenance/' + target)
                    assert status == 200 and row['directory']['restore_items'] == ['data'], row
                    orphan = args.mode in ('orphan', 'missing')
                    path = ('/backup/native/directory-maintenance/' + target + '/recover' if orphan
                            else '/backup/native/restores/' + target + '/recover-directories')
                    body = dict(request_id='d' * 32, record_result=True, confirm=True)
                    if orphan:
                        body['version'] = row['directory']['version']
                    status, result = send(prefix + path, body)
                    assert status == (503 if args.mode in ('lost', 'fail-result') else 200), result
                    kind = 'maintenance' if orphan else 'restore'
                    status, result = send(prefix + '/backup/native/' + kind + '-action-requests/' + 'd' * 32)
                    assert status == 200, result
                    assert result['receipt']['code'] == ('interrupted' if args.mode == 'fail-result' else 'directories_rolled_back'), result
                _, evidence = send('/proof')
                assert evidence['data_present'] == allowed, evidence
                assert evidence['original_unchanged'] and evidence['queried_results_unchanged'], evidence
                print(json.dumps(dict(self_test_passed=True, mode=args.mode, data_moved=True,
                    rolled_back=evidence['original_config_restored'], posts=sum(call['method'] == 'POST' for call in calls))), flush=True)
        finally:
            server.server_close()


if __name__ == '__main__':
    main()
