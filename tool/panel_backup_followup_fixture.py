"""Isolated followup HTTP with supervised commands and frozen result evidence."""

import argparse
from contextlib import ExitStack
import json
import os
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
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(['git', '-C', str(backend), 'rev-parse', 'HEAD'], text=True).strip()
    if actual != args.revision:
        raise RuntimeError('Followup fixture revision mismatch')
    subprocess.run(['git', '-C', str(backend), 'diff', '--exit-code', 'HEAD', '--', 'fls_manager'], check=True)
    sys.path[:0] = [str(backend / 'tests'), str(backend)]
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app
    from tests.test_bulk_workflows import TOKEN
    from tests.test_native_backup_api import NativeBackupApiTests
    from tests.test_native_backup_restore_receipts import NativeBackupRestoreReceiptTests
    from tests.test_backup_dependency_cleanup_workers import BackupDependencyCleanupWorkerTests

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token=TOKEN) as base, ExitStack() as overrides:
        app = load_app()
        from fls_manager import backup_actions, scheduler
        from fls_manager.routes.backup import native_api as api
        calls, cases, snapshots, processes, reloads = [], {}, {}, [], []
        active = {}
        peer = overrides.enter_context(ExitStack())
        archive = NativeBackupApiTests()
        seed = NativeBackupRestoreReceiptTests()
        real_process = api.DependencyProcess
        real_write = backup_actions._write
        real_reload = scheduler.reload_scheduler

        def unexpected(*values, **options):
            raise AssertionError('Fixture attempted external network or notification')

        for target in ('requests.sessions.Session.request', 'fls_manager.notify.send_one',
                       'fls_manager.task_runner.run_task_now'):
            overrides.enter_context(patch(target, side_effect=unexpected))

        def join_workers():
            for worker in threading.enumerate():
                if worker.name.startswith(('backup-preflight-', 'backup-native-restore-deps-')):
                    worker.join(15)
                    if worker.is_alive():
                        raise AssertionError('Followup worker did not release its lease')

        def supervised(command, **options):
            if active.get('mode') != 'install_dependencies':
                raise AssertionError('Unexpected dependency process')
            process = real_process([sys.executable, '-c',
                "import sys;print('fixture supervised output',flush=True);sys.exit(" + str(active['exit_code']) + ')'], **options)
            processes.append((active['request_id'], process))
            return process

        def reload_scheduler():
            reloads.append(active['request_id'])
            return real_reload()

        def write_result(row, key):
            if row['request_id'] == active.get('request_id') and active.get('fail_result') and row['state'] == 'finished':
                raise OSError('Fixture original publication failed after effect')
            return real_write(row, key)

        overrides.enter_context(patch.object(api, 'DependencyProcess', side_effect=supervised))
        overrides.enter_context(patch.object(scheduler, 'reload_scheduler', side_effect=reload_scheduler))
        if not args.legacy:
            overrides.enter_context(patch.object(backup_actions, '_write', side_effect=write_result))

        @app.after_request
        def lose_response(response):
            if '/followup-action-requests/' in request.path and response.status_code == 200:
                row = response.get_json()['receipt']
                path = base / '.backup_action_requests' / (row['request_id'] + '.json')
                snapshots.setdefault(path, path.read_bytes())
            if (not args.legacy and request.method == 'POST' and '/restores/' in request.path
                    and 200 <= response.status_code < 300):
                response = jsonify(ok=False, msg='fixture followup response lost')
                response.status_code = 503
            return response

        control = Flask('followup-evidence')

        @control.post('/prepare')
        def prepare():
            peer.close()
            join_workers()
            if active.get('corrupted_path') is not None:
                assert active['corrupted_path'].read_bytes() == b'corrupt-current-restore'
                active['corrupted_path'].unlink()
            if active.get('mode') == 'install_dependencies' or active.get('peer_cleanup'):
                api._preflight_record_path(active['request_id']).unlink()
                api._preflight_archive_path(active['request_id']).unlink(missing_ok=True)
            active.clear()
            active.update(request.get_json())
            identifier = active['restore_id']
            for key in ('restore_id', 'request_id', 'operation_id'):
                if not backup_actions.valid_id(active[key]):
                    raise AssertionError('Invalid fixture ID')
            seed.request_id, seed.preflight_id = identifier, active['request_id']
            values = dict(state='restored', restore_items=['data'], scheduler_state='pending')
            if active['mode'] == 'install_dependencies' or active.get('peer_cleanup'):
                response = archive.submit_preflight(app.test_client(), seed.preflight_id)
                assert response.status_code == 200, response.get_json()
                join_workers()
                preflight = response.get_json()['preflight']
                values.update(archive_sha256=preflight['archive_sha256'],
                    archive_size_bytes=preflight['archive_size_bytes'],
                    restore_dependencies=True, dependency_state='pending')
            elif active['mode'] == 'cleanup_dependencies':
                api._ensure_private_directory(api.PREFLIGHT_WORK_DIR)
                workspace = api.PREFLIGHT_WORK_DIR / ('deps-' + identifier[:8] + '-fixture')
                workspace.mkdir()
                (workspace / 'private-output').write_bytes(b'fixture')
                active['workspace'] = workspace
                values.update(restore_dependencies=True, dependency_state='unknown',
                    dependency_operation_id=active['operation_id'], dependency_cleanup_pending=True,
                    dependency_workspace=api._dependency_workspace_identity(workspace))
            seed.seed(api, **values)
            if active.get('peer_cleanup'):
                helper = BackupDependencyCleanupWorkerTests()
                helper.request_id, helper.operation_id = identifier, active['operation_id']
                (base / 'pause-cleanup').touch()
                peer.enter_context(patch.dict(os.environ, PYTHONPATH=str(backend)))
                peer.enter_context(helper.owner(base))
                active['peer_helper'] = helper
            return jsonify(ok=True)

        @control.post('/capture')
        def capture():
            if active.get('peer_cleanup'):
                intent = api._dependency_cleanup_intent_path(active['restore_id'])
                before = intent.read_bytes()
                target = json.loads(before)
                assert target['request_id'] == active['restore_id'], target
                assert target['operation_id'] == active['operation_id'], target
                assert (base / 'pause-cleanup').exists()
                (base / 'pause-cleanup').unlink()
                active['peer_helper'].wait_cleaned(app.test_client(),
                    '/api/backup/native/restores/' + active['restore_id'], {'X-Token': TOKEN})
                active['peer_helper'].assert_available(api)
                peer.close()
            join_workers()
            identifier = active['request_id']
            row = api._read_native_restore(active['restore_id'])
            mode = active['mode']
            proof = dict(mode=mode, request_id=identifier)
            if mode == 'reload_scheduler':
                proof.update(calls=reloads.count(identifier), state=row['scheduler_state'])
                assert proof['calls'] == 1 and proof['state'] == 'succeeded', proof
            elif mode == 'install_dependencies':
                found = [process for request_id, process in processes if request_id == identifier]
                proof.update(processes=len(found), state=row['dependency_state'],
                    readers_closed=all(process.stdout.closed for process in found),
                    workspace_removed=not any(api.PREFLIGHT_WORK_DIR.glob('deps-*')),
                    cleanup_pending=row['dependency_cleanup_pending'])
                assert proof['processes'] == 1 and proof['readers_closed'] and proof['workspace_removed'], proof
                assert proof['state'] == ('failed' if active['exit_code'] else 'succeeded'), proof
                assert not proof['cleanup_pending'], proof
            else:
                proof.update(state=row['dependency_state'], workspace_removed=not any(api.PREFLIGHT_WORK_DIR.glob('deps-*')),
                    cleanup_pending=row['dependency_cleanup_pending'])
                assert proof['state'] == ('succeeded' if active.get('peer_cleanup') else 'unknown'), proof
                assert proof['workspace_removed'] and not proof['cleanup_pending'], proof
                if active.get('peer_cleanup'):
                    assert (base / 'install-count').read_bytes() == b'installation\n'
                    proof.update(processes=1, peer_cleanup=True, intent_target=target['operation_id'])
            fd = api._try_process_lease(api.RESTORE_PROCESS_LOCK_PATH)
            assert fd is not None, 'Followup lease is still held'
            api._release_process_lease(fd)
            proof['lease_released'] = True
            cases[identifier] = proof
            # The original query must continue to work independently of this file.
            active['corrupted_path'] = api._native_restore_path(active['restore_id'])
            active['corrupted_path'].write_bytes(b'corrupt-current-restore')
            return jsonify(ok=True, proof=proof)

        @control.get('/evidence')
        def evidence():
            return jsonify(calls=calls, cases=cases, originals=len(snapshots),
                unchanged=all(path.read_bytes() == raw for path, raw in snapshots.items()))

        application = DispatcherMiddleware(control, {'/followup-pair': app})

        def observed(environ, start_response):
            path = environ.get('PATH_INFO', '')
            if path.startswith('/followup-pair/'):
                calls.append(dict(method=environ['REQUEST_METHOD'], path=path[len('/followup-pair'):]))
            return application(environ, start_response)

        server = make_server('127.0.0.1', 0, observed, request_handler=QuietHandler)
        origin = 'http://127.0.0.1:' + str(server.server_port)
        def terminate(signum, frame):
            raise SystemExit(0)

        signal.signal(signal.SIGTERM, terminate)
        print(json.dumps(dict(followup_ready=True, revision=actual, origin=origin,
            base_url=origin + '/followup-pair', token=TOKEN)), flush=True)
        try:
            if not args.self_test:
                server.serve_forever()
            else:
                import http.cookiejar
                import urllib.error
                import urllib.request
                worker = threading.Thread(target=server.serve_forever, daemon=True)
                worker.start()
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

                status, login = send('/followup-pair/api/auth/session', dict(token=TOKEN, remember=False))
                assert status == 200 and login['authenticated'], login
                headers['X-CSRF-Token'] = login['csrf_token']
                headers['X-FLS-Installation'] = send('/followup-pair/api/about/native/installation')[1]['installation']['installation_id']
                prefix = '/followup-pair/api/backup/native'
                assert send(prefix + '/followup-action-capabilities')[0] == (404 if args.legacy else 200)
                modes = ['reload_scheduler', 'install_dependencies', 'install_dependencies', 'cleanup_dependencies']
                scenarios = [(mode, index == 2, False, False) for index, mode in enumerate(modes)]
                if not args.legacy:
                    scenarios += [(mode, False, True, False) for mode in ('reload_scheduler', 'install_dependencies', 'cleanup_dependencies')]
                    scenarios.append(('cleanup_dependencies', False, False, True))
                for index, (mode, failed_command, fail_result, peer_cleanup) in enumerate(scenarios, 1):
                    identifier, restore_id, operation_id = (format(index + offset, '032x') for offset in (100, 200, 300))
                    if mode != 'cleanup_dependencies':
                        operation_id = identifier
                    setup = dict(mode=mode, request_id=identifier, restore_id=restore_id,
                        operation_id=operation_id, exit_code=7 if failed_command else 0,
                        fail_result=fail_result, peer_cleanup=peer_cleanup)
                    assert send('/prepare', setup)[0] == 200
                    body = dict(operation_id=operation_id)
                    if mode != 'cleanup_dependencies':
                        body['confirm_retry'] = False
                    if not args.legacy:
                        body.update(request_id=identifier, record_result=True)
                    endpoint = {'reload_scheduler': 'scheduler-reload', 'install_dependencies': 'dependencies',
                        'cleanup_dependencies': 'dependencies/cleanup'}[mode]
                    status, result = send(prefix + '/restores/' + restore_id + '/' + endpoint, body)
                    assert status in ((200, 202) if args.legacy and mode == 'install_dependencies'
                        else (200,) if args.legacy else (503,)), result
                    if peer_cleanup:
                        status, accepted = send(prefix + '/followup-action-requests/' + identifier)
                        assert status == 200 and accepted['receipt']['status'] == 'accepted', accepted
                        assert accepted['receipt']['code'] == 'dependency_cleanup_requested', accepted
                    assert send('/capture', {})[0] == 200
                    if not args.legacy:
                        status, original = send(prefix + '/followup-action-requests/' + identifier)
                        assert status == 200, original
                        code = {'reload_scheduler': 'scheduler_reloaded', 'install_dependencies': 'dependency_submitted',
                            'cleanup_dependencies': 'dependency_resources_cleaned'}[mode]
                        assert original['receipt']['code'] == ('dependency_cleanup_requested' if peer_cleanup
                            else 'interrupted' if fail_result else code), original
                        if peer_cleanup:
                            assert original == accepted
                        assert send(prefix + '/followup-action-requests/' + identifier)[1] == original
                status, proof = send('/evidence')
                assert status == 200 and proof['unchanged'], proof
                print(json.dumps(dict(self_test_passed=True, cases=len(proof['cases']), originals=proof['originals'])), flush=True)
        finally:
            server.server_close()
            peer.close()
            join_workers()


if __name__ == '__main__':
    main()
