"""Cookie-authenticated maintenance on isolated script transactions and resources."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import signal
import subprocess
import sys
import threading
from unittest.mock import patch


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--backend', type=Path, required=True)
    parser.add_argument('--revision', required=True)
    parser.add_argument('--legacy', action='store_true')
    parser.add_argument('--self-test', action='store_true')
    parser.add_argument('--fail-result', action='store_true')
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    revision = subprocess.check_output(['git', '-C', str(backend), 'rev-parse', 'HEAD'], text=True).strip()
    if revision != args.revision:
        raise RuntimeError('Maintenance fixture revision mismatch')
    subprocess.run(['git', '-C', str(backend), 'diff', '--exit-code', 'HEAD', '--', 'fls_manager'], check=True)
    sys.path[:0] = [str(backend / 'tests'), str(backend)]
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app
    from tests.test_bulk_workflows import TOKEN
    from tests.test_native_backup_restore_receipts import NativeBackupRestoreReceiptTests
    from tests.test_native_dependency_maintenance import DependencyMaintenanceTests

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token=TOKEN) as root, ExitStack() as overrides:
        app = load_app()
        from fls_manager import backup_actions, backup_commit
        from fls_manager.routes.backup import native_api as api, restore, directory_evidence
        calls, cases, snapshots, active = [], {}, {}, {}
        helper = NativeBackupRestoreReceiptTests()
        dependency = DependencyMaintenanceTests()
        directory_target, event_id = '9' * 32, 'd' * 32
        helper.request_id = directory_target
        cleanup_calls = []
        real_cleanup = api._cleanup_dependency_resources
        real_write = getattr(backup_actions, '_write', None)

        def unexpected(*values, **options):
            raise AssertionError('Fixture attempted external network or execution')

        for target in ('requests.sessions.Session.request', 'fls_manager.notify.send_one',
                       'fls_manager.task_runner.run_task_now',
                       'fls_manager.routes.backup.native_api.DependencyProcess'):
            overrides.enter_context(patch(target, side_effect=unexpected))

        def cleanup(*values, **options):
            cleanup_calls.append(active['request_id'])
            return real_cleanup(*values, **options)

        def write(row, key):
            if active.get('fail_result') and row['request_id'] == active.get('request_id') and row['state'] == 'finished':
                raise OSError('Fixture maintenance result publication failed after effect')
            return real_write(row, key)

        overrides.enter_context(patch.object(api, '_cleanup_dependency_resources', side_effect=cleanup))
        if not args.legacy:
            overrides.enter_context(patch.object(backup_actions, '_write', side_effect=write))

        def join_workers():
            for worker in threading.enumerate():
                if worker.name.startswith(('backup-native-orphan-deps-', 'backup-preflight-')):
                    worker.join(15)
                    if worker.is_alive():
                        raise AssertionError('Maintenance worker retained its lease')

        @app.after_request
        def lose_response(response):
            if '/maintenance-action-requests/' in request.path and response.status_code == 200:
                identifier = response.get_json()['receipt']['request_id']
                path = root / '.backup_action_requests' / (identifier + '.json')
                snapshots.setdefault(path, path.read_bytes())
            if (not args.legacy and request.method == 'POST'
                    and request.path.endswith(('/recover', '/finalize', '/cleanup', '/ack'))
                    and '/api/backup/native/' in request.path and 200 <= response.status_code < 300):
                response = jsonify(ok=False, msg='fixture maintenance response lost')
                response.status_code = 503
            return response

        control = Flask('maintenance-evidence')

        @control.post('/prepare')
        def prepare():
            join_workers()
            active.clear()
            active.update(request.get_json())
            identifier, mode = active['request_id'], active['mode']
            assert len(identifier) == 32 and all(c in '0123456789abcdef' for c in identifier)
            if mode == 'recover_directories':
                entry = helper.prepare_script_transaction(root)
                active['workspace'] = entry['workspace']
                api._native_restore_path(directory_target).write_bytes(b'{damaged-original')
            if mode in ('recover_directories', 'finalize_directories'):
                endpoint = '/directory-maintenance/' + directory_target
                row = api._directory_maintenance_payload(directory_target)
                assert row['restore_items'] == ['scripts'], row
                version = row['version']
                operation_id, target = None, directory_target
                endpoint += '/recover' if mode == 'recover_directories' else '/finalize'
            elif mode == 'cleanup_dependencies':
                peer, client, headers, _, workspace, _ = dependency.idle_orphan(app, root)
                join_workers()
                active.update(workspace=workspace, peer=peer)
                endpoint = dependency.item(peer).removeprefix('/api/backup/native')
                row = api._dependency_maintenance_payload(peer.request_id, peer.operation_id)
                version, target, operation_id = row['version'], peer.request_id, peer.operation_id
                endpoint += '/cleanup'
            else:
                restore.BACKUP_RESTORE_REQUESTS_DIR.mkdir(exist_ok=True)
                restore._write_restore_archive_maintenance_state(dict(version=1, event_id=event_id,
                    required=False, fingerprint='e' * 64, target_digest='f' * 64,
                    kind='repair', acknowledged=False))
                endpoint = '/restore-maintenance/' + event_id + '/ack'
                version, target, operation_id = None, None, None
                row = None
            active.update(target=target, operation_id=operation_id)
            return jsonify(ok=True, endpoint='/api/backup/native' + endpoint, version=version,
                restore_id=target, operation_id=operation_id,
                event_id=event_id if mode == 'acknowledge_archive' else None, current=row)

        @control.post('/capture')
        def capture():
            join_workers()
            mode, identifier = active['mode'], active['request_id']
            proof = dict(mode=mode, request_id=identifier)
            if mode in ('recover_directories', 'finalize_directories'):
                assert (root / 'scripts/original.py').read_bytes() == b'original\n'
                assert not (root / 'scripts/replacement.py').exists()
                if mode == 'recover_directories':
                    assert backup_commit.read(root, directory_target)['state'] == 'rolled_back'
                    assert api._native_restore_path(directory_target).read_bytes() == b'{damaged-original'
                    assert active['workspace'].exists()
                    assert backup_commit.recovery_required(root, directory_target)
                    proof.update(state='rolled_back', evidence_retained=True, write_gate=True)
                else:
                    archive = directory_evidence._paths(root, directory_target)
                    assert (archive / 'restore.json').read_bytes() == b'{damaged-original'
                    assert not api._native_restore_path(directory_target).exists()
                    assert not backup_commit.recovery_required(root, directory_target)
                    proof.update(state='finalized', evidence_retained=True, write_gate=False)
            elif mode == 'cleanup_dependencies':
                peer = active['peer']
                row = dependency.wait_finalized(peer, app.test_client(), dependency.item(peer), {'X-Token': TOKEN})
                assert not active['workspace'].exists()
                assert cleanup_calls.count(identifier) == 1
                peer.assert_available(api)
                proof.update(state=row['state'], workspace_removed=True, cleanup_calls=1)
            else:
                assert restore._read_restore_archive_maintenance_state()['acknowledged']
                proof.update(acknowledged=True)
            fd = api._try_process_lease(api.RESTORE_PROCESS_LOCK_PATH)
            assert fd is not None, 'Maintenance lease is still held'
            api._release_process_lease(fd)
            proof['lease_released'] = True
            cases[identifier] = proof
            return jsonify(ok=True, proof=proof)

        @control.post('/hide-current')
        def hide_current():
            # Independent originals must remain readable even if all current DTOs fail.
            for name in ('_directory_maintenance_payload', '_dependency_maintenance_payload'):
                overrides.enter_context(patch.object(api, name, side_effect=AssertionError('Original queried current evidence')))
            restore._restore_archive_maintenance_path().unlink(missing_ok=True)
            return jsonify(ok=True)

        @control.get('/evidence')
        def evidence():
            return jsonify(calls=calls, cases=cases, originals=len(snapshots),
                unchanged=all(path.read_bytes() == value for path, value in snapshots.items()))

        application = DispatcherMiddleware(control, {'/maintenance-pair': app})

        def observed(environ, start_response):
            path = environ.get('PATH_INFO', '')
            if path.startswith('/maintenance-pair/'):
                calls.append(dict(method=environ['REQUEST_METHOD'], path=path[len('/maintenance-pair'):],
                    cookie=bool(environ.get('HTTP_COOKIE')), token=bool(environ.get('HTTP_X_TOKEN'))))
            return application(environ, start_response)

        server = make_server('127.0.0.1', 0, observed, request_handler=QuietHandler)
        origin = 'http://127.0.0.1:' + str(server.server_port)

        def terminate(signum, frame):
            raise SystemExit(0)

        signal.signal(signal.SIGTERM, terminate)
        print(json.dumps(dict(maintenance_ready=True, revision=revision, origin=origin,
            base_url=origin + '/maintenance-pair', token=TOKEN)), flush=True)
        try:
            if not args.self_test:
                server.serve_forever()
            else:
                import http.cookiejar
                import urllib.error
                import urllib.request
                threading.Thread(target=server.serve_forever, daemon=True).start()
                opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
                headers = {'Content-Type': 'application/json'}

                def send(path, body=None):
                    req = urllib.request.Request(origin + path, headers=headers,
                        data=None if body is None else json.dumps(body).encode())
                    try:
                        response = opener.open(req, timeout=30)
                    except urllib.error.HTTPError as error:
                        response = error
                    with response:
                        raw = response.read()
                        return response.status, (json.loads(raw) if response.headers.get_content_type() == 'application/json'
                            else dict(error=raw.decode()))

                prefix = '/maintenance-pair'
                status, login = send(prefix + '/api/auth/session', dict(token=TOKEN))
                assert status == 200 and login['authenticated'], login
                headers['X-CSRF-Token'] = login['csrf_token']
                headers['X-FLS-Installation'] = send(prefix + '/api/about/native/installation')[1]['installation']['installation_id']
                assert send(prefix + '/api/backup/native/maintenance-action-capabilities')[0] == (404 if args.legacy else 200)
                modes = ['recover_directories', 'finalize_directories', 'cleanup_dependencies', 'acknowledge_archive']
                expected = {}
                for index, mode in enumerate(modes):
                    identifier = format(index + 101, '032x')
                    status, setup = send('/prepare', dict(mode=mode, request_id=identifier, fail_result=args.fail_result))
                    assert status == 200, setup
                    body = {} if mode == 'acknowledge_archive' else dict(confirm=True, version=setup['version'])
                    if not args.legacy:
                        body.update(request_id=identifier, record_result=True)
                    status, result = send(prefix + setup['endpoint'], body)
                    assert status in ((200, 202) if args.legacy else (503,)), (mode, setup['endpoint'], result)
                    status, proof = send('/capture', {})
                    assert status == 200 and proof['proof']['lease_released'], proof
                    if not args.legacy:
                        path = prefix + '/api/backup/native/maintenance-action-requests/' + identifier
                        status, original = send(path)
                        assert status == 200, original
                        expected_code = 'interrupted' if args.fail_result else {
                            'recover_directories': 'directories_rolled_back',
                            'finalize_directories': 'directory_evidence_finalized',
                            'cleanup_dependencies': 'dependency_maintenance_requested',
                            'acknowledge_archive': 'archive_maintenance_acknowledged',
                        }[mode]
                        assert original['receipt']['code'] == expected_code, original
                        expected[path] = original
                if not args.legacy:
                    assert send('/hide-current', {})[0] == 200
                    for path, original in expected.items():
                        assert send(path) == (200, original)
                status, proof = send('/evidence')
                assert status == 200 and proof['unchanged'], proof
                print(json.dumps(dict(self_test_passed=True, cases=len(proof['cases']), originals=proof['originals'])), flush=True)
        finally:
            server.server_close()
            join_workers()


if __name__ == '__main__':
    main()
