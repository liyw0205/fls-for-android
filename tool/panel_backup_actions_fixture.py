"""Disposable backup originals over real native session/CSRF HTTP routes."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import threading
from unittest.mock import patch


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--backend', required=True, type=Path)
    parser.add_argument('--revision', required=True)
    parser.add_argument('--legacy', action='store_true')
    parser.add_argument('--self-test', action='store_true')
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    actual = subprocess.check_output(['git', '-C', str(backend), 'rev-parse', 'HEAD'], text=True).strip()
    if actual != args.revision:
        raise RuntimeError('Backup action fixture revision mismatch')
    subprocess.run(['git', '-C', str(backend), 'diff', '--exit-code', 'HEAD', '--', 'fls_manager'], check=True)
    sys.path[:0] = [str(backend / 'tests'), str(backend)]
    sys.dont_write_bytecode = True
    from flask import Flask, jsonify, request
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from werkzeug.serving import WSGIRequestHandler, make_server
    from test_auth_backup import isolated_fls_env, load_app

    class QuietHandler(WSGIRequestHandler):
        def log(self, kind, message, *values):
            pass

    with isolated_fls_env(token=None) as base, ExitStack() as overrides:
        app = load_app()
        from fls_manager.config import save_config
        save_config({'admin_token': 'backup-action-fixture-token'})
        from fls_manager.routes.backup import _common as backup, native_api as native

        calls, originals, created, deleted = [], {}, [], []
        event = threading.Event()
        archive_verified = False
        selections = []

        def unexpected(*values, **kwargs):
            raise AssertionError('Backup fixture touched commands, network or hardened current state')

        for target in ('requests.sessions.Session.request', 'subprocess.Popen',
                       'fls_manager.notify.send_one', 'fls_manager.task_runner.run_task_now'):
            overrides.enter_context(patch(target, side_effect=unexpected))

        if not args.legacy:
            from fls_manager import backup_actions
            (base / 'scripts' / 'example.py').write_bytes(b"print('fixture only')\n")
            (base / 'data' / 'native-sync.txt').write_bytes(b'native sync marker')
            for name in ('fixture.tar.gz', 'unknown.tar.gz'):
                path = backup.backup_dir() / name
                path.write_bytes(b'fixture deletion target')
                selections.append(dict(name=name, version=backup.backup_file_version(path.stat()),
                                       size_bytes=path.stat().st_size, modified_at='fixture'))
            info = dict(id='legacy-job_1', items=['scripts'], type_text='fixture', running=True,
                        status='正在压缩', filename='', size=0, size_text='-', error='',
                        created_at='2026-12-01 10:00:00', updated_at='2026-12-01 10:00:00')
            backup.BACKUP_JOBS[info['id']] = info
            backup.BACKUP_CANCEL_EVENTS[info['id']] = event
            backup.persist_backup_job(info)
            real_start, real_unlink, real_finish = backup.start_backup_job, backup.backup_entry_unlink, backup_actions.finish

            def start(items, *, job_id=None):
                nonlocal archive_verified
                created.append(job_id)
                with patch.object(backup, 'write_dependencies_file'), patch.object(
                        threading.Thread, 'start', autospec=True, side_effect=lambda worker: worker.run()):
                    result = real_start(items, job_id=job_id)
                current = backup.get_backup_job(job_id)
                if current['status'] != '已完成':
                    print('Real disposable archive failed: ' + str(current.get('error')), file=sys.stderr, flush=True)
                    raise AssertionError('Real disposable archive failed: ' + str(current.get('error')))
                with tarfile.open(backup.BACKUP_DIR / current['filename']) as archive:
                    if items == ['data']:
                        assert archive.extractfile('data/native-sync.txt').read() == b'native sync marker'
                        assert not any(name.startswith('scripts/') for name in archive.getnames())
                    else:
                        assert archive.extractfile('scripts/example.py').read() == b"print('fixture only')\n"
                archive_verified = True
                return result

            def unlink(*values, **kwargs):
                deleted.append(str(values[1]))
                return real_unlink(*values, **kwargs)

            def finish(context, status, code):
                if context.row['request_id'] == '4' * 32:
                    raise backup_actions.BackupActionError()
                return real_finish(context, status, code)

            overrides.enter_context(patch.object(backup, 'start_backup_job', side_effect=start))
            overrides.enter_context(patch.object(backup, 'backup_entry_unlink', side_effect=unlink))
            overrides.enter_context(patch.object(backup_actions, 'finish', side_effect=finish))

        @app.before_request
        def record():
            calls.append(dict(method=request.method, path=request.path,
                              version=request.args.get('version'), installation=request.headers.get('X-FLS-Installation')))

        @app.after_request
        def lose_response(response):
            if request.method == 'POST' and request.path.startswith('/api/backup/native/'):
                response = jsonify(ok=False, msg='fixture backup response lost')
                response.status_code = 503
            if not args.legacy and '/action-requests/' in request.path and response.status_code == 200:
                row = response.get_json()['receipt']
                path = base / '.backup_action_requests' / (row['request_id'] + '.json')
                originals.setdefault(path, path.read_bytes())
            return response

        control = Flask('backup-action-evidence')

        @control.post('/mutate')
        def mutate():
            for name in ('fixture.tar.gz', 'unknown.tar.gz'):
                (backup.backup_dir() / name).write_bytes(b'replacement must survive')
            backup.BACKUP_JOBS.clear()
            backup.BACKUP_CANCEL_EVENTS.clear()
            backup.BACKUP_JOBS_FILE.write_text('{}', encoding='ascii')
            return jsonify(ok=True)

        @control.post('/harden')
        def harden():
            for name in ('_read_jobs', '_read_create_receipt', '_read_delete_receipt',
                         'submit_backup_creation', 'submit_backup_cancellation', '_delete_backup_file'):
                overrides.enter_context(patch.object(native, name, side_effect=unexpected))
            return jsonify(ok=True)

        @control.get('/evidence')
        def evidence():
            return jsonify(calls=calls, creations=len(created), deletions=len(deleted),
                           cancellation_signalled=event.is_set(), archive_verified=archive_verified,
                           originals=len(originals), unchanged=all(path.read_bytes() == raw for path, raw in originals.items()),
                           replacements=all((backup.backup_dir() / name).read_bytes() == b'replacement must survive'
                                            for name in ('fixture.tar.gz', 'unknown.tar.gz')) if not args.legacy else True)

        server = make_server('127.0.0.1', 0, DispatcherMiddleware(control, {'/backup-pair': app}), request_handler=QuietHandler)
        origin = 'http://127.0.0.1:' + str(server.server_port)
        print(json.dumps(dict(backup_actions_ready=True, revision=actual, base_url=origin + '/backup-pair',
                              origin=origin, selection=selections)), flush=True)
        try:
            if not args.self_test:
                server.serve_forever()
            else:
                worker = threading.Thread(target=server.serve_forever, daemon=True)
                worker.start()
                import urllib.error
                import urllib.request
                headers = {'X-Token': 'backup-action-fixture-token', 'Content-Type': 'application/json'}

                def send(path, body=None):
                    req = urllib.request.Request(origin + path, headers=headers,
                        data=None if body is None else json.dumps(body).encode())
                    try:
                        response = urllib.request.urlopen(req, timeout=20)
                    except urllib.error.HTTPError as error:
                        response = error
                    with response:
                        return response.status, json.loads(response.read())

                root = '/backup-pair/api/backup/native'
                assert send(root + '/action-capabilities')[0] == (404 if args.legacy else 200)
                if not args.legacy:
                    headers['X-FLS-Installation'] = send('/backup-pair/api/about/native/installation')[1]['installation']['installation_id']
                    operations = [('/jobs', dict(items=['scripts'])),
                                  ('/files/delete', dict(filename=selections[0]['name'], version=selections[0]['version'])),
                                  ('/jobs/legacy-job_1/cancel', {}),
                                  ('/files/delete', dict(filename=selections[1]['name'], version=selections[1]['version']))]
                    for index, (endpoint, fields) in enumerate(operations, 1):
                        identifier = str(index) * 32
                        assert send(root + endpoint, dict(request_id=identifier, record_result=True, **fields))[0] == 503
                        status, original = send(root + '/action-requests/' + identifier)
                        assert status == 200, original
                        assert original['receipt']['status'] == ('unknown' if index == 4 else 'completed' if index == 2 else 'accepted'), original
                    assert send('/mutate', {})[0] == 200
                    assert send('/harden', {})[0] == 200
                    for index in range(1, 5):
                        assert send(root + '/action-requests/' + str(index) * 32)[0] == 200
                proof = send('/evidence')[1]
                assert proof['unchanged'] and proof['replacements'], proof
                if not args.legacy:
                    assert proof['archive_verified'] and proof['cancellation_signalled'], proof
                    assert (proof['creations'], proof['deletions'], proof['originals']) == (1, 2, 4), proof
                print(json.dumps(dict(backup_actions_self_test=True, legacy=args.legacy, evidence=proof)), flush=True)
                server.shutdown()
                worker.join(5)
        finally:
            server.server_close()


if __name__ == '__main__':
    main()
