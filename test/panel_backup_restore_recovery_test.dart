import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_backup.dart';
import 'package:fls_for_android/models/panel_backup_restore_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:fls_for_android/services/panel_backup_restore_actions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_preflight_recovery_test.dart' show currentPreflightPayload;
import 'panel_test_http.dart';

const restoreTarget = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const restoreActions = ['submit', 'resolve', 'recover_directories'];

Map<String, Object?> restoreCapabilities() => {
  'ok': true,
  'capabilities': <String, Object?>{
    'version': 1,
    'original_results': true,
    'actions': restoreActions,
    'max_records': 4096,
    'max_record_bytes': 16384,
    'automatic_expiry': false,
  },
};

Map<String, Object?> restoreOriginal({
  String id = requestId,
  String action = 'submit',
  String? target,
  String state = 'recorded',
  String? status,
  String? code,
}) => {
  'request_id': id,
  'kind': 'backup_restore',
  'action': action,
  'state': state,
  'status': status ?? (action == 'submit' ? 'accepted' : 'completed'),
  'restore_id': target ?? (action == 'submit' ? id : restoreTarget),
  'code':
      code ??
      switch (action) {
        'submit' => 'restore_submitted',
        'resolve' => 'operator_confirmed_not_applied',
        _ => 'directories_rolled_back',
      },
};

Map<String, Object?> currentRestorePayload({
  String id = requestId,
  String state = 'restored',
  bool directory = false,
}) => {
  'ok': true,
  'restore': {
    'request_id': id,
    'preflight_id': requestId,
    'filename': 'private.zip',
    'archive_sha256': 'c' * 64,
    'archive_size_bytes': 3,
    'restore_items': ['data'],
    'restore_dependencies': false,
    'state': state,
    'phase': state,
    'active': state == 'accepted',
    'committed': state == 'restored',
    'live_state_unchanged': state == 'failed',
    'restore_outcome_unknown': state == 'unknown',
    'directory_recovery_required': directory,
    'error': '',
    'created_at': 1,
    'updated_at': 2,
    'scheduler': {
      'state': 'pending',
      'required': true,
      'operation_id': '',
      'error': '',
    },
    'dependencies': {
      'state': 'not_requested',
      'operation_id': '',
      'error': '',
      'output': '',
    },
  },
};

Future<PanelBackupRestoreReceipt> submitRestoreAction(
  PanelBackupManager manager,
  String action,
) => switch (action) {
  'submit' => manager.createRestoreRecorded(
    requestId: requestId,
    preflight: PanelBackupPreflight.fromJson(currentPreflightPayload()),
    items: ['data'],
    restoreDependencies: false,
    confirmDataImpact: true,
  ),
  'resolve' => manager.resolveRestoreRecorded(
    requestId: requestId,
    restoreId: restoreTarget,
    restored: false,
  ),
  _ => manager.recoverRestoreDirectoriesRecorded(
    requestId: requestId,
    restoreId: restoreTarget,
  ),
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in restoreActions) {
    test(
      '$action strict DTO rejects other identities, protocols and unsupported outcomes',
      () {
        final row = restoreOriginal(action: action);
        expect(
          PanelBackupRestoreReceipt.fromJson(row, requestId).action,
          action,
        );
        for (final mutation in [
          {'kind': 'backup'},
          {'request_id': restoreTarget},
          {'action': 'cancel'},
          {'restore_id': action == 'submit' ? restoreTarget : requestId},
          {'restore_id': 'legacy'},
          {'status': 'succeeded'},
          {'state': 'prepared'},
          {'filename': 'private.zip'},
          {'code': 'ready'},
          {'state': 'unknown'},
        ]) {
          expect(
            () => PanelBackupRestoreReceipt.fromJson({
              ...row,
              ...mutation,
            }, requestId),
            throwsFormatException,
            reason: '$mutation',
          );
        }
        for (final (state, code) in [
          ('unknown', 'interrupted'),
          ('recorded', 'legacy_result_unavailable'),
        ]) {
          expect(
            PanelBackupRestoreReceipt.fromJson({
              ...row,
              'state': state,
              'status': 'unknown',
              'code': code,
            }, requestId).status,
            'unknown',
          );
        }
      },
    );

    test(
      '$action direct response accepts original result without querying current restore',
      () async {
        var posts = 0;
        final api = recordedBackupApi((request) async {
          if (request.url.path.endsWith('/restore-action-capabilities')) {
            return backupJson(restoreCapabilities());
          }
          expect(request.method, 'POST');
          posts++;
          return backupJson({
            'ok': true,
            'receipt': restoreOriginal(action: action),
          }, action == 'submit' ? 202 : 200);
        });
        addTearDown(api.close);
        final manager = PanelBackupManager(api);
        final receipt = await submitRestoreAction(manager, action);
        final operation = manager.recovery.find(requestId)!;
        expect(operation.restoreOriginal, same(receipt));
        expect(operation.restoreAction, action);
        expect(operation.canReview, true);
        expect(posts, 1);
      },
    );

    test(
      '$action lost reply preserves five identities, prohibits replay and permits independent reconstruction',
      () async {
        var posts = 0;
        var reads = 0;
        final api = recordedBackupApi((request) async {
          if (request.url.path.endsWith('/restore-action-capabilities')) {
            return backupJson(restoreCapabilities());
          }
          if (request.method == 'GET') {
            expect(
              request.url.path,
              '/panel/api/backup/native/restore-action-requests/$requestId',
            );
            reads++;
            return backupJson({
              'ok': true,
              'receipt': restoreOriginal(action: action),
            });
          }
          posts++;
          final saved = (await const SharedPanelActionStore().load(
            'https://fls.example/panel',
          )).single;
          expect(saved.kind, 'backup_restore');
          expect(saved.toJson().length, 5);
          expect(request.headers['X-FLS-Installation'], installationId);
          final body = jsonDecode(request.body) as Map;
          expect(body['request_id'], requestId);
          expect(body['record_result'], true);
          expect(request.url.path, switch (action) {
            'submit' => '/panel/api/backup/native/restores',
            'resolve' =>
              '/panel/api/backup/native/restores/$restoreTarget/resolve',
            _ =>
              '/panel/api/backup/native/restores/$restoreTarget/recover-directories',
          });
          if (action == 'submit') {
            expect(body['restore_items'], ['data']);
            expect(body['confirm_data_impact'], true);
            expect(body['archive_sha256'], 'c' * 64);
          } else {
            expect(body['confirm'], true);
            if (action == 'resolve') expect(body['outcome'], 'not_applied');
          }
          throw http.ClientException('lost after dispatch');
        });
        addTearDown(api.close);
        final manager = PanelBackupManager(api);
        await expectLater(
          submitRestoreAction(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        final operation = manager.recovery.find(requestId)!;
        expect(operation.dispatchAttempted, true);
        expect(operation.status, isNull);
        expect(manager.releaseUnsent(operation), false);
        final renewed = PanelBackupManager(api, recovery: manager.recovery);
        await expectLater(
          submitRestoreAction(renewed, action),
          throwsA(isA<StateError>()),
        );
        expect(
          await renewed.queryOperation(operation),
          isA<PanelBackupRestoreReceipt>(),
        );
        final reconstructed = PanelActionRecoveryManager(
          api,
          const SharedPanelActionStore(),
        );
        final result = await reconstructed.query(
          (await reconstructed.load()).single,
        );
        expect(result.backupRestore!.action, action);
        expect(result.backup, isNull);
        expect(result.backupPreflight, isNull);
        expect(reads, 2);
        expect(posts, 1);
        final raw = (await SharedPreferences.getInstance()).getString(
          SharedPanelActionStore.storageKey,
        )!;
        for (final secret in [
          'private.zip',
          restoreTarget,
          'preflight_id',
          'sha256',
          'outcome',
          'restore_items',
        ]) {
          expect(raw, isNot(contains(secret)));
        }
        await expectLater(
          submitRestoreAction(PanelBackupManager(api), action),
          throwsA(isA<PanelApiException>()),
        );
        expect(posts, 1);
      },
    );

    for (final mode in [
      'broken-store',
      'pending-store',
      'missing-installation',
    ]) {
      test(
        '$action $mode sends zero writes and releases unsent memory record',
        () async {
          final store = DeferredBackupStore(fail: mode == 'broken-store');
          var posts = 0;
          final api = PanelApiClient(
            baseUrl: 'https://fls.example/panel',
            actionStore: store,
            client: panelMockClient((request) async {
              if (request.method == 'POST') posts++;
              if (request.url.path.endsWith('/installation')) {
                return mode == 'missing-installation'
                    ? backupJson({'ok': false}, 404)
                    : installationResponse();
              }
              return backupJson(restoreCapabilities());
            }),
          );
          addTearDown(api.close);
          final manager = PanelBackupManager(api);
          final assertion = expectLater(
            submitRestoreAction(manager, action),
            throwsA(isA<PanelApiException>()),
          );
          if (mode == 'pending-store') {
            await store.started.future;
            manager.recovery.invalidateObservations();
            store.release.complete();
          }
          await assertion;
          expect(posts, 0);
          expect(manager.recovery.operations, isEmpty);
        },
      );
    }

    test('$action explicit recorded POST cannot bypass absent store', () async {
      var calls = 0;
      final api = recordedBackupApi((_) async {
        calls++;
        return backupJson({'ok': false});
      }, store: null);
      addTearDown(api.close);
      await expectLater(
        api.postJson(
          switch (action) {
            'submit' => '/api/backup/native/restores',
            'resolve' => '/api/backup/native/restores/$restoreTarget/resolve',
            _ =>
              '/api/backup/native/restores/$restoreTarget/recover-directories',
          },
          {'request_id': requestId, 'record_result': true},
        ),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls, 0);
    });

    for (final status in [200, 401]) {
      test(
        '$action late $status after invalidation cannot update original result',
        () async {
          final entered = Completer<void>();
          final waiting = Completer<void>();
          var posts = 0;
          final api = recordedBackupApi((request) async {
            if (request.url.path.endsWith('/restore-action-capabilities')) {
              return backupJson(restoreCapabilities());
            }
            posts++;
            entered.complete();
            await waiting.future;
            return backupJson({
              'ok': true,
              'receipt': restoreOriginal(action: action),
            }, status);
          });
          addTearDown(api.close);
          final manager = PanelBackupManager(api);
          final assertion = expectLater(
            submitRestoreAction(manager, action),
            throwsA(isA<PanelApiException>()),
          );
          await entered.future;
          manager.recovery.invalidateObservations();
          waiting.complete();
          await assertion;
          expect(manager.recovery.find(requestId)!.restoreOriginal, isNull);
          expect(manager.recovery.find(requestId)!.dispatchAttempted, true);
          expect(posts, 1);
        },
      );
    }
  }

  for (final status in [401, 403, 503]) {
    test('capability $status never selects legacy protocol', () async {
      final api = recordedBackupApi((request) async {
        expect(request.method, 'GET');
        return backupJson({'ok': false}, status);
      });
      addTearDown(api.close);
      await expectLater(
        PanelBackupRestoreActions(api).prepare(),
        throwsA(isA<PanelApiException>()),
      );
    });
  }
  for (final field in [
    'version',
    'original_results',
    'actions',
    'max_records',
    'max_record_bytes',
    'automatic_expiry',
  ]) {
    test('invalid restore capability $field refuses writes', () async {
      final payload = restoreCapabilities();
      (payload['capabilities'] as Map)[field] = null;
      final api = recordedBackupApi((_) async => backupJson(payload));
      addTearDown(api.close);
      await expectLater(
        submitRestoreAction(PanelBackupManager(api), 'submit'),
        throwsA(isA<PanelApiException>()),
      );
    });
  }
  test('genuine capability 404 selects old protocol', () async {
    final api = recordedBackupApi((_) async => backupJson({'ok': false}, 404));
    addTearDown(api.close);
    expect(await PanelBackupRestoreActions(api).prepare(), false);
  });

  test(
    'current restored state cannot establish or overwrite original submission result',
    () async {
      final api = recordedBackupApi((request) async {
        if (request.url.path.endsWith('/restore-action-capabilities')) {
          return backupJson(restoreCapabilities());
        }
        if (request.method == 'POST') throw http.ClientException('lost');
        if (request.url.path.contains('/restore-action-requests/')) {
          return backupJson({
            'ok': true,
            'receipt': restoreOriginal(
              state: 'unknown',
              status: 'unknown',
              code: 'interrupted',
            ),
          });
        }
        return backupJson(currentRestorePayload());
      });
      addTearDown(api.close);
      final manager = PanelBackupManager(api);
      await expectLater(
        submitRestoreAction(manager, 'submit'),
        throwsA(isA<PanelApiException>()),
      );
      final operation = manager.recovery.find(requestId)!;
      expect((await manager.fetchRestore(requestId)).committed, true);
      expect(operation.status, isNull);
      expect(operation.canReview, false);
      await manager.restoreOriginalResult(operation);
      expect(
        (await manager.currentRestore(
          requestId,
          expectedInstallation: installationId,
        )).committed,
        true,
      );
      expect(operation.status, 'unknown');
      expect(operation.canReview, false);
    },
  );
}
