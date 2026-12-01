import 'dart:convert';

import 'package:fls_for_android/models/panel_backup_followup_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationResponse, requestId;
import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_restore_recovery_test.dart' show restoreTarget;
import 'panel_test_http.dart';

const followupActions = [
  'reload_scheduler',
  'install_dependencies',
  'cleanup_dependencies',
];
const dependencyTarget = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

Map<String, Object?> followupCapabilities() => {
  'ok': true,
  'capabilities': <String, Object?>{
    'version': 1,
    'original_results': true,
    'actions': followupActions,
    'max_records': 4096,
    'max_record_bytes': 16384,
    'automatic_expiry': false,
  },
};

Map<String, Object?> followupOriginal({
  String id = requestId,
  String action = 'reload_scheduler',
  String restoreId = restoreTarget,
  String? operationId,
  String state = 'recorded',
  String? status,
  String? code,
}) => {
  'request_id': id,
  'kind': 'backup_followup',
  'action': action,
  'state': state,
  'status':
      status ?? (action == 'install_dependencies' ? 'accepted' : 'completed'),
  'restore_id': restoreId,
  'operation_id':
      operationId ?? (action == 'cleanup_dependencies' ? dependencyTarget : id),
  'code':
      code ??
      switch (action) {
        'reload_scheduler' => 'scheduler_reloaded',
        'install_dependencies' => 'dependency_submitted',
        _ => 'dependency_resources_cleaned',
      },
};

Future<PanelBackupFollowupReceipt> submitFollowup(
  PanelBackupManager manager,
  String action, {
  void Function()? beforeDispatch,
}) => manager.restoreFollowupRecorded(
  requestId: requestId,
  restoreId: restoreTarget,
  action: action,
  operationId: action == 'cleanup_dependencies' ? dependencyTarget : requestId,
  beforeDispatch: beforeDispatch,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in followupActions) {
    test('$action rejects wrong targets, protocols and invented success', () {
      final row = followupOriginal(action: action);
      final receipt = PanelBackupFollowupReceipt.fromJson(row, requestId);
      expect(receipt.action, action);
      for (final mutation in [
        {'request_id': restoreTarget},
        {'kind': 'backup_restore'},
        {'action': 'submit'},
        {'restore_id': requestId},
        {
          'operation_id': action == 'cleanup_dependencies'
              ? requestId
              : dependencyTarget,
        },
        {'status': 'succeeded'},
        {'state': 'prepared'},
        {'code': 'directories_rolled_back'},
        {'filename': 'private.zip'},
        {'state': 'unknown'},
      ]) {
        expect(
          () => PanelBackupFollowupReceipt.fromJson({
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
          PanelBackupFollowupReceipt.fromJson({
            ...row,
            'state': state,
            'status': 'unknown',
            'code': code,
          }, requestId).status,
          'unknown',
        );
      }
    });

    test(
      '$action saves five fields before one POST and binds both targets',
      () async {
        var posts = 0;
        final api = recordedBackupApi((request) async {
          if (request.url.path.endsWith('/followup-action-capabilities')) {
            return backupJson(followupCapabilities());
          }
          expect(request.method, 'POST');
          posts++;
          final saved = (await const SharedPanelActionStore().load(
            'https://fls.example/panel',
          )).single;
          expect(saved.kind, 'backup_followup');
          expect(saved.toJson().length, 5);
          final body = jsonDecode(request.body) as Map;
          expect(body['record_result'], true);
          expect(body['request_id'], requestId);
          expect(
            body['operation_id'],
            action == 'cleanup_dependencies' ? dependencyTarget : requestId,
          );
          expect(
            request.url.path,
            '/panel/api/backup/native/restores/$restoreTarget/${switch (action) {
              'reload_scheduler' => 'scheduler-reload',
              'install_dependencies' => 'dependencies',
              _ => 'dependencies/cleanup',
            }}',
          );
          return backupJson({
            'ok': true,
            'receipt': followupOriginal(action: action),
          });
        });
        addTearDown(api.close);
        final manager = PanelBackupManager(api);
        final receipt = await submitFollowup(manager, action);
        final operation = manager.recovery.find(requestId)!;
        expect(operation.followupOriginal, same(receipt));
        expect(operation.canReview, true);
        expect(posts, 1);
        await expectLater(submitFollowup(manager, action), throwsStateError);
        expect(posts, 1);
      },
    );

    test(
      '$action lost reply survives manager replacement without current GET or replay',
      () async {
        var posts = 0;
        var reads = 0;
        final api = recordedBackupApi((request) async {
          if (request.url.path.endsWith('/followup-action-capabilities')) {
            return backupJson(followupCapabilities());
          }
          if (request.method == 'POST') {
            posts++;
            throw http.ClientException('lost after dispatch');
          }
          expect(
            request.url.path,
            '/panel/api/backup/native/followup-action-requests/$requestId',
          );
          reads++;
          return backupJson({
            'ok': true,
            'receipt': followupOriginal(action: action),
          });
        });
        addTearDown(api.close);
        final first = PanelBackupManager(api);
        await expectLater(
          submitFollowup(first, action),
          throwsA(isA<Exception>()),
        );
        expect(first.recovery.find(requestId)!.dispatchAttempted, true);
        expect(first.recovery.find(requestId)!.followupOriginal, isNull);
        expect(reads, 0);
        final saved = (await const SharedPanelActionStore().load(
          api.panelId,
        )).single;
        final recovered = await PanelActionRecoveryManager(
          api,
          const SharedPanelActionStore(),
        ).query(saved);
        expect(recovered.backupFollowup!.action, action);
        expect(reads, 1);
        expect(
          await first.queryOperation(first.recovery.find(requestId)!),
          isA<PanelBackupFollowupReceipt>(),
        );
        expect(reads, 2);
        await expectLater(
          submitFollowup(PanelBackupManager(api), action),
          throwsA(isA<Exception>()),
        );
        expect(posts, 1);
      },
    );

    test(
      '$action missing store, malformed capability and dispatch guard refuse POST',
      () async {
        for (final boundary in ['store', 'capability', 'guard']) {
          var posts = 0;
          var invalidated = false;
          final api = recordedBackupApi(
            (request) async {
              if (request.method == 'POST') posts++;
              invalidated = true;
              return backupJson(
                boundary == 'capability'
                    ? {'ok': true, 'capabilities': {}}
                    : followupCapabilities(),
              );
            },
            store: boundary == 'store' ? null : const SharedPanelActionStore(),
          );
          addTearDown(api.close);
          final manager = PanelBackupManager(api);
          await expectLater(
            submitFollowup(
              manager,
              action,
              beforeDispatch: () {
                if (boundary == 'guard' && invalidated) {
                  throw StateError('covered');
                }
              },
            ),
            throwsA(
              boundary == 'guard'
                  ? isA<StateError>()
                  : isA<PanelApiException>(),
            ),
          );
          expect(posts, 0);
          expect(manager.recovery.find(requestId), isNull);
        }
      },
    );

    for (final boundary in [
      'broken-store',
      'pending-store',
      'missing-installation',
    ]) {
      test('$action $boundary refuses untracked or stale dispatch', () async {
        final store = DeferredBackupStore(fail: boundary == 'broken-store');
        var posts = 0;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example/panel',
          actionStore: store,
          client: panelMockClient((request) async {
            if (request.method == 'POST') posts++;
            if (request.url.path.endsWith('/installation')) {
              return boundary == 'missing-installation'
                  ? backupJson({'ok': false}, 404)
                  : installationResponse();
            }
            return backupJson(followupCapabilities());
          }),
        );
        addTearDown(api.close);
        final manager = PanelBackupManager(api);
        final assertion = expectLater(
          submitFollowup(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        if (boundary == 'pending-store') {
          await store.started.future;
          manager.recovery.invalidateObservations();
          store.release.complete();
        }
        await assertion;
        expect(posts, 0);
        expect(manager.recovery.operations, isEmpty);
      });
    }

    test('$action direct recorded POST cannot bypass absent store', () async {
      var calls = 0;
      final api = recordedBackupApi((_) async {
        calls++;
        return backupJson({'ok': false});
      }, store: null);
      addTearDown(api.close);
      final endpoint = switch (action) {
        'reload_scheduler' => 'scheduler-reload',
        'install_dependencies' => 'dependencies',
        _ => 'dependencies/cleanup',
      };
      await expectLater(
        api.postJson('/api/backup/native/restores/$restoreTarget/$endpoint', {
          'request_id': requestId,
          'record_result': true,
        }),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls, 0);
    });

    test(
      '$action refuses another restore in otherwise valid response',
      () async {
        var posts = 0;
        final api = recordedBackupApi((request) async {
          if (request.url.path.endsWith('/followup-action-capabilities')) {
            return backupJson(followupCapabilities());
          }
          expect(request.method, 'POST');
          posts++;
          return backupJson({
            'ok': true,
            'receipt': followupOriginal(
              action: action,
              restoreId: 'cccccccccccccccccccccccccccccccc',
            ),
          });
        });
        addTearDown(api.close);
        final manager = PanelBackupManager(api);
        await expectLater(
          submitFollowup(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        final operation = manager.recovery.find(requestId)!;
        expect(operation.dispatchAttempted, true);
        expect(operation.followupOriginal, isNull);
        expect(operation.canReview, false);
        expect(posts, 1);
      },
    );
  }

  for (final status in [401, 403, 503]) {
    test('followup capability $status never selects legacy', () async {
      var posts = 0;
      final api = recordedBackupApi((request) async {
        if (request.method == 'POST') posts++;
        return backupJson({'ok': false}, status);
      });
      addTearDown(api.close);
      await expectLater(
        submitFollowup(PanelBackupManager(api), 'reload_scheduler'),
        throwsA(isA<PanelApiException>()),
      );
      expect(posts, 0);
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
    test('malformed followup capability $field refuses POST', () async {
      var posts = 0;
      final api = recordedBackupApi((request) async {
        if (request.method == 'POST') posts++;
        final payload = followupCapabilities();
        (payload['capabilities'] as Map<String, Object?>)[field] = null;
        return backupJson(payload);
      });
      addTearDown(api.close);
      await expectLater(
        submitFollowup(PanelBackupManager(api), 'reload_scheduler'),
        throwsA(isA<PanelApiException>()),
      );
      expect(posts, 0);
    });
  }

  test('only genuine capability 404 selects legacy followup', () async {
    final api = recordedBackupApi((request) async {
      expect(request.method, 'GET');
      return backupJson({'ok': false}, 404);
    });
    addTearDown(api.close);
    expect(await PanelBackupManager(api).prepareFollowupAction(), false);
  });

  test('cleanup preserves legacy operation equal to restore ID', () {
    expect(
      PanelBackupFollowupReceipt.fromJson(
        followupOriginal(
          action: 'cleanup_dependencies',
          operationId: restoreTarget,
        ),
        requestId,
      ).operationId,
      restoreTarget,
    );
  });

  test('accepted cleanup intent never claims resources or install success', () {
    final receipt = PanelBackupFollowupReceipt.fromJson(
      followupOriginal(
        action: 'cleanup_dependencies',
        status: 'accepted',
        code: 'dependency_cleanup_requested',
      ),
      requestId,
    );
    expect(receipt.resultLabel, '依赖清理请求已受理');
    expect(receipt.detailLabel, '资源是否已清理需单独核对；不代表安装成功');
  });
}
