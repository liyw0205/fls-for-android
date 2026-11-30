"""Disposable real archive checking and original results over authenticated HTTP."""

import argparse
from contextlib import ExitStack
import io
import json
from pathlib import Path
import subprocess
import sys
import threading
import zipfile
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
        raise RuntimeError('Preflight fixture revision mismatch')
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
        save_config({'admin_token': 'preflight-fixture-token'})
        from fls_manager.routes.backup import native_api as native

        archive = io.BytesIO()
        with zipfile.ZipFile(archive, 'w') as bundle:
            bundle.writestr('fls/data/config.json', b'{"fixture":true}')
            bundle.writestr('fls/scripts/fixture.py', b'raise AssertionError("never execute")\n')
        archive_bytes = archive.getvalue()
        calls, originals, inspections = [], {}, []
        release = threading.Event()
        entered = threading.Event()
        cancellation = []
        signals = []

        def unexpected(*values, **kwargs):
            raise AssertionError('Preflight fixture touched commands, network or hardened current state')

        for target in ('requests.sessions.Session.request', 'subprocess.Popen',
                       'fls_manager.notify.send_one', 'fls_manager.task_runner.run_task_now'):
            overrides.enter_context(patch(target, side_effect=unexpected))

        real_inspect = native._inspect_preflight_archive

        def inspect(path, suffix, work_dir, event):
            inspections.append(path.read_bytes() == archive_bytes)
            if path.stem == '2' * 32:
                signal = overrides.enter_context(patch.object(event, 'set', wraps=event.set))
                signals.append(signal)
                cancellation.append(event)
                entered.set()
                if not release.wait(30):
                    raise AssertionError('Preflight fixture cancellation was never released')
            return real_inspect(path, suffix, work_dir, event)

        overrides.enter_context(patch.object(native, '_inspect_preflight_archive', side_effect=inspect))
        if not args.legacy:
            from fls_manager import backup_actions
            real_finish = backup_actions.finish

            def finish(context, status, code):
                if context.row['request_id'] == '4' * 32:
                    raise backup_actions.BackupActionError()
                return real_finish(context, status, code)

            overrides.enter_context(patch.object(backup_actions, 'finish', side_effect=finish))

        @app.before_request
        def record():
            calls.append(dict(method=request.method, path=request.path))

        @app.after_request
        def lose_response(response):
            if '/preflight-action-requests/' in request.path and response.status_code == 200:
                row = response.get_json()['receipt']
                path = base / '.backup_action_requests' / (row['request_id'] + '.json')
                originals.setdefault(path, path.read_bytes())
            if not args.legacy and request.method == 'POST' and '/preflights' in request.path:
                response = jsonify(ok=False, msg='fixture preflight response lost')
                response.status_code = 503
            return response

        control = Flask('preflight-evidence')

        def finish_workers():
            release.set()
            for worker in threading.enumerate():
                if worker.name.startswith('backup-preflight-'):
                    worker.join(10)
                    if worker.is_alive():
                        raise AssertionError('Preflight worker did not exit')

        @control.post('/release')
        def release_workers():
            finish_workers()
            if (request.get_json(silent=True) or {}).get('reset') is True:
                release.clear()
            return jsonify(ok=True)

        @control.get('/checking')
        def checking():
            if not entered.wait(5):
                raise AssertionError('Cancellation checker did not enter')
            return jsonify(ok=True)

        @control.post('/harden')
        def harden():
            finish_workers()
            for path in native.PREFLIGHT_DIR.glob('*.json'):
                path.unlink()
            for path in native.PREFLIGHT_ARCHIVE_DIR.glob('*'):
                if path.is_file():
                    path.unlink()
            for name in ('_read_preflight_record', '_expire_preflight_records', '_inspect_preflight_archive'):
                overrides.enter_context(patch.object(native, name, side_effect=unexpected))
            return jsonify(ok=True)

        @control.get('/evidence')
        def evidence():
            return jsonify(calls=calls, inspections=len(inspections), archives_verified=all(inspections),
                           cancel_signalled=bool(cancellation) and cancellation[0].is_set(),
                           signals=sum(signal.call_count for signal in signals), originals=len(originals),
                           unchanged=all(path.read_bytes() == raw for path, raw in originals.items()))

        server = make_server('127.0.0.1', 0, DispatcherMiddleware(control, {'/preflight-pair': app}), request_handler=QuietHandler)
        origin = 'http://127.0.0.1:' + str(server.server_port)
        print(json.dumps(dict(preflight_ready=True, revision=actual, origin=origin,
                              base_url=origin + '/preflight-pair', archive=list(archive_bytes))), flush=True)
        try:
            if not args.self_test:
                server.serve_forever()
            else:
                worker = threading.Thread(target=server.serve_forever, daemon=True)
                worker.start()
                import urllib.error
                import urllib.request
                headers = {'X-Token': 'preflight-fixture-token'}

                def send(path, data=None, content_type='application/json'):
                    req = urllib.request.Request(origin + path, data=data, headers={**headers, 'Content-Type': content_type})
                    try:
                        response = urllib.request.urlopen(req, timeout=20)
                    except urllib.error.HTTPError as error:
                        response = error
                    with response:
                        return response.status, json.loads(response.read())

                root = '/preflight-pair/api/backup/native'
                assert send(root + '/preflight-action-capabilities')[0] == (404 if args.legacy else 200)
                if not args.legacy:
                    headers['X-FLS-Installation'] = send('/preflight-pair/api/about/native/installation')[1]['installation']['installation_id']
                    for digit in ('1', '2', '4'):
                        identifier = digit * 32
                        boundary = 'fls-fixture-boundary'
                        body = (f'--{boundary}\r\nContent-Disposition: form-data; name="preflight_id"\r\n\r\n{identifier}\r\n'
                                f'--{boundary}\r\nContent-Disposition: form-data; name="record_result"\r\n\r\ntrue\r\n'
                                f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="fixture.zip"\r\n'
                                'Content-Type: application/zip\r\n\r\n').encode() + archive_bytes + f'\r\n--{boundary}--\r\n'.encode()
                        assert send(root + '/preflights', body, 'multipart/form-data; boundary=' + boundary)[0] == 503
                        result = send(root + '/preflight-action-requests/' + identifier)[1]['receipt']
                        assert result['status'] == ('unknown' if digit == '4' else 'accepted'), result
                        if digit == '1':
                            finish_workers()
                            release.clear()
                        if digit == '2':
                            assert entered.wait(5)
                            assert send(root + '/preflights/' + identifier + '/cancel', json.dumps(dict(request_id='3'*32, record_result=True)).encode())[0] == 503
                            assert send(root + '/preflight-action-requests/' + '3'*32)[1]['receipt']['status'] == 'accepted'
                            finish_workers()
                    assert send('/harden', b'{}')[0] == 200
                    for digit in ('1', '2', '3', '4'):
                        assert send(root + '/preflight-action-requests/' + digit*32)[0] == 200
                    proof = send('/evidence')[1]
                    assert proof['unchanged'] and proof['archives_verified'] and proof['cancel_signalled'], proof
                    assert (proof['inspections'], proof['signals'], proof['originals']) == (3, 1, 4), proof
                print(json.dumps(dict(preflight_self_test=True, legacy=args.legacy)), flush=True)
                server.shutdown()
                worker.join(5)
        finally:
            finish_workers()
            server.server_close()


if __name__ == '__main__':
    main()
