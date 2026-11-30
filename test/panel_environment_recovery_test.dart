import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_environment_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_runtime_deps_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_test_http.dart';

Map<String, Object?> environmentReceipt({
  String action = 'install',
  String state = 'recorded',
  String status = 'succeeded',
  String code = 'exit_zero',
  String? installId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  Object? returnCode = 0,
}) => {
  'request_id': requestId,
  'kind': 'environment',
  'action': action,
  'state': state,
  'status': status,
  'install_id': installId,
  'code': code,
  'returncode': returnCode,
};

http.Response environmentCapabilities() => environmentJson({
  'ok': true,
  'capabilities': {
    'version': 1,
    'original_results': true,
    'actions': [
      'install',
      'uninstall',
      'runtime',
      'cancel',
      'retry',
      'confirm_stopped',
    ],
    'max_records': 4096,
    'max_record_bytes': 16384,
    'automatic_expiry': false,
  },
});

http.Response environmentJson(Object? value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);

Future<void> submitEnvironment(
  PanelRuntimeDepsManager manager,
  String action, {
  void Function()? beforeDispatch,
}) async {
  final jobId = 'a' * 32;
  switch (action) {
    case 'install':
      await manager.installDependency(
        'private-package',
        requestId: requestId,
        beforeDispatch: beforeDispatch,
      );
    case 'uninstall':
      await manager.uninstallDependency(
        'private-package',
        requestId: requestId,
        beforeDispatch: beforeDispatch,
      );
    case 'runtime':
      await manager.installRuntime(
        'node',
        requestId: requestId,
        beforeDispatch: beforeDispatch,
      );
    case 'cancel':
      await manager.cancel(jobId, requestId, beforeDispatch: beforeDispatch);
    case 'retry':
      await manager.retry(jobId, requestId, beforeDispatch: beforeDispatch);
    case 'confirm_stopped':
      await manager.confirmRetrySafety(
        jobId,
        requestId: requestId,
        beforeDispatch: beforeDispatch,
      );
  }
}

void main() {
  const session = PanelSessionCredentials(
    cookie: 'fls_native_session=environment',
    csrfToken: 'csrf',
  );
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in PanelEnvironmentReceipt.actions) {
    test(
      '$action persists only identity and recovers lost response without replay',
      () async {
        const store = SharedPanelActionStore();
        final calls = <String>[];
        var writes = 0;
        final api = PanelApiClient(
          baseUrl: 'https://panel.example',
          credentials: session,
          actionStore: store,
          client: panelMockClient((request) async {
            calls.add('${request.method} ${request.url.path}');
            if (request.url.path == '/api/about/native/installation') {
              return installationResponse();
            }
            if (request.url.path == '/api/deps/action-capabilities') {
              return environmentCapabilities();
            }
            if (request.method == 'POST') {
              writes++;
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              expect(body['record_result'], true);
              expect(body['request_id'], requestId);
              expect(request.headers['x-fls-installation'], installationId);
              expect(request.headers['x-csrf-token'], session.csrfToken);
              expect(body.keys.toSet(), {
                'record_result',
                'request_id',
                if ({'install', 'uninstall'}.contains(action)) 'name',
                if (action == 'confirm_stopped') 'confirm_not_running',
              });
              expect(request.url.path, switch (action) {
                'runtime' => '/api/install/runtime/node',
                'cancel' || 'retry' => '/api/deps/install-$action/${'a' * 32}',
                'confirm_stopped' =>
                  '/api/deps/install-recovery-confirm/${'a' * 32}',
                _ => '/api/deps/$action',
              });
              expect((await store.load(apiPanel)).single.kind, 'environment');
              throw http.ClientException('lost reply');
            }
            expect(request.url.path, '/api/deps/action-requests/$requestId');
            expect(request.url.query, isEmpty);
            expect(request.headers['x-fls-installation'], installationId);
            return environmentJson({
              'ok': true,
              'receipt': environmentReceipt(
                action: action,
                status: action == 'cancel'
                    ? 'accepted'
                    : action == 'confirm_stopped'
                    ? 'confirmed'
                    : 'succeeded',
                code: action == 'cancel'
                    ? 'cancel_requested'
                    : action == 'confirm_stopped'
                    ? 'stop_acknowledged'
                    : 'exit_zero',
                returnCode: {'cancel', 'confirm_stopped'}.contains(action)
                    ? null
                    : 0,
              ),
            });
          }),
        );
        addTearDown(api.close);
        final manager = PanelRuntimeDepsManager(api);
        expect(manager.actions.dispatchAttempted(requestId), false);
        await expectLater(
          submitEnvironment(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(manager.actions.dispatchAttempted(requestId), true);
        final record = (await const SharedPanelActionStore().load(
          apiPanel,
        )).single;
        expect(record.toJson().keys.toSet(), {
          'panel_id',
          'installation_id',
          'kind',
          'request_id',
          'created_at',
        });
        expect(jsonEncode(record.toJson()), isNot(contains('private-package')));
        final receipt = (await PanelActionRecoveryManager(
          api,
          store,
        ).query(record)).environment!;
        expect(receipt.action, action);
        expect(receipt.installId, 'a' * 32);
        await expectLater(
          submitEnvironment(PanelRuntimeDepsManager(api), action),
          throwsA(isA<PanelApiException>()),
        );
        expect(writes, 1);
        expect(
          calls.where(
            (call) =>
                call.contains('install-log') ||
                call.contains('install-history') ||
                call.contains('packages'),
          ),
          isEmpty,
        );
      },
    );
  }

  for (final status in [401, 403, 503]) {
    test('capability $status never downgrades or dispatches', () async {
      final api = PanelApiClient(
        baseUrl: apiPanel,
        credentials: session,
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/api/deps/action-capabilities');
          return environmentJson({'ok': false}, status);
        }),
      );
      addTearDown(api.close);
      final manager = PanelRuntimeDepsManager(api);
      await expectLater(
        submitEnvironment(manager, 'install'),
        throwsA(isA<PanelApiException>()),
      );
      expect(manager.actions.dispatchAttempted(requestId), false);
      expect(await const SharedPanelActionStore().load(apiPanel), isEmpty);
    });
  }

  test(
    'only capability 404 uses legacy body without claiming original recovery',
    () async {
      var writes = 0;
      final api = PanelApiClient(
        baseUrl: apiPanel,
        credentials: session,
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('action-capabilities')) {
            return environmentJson({'ok': false}, 404);
          }
          expect(request.method, 'POST');
          writes++;
          expect(jsonDecode(request.body), {
            'name': 'private-package',
            'request_id': requestId,
          });
          throw http.ClientException('lost legacy response');
        }),
      );
      addTearDown(api.close);
      final manager = PanelRuntimeDepsManager(api);
      await expectLater(
        submitEnvironment(manager, 'install'),
        throwsA(isA<PanelApiException>()),
      );
      expect(manager.actions.usesReceipts(requestId), false);
      expect(manager.actions.dispatchAttempted(requestId), true);
      expect(writes, 1);
      expect(await const SharedPanelActionStore().load(apiPanel), isEmpty);
    },
  );

  test('capability completed after leaving page causes zero writes', () async {
    final waiting = Completer<http.Response>();
    var active = true;
    final api = PanelApiClient(
      baseUrl: apiPanel,
      credentials: session,
      actionStore: const SharedPanelActionStore(),
      client: panelMockClient((request) async {
        expect(request.url.path, '/api/deps/action-capabilities');
        return waiting.future;
      }),
    );
    addTearDown(api.close);
    final pending = submitEnvironment(
      PanelRuntimeDepsManager(api),
      'install',
      beforeDispatch: () {
        if (!active) throw const PanelApiException('left page');
      },
    );
    final assertion = expectLater(pending, throwsA(isA<PanelApiException>()));
    active = false;
    waiting.complete(environmentCapabilities());
    await assertion;
    expect(await const SharedPanelActionStore().load(apiPanel), isEmpty);
  });

  test(
    'strict receipt accepts all starts and independent acknowledgements',
    () {
      for (final action in ['install', 'uninstall', 'runtime', 'retry']) {
        expect(
          PanelEnvironmentReceipt.fromJson(
            environmentReceipt(action: action),
            requestId,
          ).returnCode,
          0,
        );
        expect(
          PanelEnvironmentReceipt.fromJson(
            environmentReceipt(
              action: action,
              status: 'failed',
              code: 'exit_nonzero',
              returnCode: -9,
            ),
            requestId,
          ).status,
          'failed',
        );
      }
      for (final state in ['unknown', 'recorded']) {
        expect(
          PanelEnvironmentReceipt.fromJson(
            environmentReceipt(
              state: state,
              status: 'unknown',
              code: 'interrupted',
              returnCode: null,
            ),
            requestId,
          ).status,
          'unknown',
        );
      }
    },
  );

  test(
    'recorded writes fail before dispatch when phone storage is unavailable',
    () async {
      final api = PanelApiClient(
        baseUrl: apiPanel,
        credentials: session,
        actionStore: _BrokenStore(),
        client: panelMockClient((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          return environmentCapabilities();
        }),
      );
      addTearDown(api.close);
      final manager = PanelRuntimeDepsManager(api);
      await expectLater(
        submitEnvironment(manager, 'install'),
        throwsA(isA<PanelApiException>()),
      );
      expect(manager.actions.dispatchAttempted(requestId), false);
    },
  );

  for (final defect in [
    'duplicate',
    'partial',
    'expiry',
    'version',
    'capacity',
  ]) {
    test('malformed $defect capability prevents all writes', () async {
      final caps =
          jsonDecode(environmentCapabilities().body) as Map<String, dynamic>;
      final data = caps['capabilities'] as Map<String, dynamic>;
      switch (defect) {
        case 'duplicate':
          data['actions'] = [
            'install',
            'uninstall',
            'runtime',
            'cancel',
            'retry',
            'retry',
          ];
        case 'partial':
          data['actions'] = ['install'];
        case 'expiry':
          data['automatic_expiry'] = true;
        case 'version':
          data['version'] = 1.0;
        case 'capacity':
          data['max_records'] = 4096.0;
      }
      final api = PanelApiClient(
        baseUrl: apiPanel,
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/api/deps/action-capabilities');
          return environmentJson(caps);
        }),
      );
      addTearDown(api.close);
      await expectLater(
        submitEnvironment(PanelRuntimeDepsManager(api), 'install'),
        throwsA(isA<PanelApiException>()),
      );
    });
  }

  test('explicit recorded request cannot bypass missing phone store', () async {
    final api = PanelApiClient(
      baseUrl: apiPanel,
      client: panelMockClient((_) async => fail('no dispatch')),
    );
    addTearDown(api.close);
    await expectLater(
      api.postJson('/api/deps/install', {
        'request_id': requestId,
        'record_result': true,
        'name': 'fixture',
      }),
      throwsA(isA<PanelApiException>()),
    );
  });

  final invalid = <String, Map<String, Object?>>{
    'extra private data': {...environmentReceipt(), 'name': 'private'},
    'wrong identity': {...environmentReceipt(), 'request_id': 'b' * 32},
    'wrong kind': {...environmentReceipt(), 'kind': 'task'},
    'success without exit': environmentReceipt(returnCode: null),
    'success nonzero': environmentReceipt(returnCode: 1),
    'failed zero': environmentReceipt(status: 'failed', code: 'exit_nonzero'),
    'bool exit': environmentReceipt(returnCode: true),
    'fraction exit': environmentReceipt(returnCode: 0.0),
    'overflow exit': environmentReceipt(returnCode: 4294967296),
    'unknown with exit': environmentReceipt(
      status: 'unknown',
      code: 'interrupted',
    ),
    'prepared success': environmentReceipt(state: 'unknown'),
    'cancel success': environmentReceipt(action: 'cancel'),
    'confirm success': environmentReceipt(action: 'confirm_stopped'),
    'no install binding': environmentReceipt(installId: null),
    'unknown action': environmentReceipt(action: 'refresh'),
    'unknown code': environmentReceipt(code: 'current_version_matches'),
  };
  for (final entry in invalid.entries) {
    test('strict receipt rejects ${entry.key}', () {
      expect(
        () => PanelEnvironmentReceipt.fromJson(entry.value, requestId),
        throwsFormatException,
      );
    });
  }
}

const apiPanel = 'https://panel.example';

class _BrokenStore implements PanelActionStore {
  @override
  Future<bool> add(PanelActionRecord record) async =>
      throw StateError('fixture storage failure');
  @override
  Future<List<PanelActionRecord>> load(String panelId) async => [];
  @override
  Future<void> remove(PanelActionRecord record) async {}
}
