"""Isolated real restore transactions and immutable originals over native HTTP."""

import argparse
from contextlib import ExitStack, contextmanager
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
    parser.add_argument('--legacy', action='store_true')
    parser.add_argument('--unsupported', action='store_true')
    parser.add_argument('--self-test', action='store_true')
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(['git', '-C', str(backend), 'rev-parse', 'HEAD'], text=True).strip()
    if actual != args.revision:
        raise RuntimeError('Restore fixture revision mismatch')
    subprocess.run(['git', '-C', str(backend), 'diff', '--exit-code', 'HEAD', '--', 'fls_manager'], check=True)
    sys.path[:0] = [str(backend / 'tests'), str(backend)]
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app
    from tests.test_bulk_workflows import TOKEN
    from tests.test_native_backup_api import NativeBackupApiTests

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token=TOKEN) as base, ExitStack() as overrides:
        app = load_app()
        if not args.unsupported:
            from fls_manager import backup_commit
        from fls_manager.routes.backup import native_api as native, restore
        calls, originals, effects, entries = [], {}, {}, []
        pending_snapshots, preserved = {}, {}
        failed_ids = set()
        fixture = NativeBackupApiTests()
        release_commit = threading.Event()
        original_before_commit = set()

        def unexpected(*values, **kwargs):
            raise AssertionError('Restore fixture touched commands, network or hardened current state')

        for target in ('requests.sessions.Session.request', 'subprocess.Popen',
                       'fls_manager.notify.send_one', 'fls_manager.task_runner.run_task_now'):
            overrides.enter_context(patch(target, side_effect=unexpected))

        def workers():
            release_commit.set()
            for worker in threading.enumerate():
                if worker.name.startswith(('backup-preflight-', 'backup-native-restore-')):
                    worker.join(10)
                    if worker.is_alive():
                        raise AssertionError('Restore fixture worker did not release its lease')

        if not args.legacy:
            from fls_manager import backup_actions
            write = backup_actions._write
            commit_access = native._native_restore_commit_access

            @contextmanager
            def await_original_query(**options):
                # Query the original before the worker can take an exclusive lease.
                if threading.current_thread().name.startswith('backup-native-restore-'):
                    if not release_commit.wait(30):
                        raise AssertionError('Restore fixture commit was never released')
                with commit_access(**options):
                    yield

            overrides.enter_context(patch.object(native, '_native_restore_commit_access', await_original_query))

            def write_result(row, key):
                if row['request_id'] in failed_ids and row['state'] == 'finished':
                    raise OSError('fixture result publication interrupted after effect')
                return write(row, key)

            overrides.enter_context(patch.object(backup_actions, '_write', side_effect=write_result))

        @app.after_request
        def lose_response(response):
            if '/restore-action-requests/' in request.path and response.status_code == 200:
                row = response.get_json()['receipt']
                path = base / '.backup_action_requests' / (row['request_id'] + '.json')
                originals.setdefault(path, path.read_bytes())
                if row['action'] == 'submit' and not release_commit.is_set():
                    original_before_commit.add(row['request_id'])
            if (not args.legacy and request.method == 'POST' and '/restores' in request.path
                    and 200 <= response.status_code < 300):
                response = jsonify(ok=False, msg='fixture restore response lost')
                response.status_code = 503
            call = request.environ.get('restore_pair_call')
            if call is not None:
                call['status'] = response.status_code
                if response.is_json:
                    payload = response.get_json()
                    if isinstance(payload, dict) and payload.get('code') == 'panel_storage_busy':
                        call['code'] = payload['code']
            return response

        control = Flask('restore-evidence')

        def seed(identifier, **extra):
            row = dict(version=1, request_id=identifier, preflight_id='b' * 32,
                       archive_sha256='d' * 64, archive_size_bytes=12, filename='fixture.tar.gz',
                       restore_items=['scripts'], restore_dependencies=False, state='unknown',
                       live_state_unchanged=False, scheduler_state='not_required',
                       scheduler_operation_id='', scheduler_error='', dependency_state='not_requested',
                       dependency_operation_id='', dependency_error='', dependency_output='',
                       error='', created_at=1, updated_at=2)
            row.update(extra)
            native._write_native_restore(row)

        @control.post('/prepare')
        def prepare():
            workers()
            body = request.get_json()
            identifier, mode = body['restore_id'], body['mode']
            if not isinstance(identifier, str) or len(identifier) != 32 or any(c not in '0123456789abcdef' for c in identifier):
                raise AssertionError('Invalid fixture identifier')
            if body.get('fail_result'):
                failed_ids.add(body['request_id'])
            if mode == 'submit':
                response = fixture.submit_preflight(app.test_client(), identifier)
                workers()
                assert response.status_code == 200, response.get_json()
                if not args.legacy:
                    release_commit.clear()
                return jsonify(response.get_json())
            seed(identifier, state='committing' if mode != 'resolve' else 'unknown')
            if mode == 'resolve':
                return jsonify(ok=True)
            original = base / 'scripts/original.py'
            original.write_bytes(b'original-script\n')
            source = base / ('fixture-' + identifier) / 'scripts'
            source.mkdir(parents=True)
            (source / 'replacement.py').write_bytes(b'replacement-script\n')
            entry = restore._stage_restore_directory(source, restore.SCRIPT_DIR)
            entries.append((identifier, mode, entry))
            if mode == 'committed':
                restore._commit_restore_directories([entry], preserve_runtime_identity=True, request_id=identifier)
            elif mode in ('prepared', 'rolled_back'):
                rename = backup_commit._rename

                def interrupt(source, destination, identity):
                    rename(source, destination, identity)
                    raise KeyboardInterrupt('fixture process interrupted after real rename')

                try:
                    with patch.object(backup_commit, '_rename', side_effect=interrupt):
                        restore._commit_restore_directories([entry], preserve_runtime_identity=True, request_id=identifier)
                except KeyboardInterrupt:
                    pass
                else:
                    raise AssertionError('Directory transaction did not interrupt')
                if mode == 'rolled_back':
                    assert backup_commit.recover(base, identifier) == 'not_applied'
            else:
                raise AssertionError('Unknown fixture mode')
            if args.legacy and mode == 'prepared':
                journal = base / backup_commit.JOURNAL_NAME / (identifier + '.json')
                pending_snapshots[identifier] = (journal.read_bytes(), native._native_restore_path(identifier).read_bytes())
            return jsonify(ok=True)

        @control.post('/capture')
        def capture():
            workers()
            body = request.get_json()
            identifier, mode = body['restore_id'], body['mode']
            row = native._read_native_restore(identifier)
            if args.legacy and mode == 'prepared':
                journal = base / backup_commit.JOURNAL_NAME / (identifier + '.json')
                entry = next(entry for key, _, entry in entries if key == identifier)
                valid = ((journal.read_bytes(), native._native_restore_path(identifier).read_bytes()) == pending_snapshots[identifier]
                         and (entry['workspace'] / 'previous/original.py').read_bytes() == b'original-script\n'
                         and (entry['workspace'] / 'replacement/replacement.py').read_bytes() == b'replacement-script\n'
                         and not (base / 'scripts').exists())
                preserved[identifier] = bool(valid)
                assert valid, (identifier, mode, row)
                return jsonify(ok=True)
            if mode == 'submit':
                valid = row['state'] == 'restored' and (base / 'scripts/example.py').read_bytes() == b"print('ok')\n"
            elif mode == 'resolve':
                valid = row['state'] == 'failed' and row['operator_resolution'] == 'not_applied'
            else:
                entry = next(entry for key, _, entry in entries if key == identifier)
                restored = mode == 'committed'
                file = base / 'scripts' / ('replacement.py' if restored else 'original.py')
                valid = (row['state'] == ('restored' if restored else 'failed')
                         and file.read_bytes() == (b'replacement-script\n' if restored else b'original-script\n')
                         and not entry['workspace'].exists() and backup_commit.read(base, identifier) is None)
            effects[identifier] = bool(valid)
            assert valid, (identifier, mode, row)
            return jsonify(ok=True)

        @control.post('/harden')
        def harden():
            workers()
            for path in native.RESTORE_DIR.glob('*.json'):
                path.unlink()
            for path in native.PREFLIGHT_DIR.glob('*.json'):
                path.unlink()
            for name in ('_read_native_restore', '_write_native_restore', '_read_preflight_record',
                         '_create_native_restore', '_resolve_native_restore', '_recover_native_directories'):
                overrides.enter_context(patch.object(native, name, side_effect=unexpected))
            for name in ('read', 'recover', 'finish'):
                overrides.enter_context(patch.object(backup_commit, name, side_effect=unexpected))
            return jsonify(ok=True)

        @control.get('/evidence')
        def evidence():
            return jsonify(calls=calls, effects=effects, preserved=preserved, originals=len(originals),
                           original_before_commit=sorted(original_before_commit),
                           unchanged=all(path.read_bytes() == raw for path, raw in originals.items()))

        application = DispatcherMiddleware(control, {'/restore-pair': app})

        def observed(environ, start_response):
            path = environ.get('PATH_INFO', '')
            if path.startswith('/restore-pair/'):
                call = dict(method=environ['REQUEST_METHOD'], path=path[len('/restore-pair'):])
                calls.append(call)
                environ['restore_pair_call'] = call
            return application(environ, start_response)

        server = make_server('127.0.0.1', 0, observed, request_handler=QuietHandler)
        origin = 'http://127.0.0.1:' + str(server.server_port)
        print(json.dumps(dict(restore_ready=True, revision=actual, origin=origin,
                              base_url=origin + '/restore-pair', token=TOKEN)), flush=True)
        try:
            if not args.self_test:
                server.serve_forever()
            else:
                worker = threading.Thread(target=server.serve_forever, daemon=True)
                worker.start()
                import http.cookiejar
                import urllib.error
                import urllib.request
                headers = {}
                opener = urllib.request.build_opener(
                    urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))

                def send(path, data=None):
                    req = urllib.request.Request(origin + path, data=None if data is None else json.dumps(data).encode(),
                                                 headers={**headers, 'Content-Type': 'application/json'})
                    try:
                        response = opener.open(req, timeout=30)
                    except urllib.error.HTTPError as error:
                        response = error
                    with response:
                        raw = response.read()
                        return response.status, json.loads(raw) if response.headers.get_content_type() == 'application/json' else dict(error=raw.decode())

                root = '/restore-pair/api/backup/native'
                status, login = send('/restore-pair/api/auth/session', {'token': TOKEN, 'remember': False})
                assert status == 200 and login['authenticated'], login
                headers['X-CSRF-Token'] = login['csrf_token']
                assert send(root + '/restore-action-capabilities')[0] == (404 if args.legacy else 200)
                if not args.legacy:
                    headers['X-FLS-Installation'] = send('/restore-pair/api/about/native/installation')[1]['installation']['installation_id']
                identifiers = []
                modes = ([] if args.unsupported else ['submit', 'resolve', 'committed', 'rolled_back', 'prepared']
                         if args.legacy else ['submit', 'resolve', 'prepared', 'committed', 'rolled_back'])
                cases = [(mode, False) for mode in modes]
                if not args.legacy:
                    cases += [(mode, True) for mode in ['submit', 'resolve', 'prepared']]
                for index, (mode, fail) in enumerate(cases, 1):
                    target = format(index, '032x')
                    identifier = target if mode == 'submit' else format(index + 100, '032x')
                    setup = dict(mode=mode, restore_id=target, request_id=identifier, fail_result=fail)
                    status, prepared = send('/prepare', setup)
                    assert status == 200, prepared
                    body = dict(confirm=True)
                    path = root + '/restores/' + target + '/recover-directories'
                    if mode == 'submit':
                        preflight = prepared['preflight']
                        body = dict(request_id=target, preflight_id=target, archive_sha256=preflight['archive_sha256'],
                                    restore_items=['scripts'], restore_dependencies=False, confirm_data_impact=False)
                        path = root + '/restores'
                    elif mode == 'resolve':
                        body['outcome'] = 'not_applied'
                        path = root + '/restores/' + target + '/resolve'
                    if not args.legacy:
                        body.update(request_id=identifier, record_result=True)
                    status, result = send(path, body)
                    blocked = args.legacy and mode == 'prepared'
                    assert status == (503 if not args.legacy or blocked else 202 if mode == 'submit' else 200), result
                    if blocked:
                        assert result['code'] == 'panel_storage_busy', result
                    if not args.legacy:
                        identifiers.append(identifier)
                        row = send(root + '/restore-action-requests/' + identifier)[1]['receipt']
                        assert row['code'] == ('interrupted' if fail else {
                            'submit': 'restore_submitted', 'resolve': 'operator_confirmed_not_applied',
                            'prepared': 'directories_rolled_back', 'committed': 'directory_cleanup_restored',
                            'rolled_back': 'directory_cleanup_not_applied'}[mode]), row
                    assert send('/capture', setup)[0] == 200
                if not args.legacy:
                    assert send('/harden', {})[0] == 200
                    for identifier in identifiers:
                        assert send(root + '/restore-action-requests/' + identifier)[0] == 200
                if args.unsupported:
                    assert send(root + '/capabilities')[1]['restore_enabled'] is False
                proof = send('/evidence')[1]
                assert proof['unchanged'] and all(proof['effects'].values()), proof
                assert len(proof['effects']) == len(cases) - (1 if args.legacy and not args.unsupported else 0), proof
                assert len(proof['preserved']) == (1 if args.legacy and not args.unsupported else 0), proof
                assert all(proof['preserved'].values()), proof
                assert proof['originals'] == (0 if args.legacy else len(cases)), proof
                assert proof['original_before_commit'] == ([] if args.legacy else [format(1, '032x'), format(6, '032x')]), proof
                assert sum(call['method'] == 'POST' and '/restores' in call['path'] for call in proof['calls']) == len(cases), proof
                assert not any(call['method'] == 'GET' and '/restores/' in call['path'] for call in proof['calls']), proof
                print(json.dumps(dict(restore_self_test=True, legacy=args.legacy, cases=len(cases))), flush=True)
                server.shutdown()
                worker.join(5)
        finally:
            workers()
            server.server_close()


if __name__ == '__main__':
    main()
