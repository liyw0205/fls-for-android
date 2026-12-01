import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_maintenance_recovery_test.dart';
import 'panel_backup_restore_recovery_test.dart';
import 'panel_test_http.dart';

const dataPanelId = 'https://fls.example/panel';
const otherTarget = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const dataCredentials = PanelSessionCredentials(
  cookie: 'native_session=test-session',
  csrfToken: 'test-csrf',
);

PanelActionRecord dataRecord(String kind) => PanelActionRecord(
  panelId: dataPanelId,
  installationId: installationId,
  kind: kind,
  requestId: requestId,
  createdAt: DateTime.utc(2026, 12, 1),
);

PanelApiClient dataApi(
  Future<http.Response> Function(http.Request) handler, {
  PanelActionStore store = const SharedPanelActionStore(),
}) => PanelApiClient(
  baseUrl: dataPanelId,
  credentials: dataCredentials,
  actionStore: store,
  client: panelMockClient(handler),
);

http.Response dataBusy() => backupJson({
  'ok': false,
  'code': 'panel_storage_busy',
  'private': 'must not become recovery metadata',
}, 503);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final (kind, action) in [
    ('backup_restore', 'submit'),
    ('backup_restore', 'recover_directories'),
    ('backup_maintenance', 'recover_directories'),
    ('backup_maintenance', 'finalize_directories'),
  ]) {
    test('$kind $action reads original then bound installation only', () async {
      final target = action == 'submit' ? requestId : restoreTarget;
      final calls = <String>[];
      final api = dataApi((request) async {
        expect(request.method, 'GET');
        expect(request.headers['Cookie'], dataCredentials.cookie);
        calls.add(request.url.path);
        if (request.url.path.endsWith('/installation')) {
          final scope = request.headers['X-FLS-Recovery-Restore'];
          if (scope == null) return dataBusy();
          expect(scope, target);
          expect(request.followRedirects, false);
          return installationResponse();
        }
        expect(request.headers['X-FLS-Installation'], installationId);
        expect(request.headers['X-FLS-Recovery-Restore'], isNull);
        expect(
          request.url.path,
          '/panel/api/backup/native/${kind == 'backup_restore' ? 'restore' : 'maintenance'}-action-requests/$requestId',
        );
        return backupJson({
          'ok': true,
          'receipt': kind == 'backup_restore'
              ? restoreOriginal(action: action)
              : maintenanceOriginal(action: action),
        });
      });
      addTearDown(api.close);
      final receipt = await PanelActionRecoveryManager(
        api,
        const SharedPanelActionStore(),
      ).query(dataRecord(kind));
      expect(
        receipt.backupRestore?.restoreId ??
            receipt.backupMaintenance?.restoreId,
        target,
      );
      expect(calls, hasLength(3));
      expect(calls.first, endsWith('/installation'));
      expect(calls.last, endsWith('/installation'));
      expect(await const SharedPanelActionStore().load(dataPanelId), isEmpty);
    });
  }

  for (final (status, code) in [
    (401, 'panel_storage_busy'),
    (403, 'panel_storage_busy'),
    (503, 'service_unavailable'),
    (503, null),
  ]) {
    test('ordinary $status/$code never enters recovery exception', () async {
      var requests = 0;
      final api = dataApi((request) async {
        requests++;
        expect(request.url.path, endsWith('/installation'));
        return backupJson({'ok': false, 'code': code}, status);
      });
      addTearDown(api.close);
      await expectLater(
        PanelActionRecoveryManager(
          api,
          const SharedPanelActionStore(),
        ).query(dataRecord('backup_restore')),
        throwsA(isA<PanelApiException>()),
      );
      expect(requests, 1);
    });
  }

  for (final kind in [
    'task',
    'backup',
    'backup_preflight',
    'backup_followup',
  ]) {
    test('$kind cannot use data recovery authorization', () async {
      var requests = 0;
      final api = dataApi((_) async {
        requests++;
        return dataBusy();
      });
      addTearDown(api.close);
      await expectLater(
        PanelActionRecoveryManager(
          api,
          const SharedPanelActionStore(),
        ).query(dataRecord(kind)),
        throwsA(isA<PanelApiException>()),
      );
      expect(requests, 1);
    });
  }

  for (final mutation in <Map<String, Object?>>[
    {'request_id': otherTarget},
    {'restore_id': otherTarget},
    {'kind': 'backup'},
    {'filename': 'private.zip'},
    {'state': 'prepared'},
    {
      'action': 'resolve',
      'status': 'completed',
      'code': 'operator_confirmed_not_applied',
      'restore_id': restoreTarget,
    },
  ]) {
    test(
      'invalid or disallowed original $mutation cannot select a target',
      () async {
        var scopedReads = 0;
        final api = dataApi((request) async {
          if (request.url.path.endsWith('/installation')) {
            if (request.headers.containsKey('X-FLS-Recovery-Restore')) {
              scopedReads++;
              return installationResponse();
            }
            return dataBusy();
          }
          return backupJson({
            'ok': true,
            'receipt': {...restoreOriginal(), ...mutation},
          });
        });
        addTearDown(api.close);
        await expectLater(
          PanelActionRecoveryManager(
            api,
            const SharedPanelActionStore(),
          ).query(dataRecord('backup_restore')),
          throwsA(isA<PanelApiException>()),
        );
        expect(scopedReads, 0);
      },
    );
  }

  test(
    'scoped installation replacement leaves original result unknown',
    () async {
      final api = dataApi((request) async {
        if (request.url.path.endsWith('/installation')) {
          return request.headers.containsKey('X-FLS-Recovery-Restore')
              ? installationResponse(otherTarget)
              : dataBusy();
        }
        return backupJson({'ok': true, 'receipt': restoreOriginal()});
      });
      addTearDown(api.close);
      await expectLater(
        PanelActionRecoveryManager(
          api,
          const SharedPanelActionStore(),
        ).query(dataRecord('backup_restore')),
        throwsA(
          isA<PanelApiException>().having(
            (error) => error.message,
            'message',
            contains('已更换'),
          ),
        ),
      );
    },
  );

  test(
    'scoped installation reads neither fill nor clear ordinary cache',
    () async {
      var ordinary = 0;
      var scoped = 0;
      final api = dataApi((request) async {
        if (request.headers.containsKey('X-FLS-Recovery-Restore')) {
          scoped++;
          return scoped == 2 ? dataBusy() : installationResponse(otherTarget);
        }
        ordinary++;
        return installationResponse();
      });
      addTearDown(api.close);
      expect(
        await api.fetchInstallationIdentity(recoveryRestoreId: restoreTarget),
        otherTarget,
      );
      expect(await api.fetchInstallationIdentity(), installationId);
      await expectLater(
        api.fetchInstallationIdentity(recoveryRestoreId: restoreTarget),
        throwsA(isA<PanelApiException>()),
      );
      expect(await api.fetchInstallationIdentity(), installationId);
      expect(
        await api.fetchInstallationIdentity(recoveryRestoreId: restoreTarget),
        otherTarget,
      );
      expect(ordinary, 1);
      expect(scoped, 3);
    },
  );

  test(
    'concurrent recovery targets never share installation requests',
    () async {
      final first = Completer<http.Response>();
      final second = Completer<http.Response>();
      final started = Completer<void>();
      final targets = <String>[];
      final api = dataApi((request) async {
        final target = request.headers['X-FLS-Recovery-Restore']!;
        targets.add(target);
        if (targets.length == 2) started.complete();
        return target == restoreTarget ? first.future : second.future;
      });
      addTearDown(api.close);
      final one = api.fetchInstallationIdentity(
        recoveryRestoreId: restoreTarget,
      );
      final two = api.fetchInstallationIdentity(recoveryRestoreId: otherTarget);
      await started.future;
      second.complete(installationResponse(otherTarget));
      first.complete(installationResponse());
      expect(await one, installationId);
      expect(await two, otherTarget);
      expect(targets, [restoreTarget, otherTarget]);
    },
  );

  test(
    'busy lookup after page generation changes never starts fallback',
    () async {
      final response = Completer<http.Response>();
      final started = Completer<void>();
      var requests = 0;
      final api = dataApi((_) async {
        requests++;
        started.complete();
        return response.future;
      });
      addTearDown(api.close);
      final pending = PanelActionRecoveryManager(
        api,
        const SharedPanelActionStore(),
      ).query(dataRecord('backup_restore'));
      final rejected = expectLater(pending, throwsA(isA<PanelApiException>()));
      await started.future;
      api.setMutationDispatchEnabled(false);
      api.setMutationDispatchEnabled(true);
      response.complete(dataBusy());
      await rejected;
      expect(requests, 1);
    },
  );

  for (final status in [200, 401]) {
    test(
      'late scoped $status is ignored after page generation changes',
      () async {
        final response = Completer<http.Response>();
        final started = Completer<void>();
        final api = dataApi((_) async {
          started.complete();
          return response.future;
        });
        addTearDown(api.close);
        final pending = api.fetchInstallationIdentity(
          recoveryRestoreId: restoreTarget,
        );
        final rejected = expectLater(
          pending,
          throwsA(
            isA<PanelApiException>().having(
              (error) => error.statusCode,
              'statusCode',
              isNull,
            ),
          ),
        );
        await started.future;
        api.setMutationDispatchEnabled(false);
        api.setMutationDispatchEnabled(true);
        response.complete(
          status == 200
              ? installationResponse()
              : backupJson({'ok': false}, status),
        );
        await rejected;
        expect(api.sessionCredentials.cookie, dataCredentials.cookie);
      },
    );
  }

  for (final (method, path, scope, body) in <(String, String, String, Object?)>[
    ('GET', '/api/about/native/installation', 'invalid', null),
    ('GET', '/api/tasks', restoreTarget, null),
    ('GET', '/api/backup/native/files', restoreTarget, null),
    ('GET', '/api/backup/native/restores/$otherTarget', restoreTarget, null),
    (
      'GET',
      '/api/about/native/installation?token=private',
      restoreTarget,
      null,
    ),
    (
      'POST',
      '/api/backup/native/restores/$restoreTarget/resolve',
      restoreTarget,
      {'request_id': requestId, 'record_result': true, 'confirm': true},
    ),
    (
      'POST',
      '/api/backup/native/restores/$restoreTarget/recover-directories',
      restoreTarget,
      {'request_id': requestId, 'confirm': true},
    ),
    (
      'POST',
      '/api/backup/native/restores/$restoreTarget/recover-directories',
      restoreTarget,
      {'request_id': requestId, 'record_result': true},
    ),
    (
      'POST',
      '/api/backup/native/restores/$restoreTarget/recover-directories',
      restoreTarget,
      {'request_id': restoreTarget, 'record_result': true, 'confirm': true},
    ),
  ]) {
    test(
      'invalid scope $method $path causes zero HTTP and record writes',
      () async {
        var requests = 0;
        final api = dataApi((_) async {
          requests++;
          return installationResponse();
        });
        addTearDown(api.close);
        await expectLater(
          method == 'GET'
              ? api.getJson(path, recoveryRestoreId: scope)
              : api.postJson(path, body, recoveryRestoreId: scope),
          throwsA(isA<PanelApiException>()),
        );
        expect(requests, 0);
        expect(await const SharedPanelActionStore().load(dataPanelId), isEmpty);
      },
    );
  }

  test('hidden scoped GET is rejected before HTTP', () async {
    var requests = 0;
    final api = dataApi((_) async {
      requests++;
      return installationResponse();
    });
    addTearDown(api.close);
    api.setMutationDispatchEnabled(false);
    await expectLater(
      api.fetchInstallationIdentity(recoveryRestoreId: restoreTarget),
      throwsA(isA<PanelApiException>()),
    );
    expect(requests, 0);
  });

  test(
    'bound rollback persists only five identities before a single POST',
    () async {
      var posts = 0;
      final api = dataApi((request) async {
        expect(request.headers['X-FLS-Recovery-Restore'], restoreTarget);
        expect(request.followRedirects, false);
        if (request.url.path.endsWith('/installation')) {
          return installationResponse();
        }
        expect(request.headers['X-FLS-Installation'], installationId);
        if (request.url.path.endsWith('/restore-action-capabilities')) {
          return backupJson(restoreCapabilities());
        }
        expect(request.method, 'POST');
        expect(
          request.url.path,
          '/panel/api/backup/native/restores/$restoreTarget/recover-directories',
        );
        expect(request.headers['X-CSRF-Token'], dataCredentials.csrfToken);
        final saved = (await const SharedPanelActionStore().load(
          dataPanelId,
        )).single;
        expect(saved.toJson().length, 5);
        expect(saved.kind, 'backup_restore');
        expect(saved.installationId, installationId);
        expect(saved.requestId, requestId);
        expect(jsonDecode(request.body), {
          'request_id': requestId,
          'record_result': true,
          'confirm': true,
        });
        posts++;
        throw http.ClientException('lost rollback response');
      });
      addTearDown(api.close);
      final manager = PanelBackupManager(
        api,
        recoveryRestoreId: restoreTarget,
        expectedInstallation: installationId,
      );
      Future<Object> rollback() => manager.recoverRestoreDirectoriesRecorded(
        requestId: requestId,
        restoreId: restoreTarget,
      );
      await expectLater(rollback(), throwsA(isA<PanelApiException>()));
      expect(manager.recovery.find(requestId)!.dispatchAttempted, true);
      await expectLater(rollback(), throwsA(isA<StateError>()));
      expect(posts, 1);
      final raw = (await SharedPreferences.getInstance()).getString(
        SharedPanelActionStore.storageKey,
      )!;
      expect(raw, isNot(contains(restoreTarget)));
      expect(raw, isNot(contains(dataCredentials.cookie)));
    },
  );

  for (final stage in ['capability', 'installation', 'store']) {
    test(
      'page changes during $stage prevent bound rollback dispatch',
      () async {
        final response = Completer<http.Response>();
        final started = Completer<void>();
        final store = DeferredBackupStore(fail: false);
        var posts = 0;
        final api = dataApi((request) async {
          if (request.method == 'POST') {
            posts++;
            throw StateError('must not dispatch');
          }
          final capability = request.url.path.endsWith(
            '/restore-action-capabilities',
          );
          if ((stage == 'capability' && capability) ||
              (stage == 'installation' && !capability)) {
            started.complete();
            return response.future;
          }
          return capability
              ? backupJson(restoreCapabilities())
              : installationResponse();
        }, store: stage == 'store' ? store : const SharedPanelActionStore());
        addTearDown(api.close);
        final manager = PanelBackupManager(
          api,
          recoveryRestoreId: restoreTarget,
          expectedInstallation: installationId,
        );
        final pending = manager.recoverRestoreDirectoriesRecorded(
          requestId: requestId,
          restoreId: restoreTarget,
        );
        final rejected = expectLater(
          pending,
          throwsA(isA<PanelApiException>()),
        );
        await (stage == 'store' ? store.started.future : started.future);
        api.setMutationDispatchEnabled(false);
        api.setMutationDispatchEnabled(true);
        if (stage == 'store') {
          store.release.complete();
        } else {
          response.complete(
            stage == 'capability'
                ? backupJson(restoreCapabilities())
                : installationResponse(),
          );
        }
        await rejected;
        expect(posts, 0);
        expect(
          await const SharedPanelActionStore().load(dataPanelId),
          stage == 'store' ? hasLength(1) : isEmpty,
        );
      },
    );
  }

  test(
    'bound manager refuses another target before capability reads',
    () async {
      var requests = 0;
      final api = dataApi((_) async {
        requests++;
        throw StateError('must not send');
      });
      addTearDown(api.close);
      final manager = PanelBackupManager(
        api,
        recoveryRestoreId: restoreTarget,
        expectedInstallation: installationId,
      );
      await expectLater(
        manager.recoverRestoreDirectoriesRecorded(
          requestId: requestId,
          restoreId: otherTarget,
        ),
        throwsA(isA<PanelApiException>()),
      );
      await expectLater(
        manager.maintenanceActions.submit(
          requestId: requestId,
          action: 'finalize_directories',
          restoreId: otherTarget,
          version: 'e' * 64,
        ),
        throwsA(isA<PanelApiException>()),
      );
      expect(requests, 0);
    },
  );
}
