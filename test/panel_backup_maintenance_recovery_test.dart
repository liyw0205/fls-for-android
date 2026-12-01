import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_backup_maintenance_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show requestId;
import 'panel_backup_action_recovery_test.dart';

const maintenanceTarget = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const maintenanceOperation = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const maintenanceActions = [
  'cleanup_dependencies',
  'recover_directories',
  'finalize_directories',
  'acknowledge_archive',
];

Map<String, Object?> maintenanceCapabilities() => {
  'ok': true,
  'capabilities': <String, Object?>{
    'version': 1,
    'original_results': true,
    'actions': maintenanceActions,
    'max_records': 4096,
    'max_record_bytes': 16384,
    'automatic_expiry': false,
  },
};

Map<String, Object?> maintenanceOriginal({
  String id = requestId,
  String action = 'recover_directories',
}) => {
  'request_id': id,
  'kind': 'backup_maintenance',
  'action': action,
  'state': 'recorded',
  'status': action == 'cleanup_dependencies' ? 'accepted' : 'completed',
  'restore_id': action == 'acknowledge_archive' ? null : maintenanceTarget,
  'operation_id': action == 'cleanup_dependencies'
      ? maintenanceOperation
      : null,
  'event_id': action == 'acknowledge_archive' ? maintenanceTarget : null,
  'code': switch (action) {
    'cleanup_dependencies' => 'dependency_maintenance_requested',
    'recover_directories' => 'directories_rolled_back',
    'finalize_directories' => 'directory_evidence_finalized',
    _ => 'archive_maintenance_acknowledged',
  },
};

Future<PanelBackupMaintenanceReceipt> submitMaintenance(
  PanelBackupManager manager,
  String action, {
  void Function()? beforeDispatch,
  void Function()? onDispatch,
}) => manager.maintenanceActions.submit(
  requestId: requestId,
  action: action,
  restoreId: action == 'acknowledge_archive' ? null : maintenanceTarget,
  operationId: action == 'cleanup_dependencies' ? maintenanceOperation : null,
  eventId: action == 'acknowledge_archive' ? maintenanceTarget : null,
  version: action == 'acknowledge_archive' ? null : 'e' * 64,
  beforeDispatch: beforeDispatch,
  onDispatch: onDispatch,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'only actual missing capability or missing phone store is legacy',
    () async {
      var reads = 0;
      final api = recordedBackupApi((request) async {
        reads++;
        expect(request.method, 'GET');
        return backupJson({'ok': false}, 404);
      });
      addTearDown(api.close);
      expect(await PanelBackupManager(api).maintenanceActions.prepare(), false);
      expect(reads, 1);
      final noStore = recordedBackupApi((_) async {
        throw StateError('No store must not probe a new protocol');
      }, store: null);
      addTearDown(noStore.close);
      expect(
        await PanelBackupManager(noStore).maintenanceActions.prepare(),
        false,
      );
    },
  );
  for (final action in maintenanceActions) {
    test('$action accepts only its exact targets and effect evidence', () {
      final row = maintenanceOriginal(action: action);
      expect(
        PanelBackupMaintenanceReceipt.fromJson(row, requestId).action,
        action,
      );
      for (final changed in <Map<String, Object?>>[
        {'request_id': maintenanceTarget},
        {'kind': 'backup_followup'},
        {'action': 'submit'},
        {'restore_id': requestId},
        {'operation_id': requestId},
        {'event_id': requestId},
        {'status': 'succeeded'},
        {'code': 'dependency_resources_cleaned'},
        {'state': 'prepared'},
        {'filename': 'private.zip'},
        {'state': 'unknown'},
      ]) {
        expect(
          () => PanelBackupMaintenanceReceipt.fromJson({
            ...row,
            ...changed,
          }, requestId),
          throwsFormatException,
          reason: '$changed',
        );
      }
      for (final (state, code) in [
        ('unknown', 'interrupted'),
        ('recorded', 'legacy_result_unavailable'),
      ]) {
        expect(
          PanelBackupMaintenanceReceipt.fromJson({
            ...row,
            'state': state,
            'status': 'unknown',
            'code': code,
          }, requestId).status,
          'unknown',
        );
      }
    });

    test('$action persists five identities before a single bound POST', () async {
      var posts = 0;
      final api = recordedBackupApi((request) async {
        if (request.url.path.endsWith('/maintenance-action-capabilities')) {
          return backupJson(maintenanceCapabilities());
        }
        expect(request.method, 'POST');
        final saved = (await const SharedPanelActionStore().load(
          'https://fls.example/panel',
        )).single;
        expect(saved.kind, 'backup_maintenance');
        expect(saved.toJson().length, 5);
        final body = jsonDecode(request.body) as Map;
        expect(body, {
          'request_id': requestId,
          'record_result': true,
          if (action != 'acknowledge_archive') ...{
            'confirm': true,
            'version': 'e' * 64,
          },
        });
        expect(
          request.url.path,
          '/panel/api/backup/native/${switch (action) {
            'cleanup_dependencies' => 'dependency-maintenance/$maintenanceTarget/$maintenanceOperation/cleanup',
            'recover_directories' => 'directory-maintenance/$maintenanceTarget/recover',
            'finalize_directories' => 'directory-maintenance/$maintenanceTarget/finalize',
            _ => 'restore-maintenance/$maintenanceTarget/ack',
          }}',
        );
        posts++;
        return backupJson({
          'ok': true,
          'receipt': maintenanceOriginal(action: action),
        }, action == 'cleanup_dependencies' ? 202 : 200);
      });
      addTearDown(api.close);
      final manager = PanelBackupManager(api);
      expect((await submitMaintenance(manager, action)).action, action);
      await expectLater(
        submitMaintenance(PanelBackupManager(api), action),
        throwsA(isA<PanelApiException>()),
      );
      expect(posts, 1);
    });

    test(
      '$action lost response reconstructs only the original result',
      () async {
        var posts = 0;
        var reads = 0;
        final api = recordedBackupApi((request) async {
          if (request.url.path.endsWith('/maintenance-action-capabilities')) {
            return backupJson(maintenanceCapabilities());
          }
          if (request.method == 'POST') {
            posts++;
            throw http.ClientException('lost after dispatch');
          }
          expect(
            request.url.path,
            '/panel/api/backup/native/maintenance-action-requests/$requestId',
          );
          reads++;
          return backupJson({
            'ok': true,
            'receipt': maintenanceOriginal(action: action),
          });
        });
        addTearDown(api.close);
        await expectLater(
          submitMaintenance(PanelBackupManager(api), action),
          throwsA(isA<PanelApiException>()),
        );
        expect(reads, 0);
        final saved = (await const SharedPanelActionStore().load(
          api.panelId,
        )).single;
        final original = await PanelActionRecoveryManager(
          api,
          const SharedPanelActionStore(),
        ).query(saved);
        expect(original.backupMaintenance!.action, action);
        expect(
          (await PanelBackupManager(
            api,
          ).maintenanceActions.original(requestId)).action,
          action,
        );
        expect(reads, 2);
        expect(posts, 1);
      },
    );

    test('$action capabilities errors never use a legacy POST', () async {
      for (final status in [401, 403, 503, 200]) {
        var posts = 0;
        final api = recordedBackupApi((request) async {
          if (request.method == 'POST') posts++;
          return backupJson({'ok': status == 200, 'capabilities': {}}, status);
        });
        addTearDown(api.close);
        await expectLater(
          submitMaintenance(PanelBackupManager(api), action),
          throwsA(isA<PanelApiException>()),
        );
        expect(posts, 0);
        expect(await const SharedPanelActionStore().load(api.panelId), isEmpty);
      }
    });

    for (final boundary in ['guard', 'background', 'manager', 'session']) {
      test(
        '$action $boundary during capability query prevents persistence and dispatch',
        () async {
          final pending = Completer<http.Response>();
          var posts = 0;
          var changed = false;
          final api = recordedBackupApi((request) async {
            if (request.method == 'POST') posts++;
            return pending.future;
          });
          addTearDown(api.close);
          final manager = PanelBackupManager(api);
          final operation = submitMaintenance(
            manager,
            action,
            beforeDispatch: () {
              if (boundary == 'guard' && changed) {
                throw const PanelApiException('covered');
              }
            },
          );
          final assertion = expectLater(
            operation,
            throwsA(isA<PanelApiException>()),
          );
          await Future<void>.delayed(Duration.zero);
          changed = true;
          if (boundary == 'background') api.setMutationDispatchEnabled(false);
          if (boundary == 'manager') manager.recovery.invalidateObservations();
          if (boundary == 'session') await api.logout();
          pending.complete(backupJson(maintenanceCapabilities()));
          await assertion;
          expect(posts, 0);
          expect(
            await const SharedPanelActionStore().load(api.panelId),
            isEmpty,
          );
        },
      );
    }
  }
}
