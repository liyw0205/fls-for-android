import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_backup.dart';
import 'package:fls_for_android/models/panel_backup_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_backup_actions.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:fls_for_android/services/panel_backup_recovery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_test_http.dart';

Map<String, Object?> backupOriginal({
  String id = requestId,
  String action = 'create',
  String state = 'recorded',
  String status = 'accepted',
  String code = 'backup_submitted',
  String? jobId = requestId,
}) => {
  'request_id': id,
  'kind': 'backup',
  'action': action,
  'state': state,
  'status': status,
  'job_id': jobId,
  'code': code,
};

Map<String, Object?> backupActionCapabilities() => {
  'ok': true,
  'capabilities': <String, Object?>{
    'version': 1,
    'original_results': true,
    'actions': ['create', 'delete', 'cancel'],
    'max_records': 4096,
    'max_record_bytes': 16384,
    'automatic_expiry': false,
  },
};

PanelApiClient recordedBackupApi(
  Future<http.Response> Function(http.Request) handler, {
  PanelActionStore? store = const SharedPanelActionStore(),
}) => PanelApiClient(
  baseUrl: 'https://fls.example/panel',
  actionStore: store,
  client: panelMockClient((request) async {
    if (request.url.path.endsWith('/installation')) {
      return installationResponse();
    }
    return handler(request);
  }),
);

http.Response backupJson(Object? value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in ['create', 'delete', 'cancel']) {
    test(
      '$action strict result and uncertainty retain their exact meaning',
      () {
        final jobId = action == 'delete'
            ? null
            : action == 'create'
            ? requestId
            : 'legacy-job_1';
        final row = backupOriginal(
          action: action,
          jobId: jobId,
          status: action == 'delete' ? 'completed' : 'accepted',
          code: switch (action) {
            'create' => 'backup_submitted',
            'delete' => 'deleted',
            _ => 'cancel_requested',
          },
        );
        final receipt = PanelBackupReceipt.fromJson(row, requestId);
        expect(receipt.action, action);
        expect(receipt.jobId, jobId);
        for (final (state, code) in [
          ('unknown', 'interrupted'),
          ('recorded', 'legacy_result_unavailable'),
        ]) {
          expect(
            PanelBackupReceipt.fromJson({
              ...row,
              'state': state,
              'status': 'unknown',
              'code': code,
            }, requestId).status,
            'unknown',
          );
        }
        for (final mutation in [
          {'filename': 'private.tar.gz'},
          {'request_id': 'a' * 32},
          {'kind': 'environment'},
          {'action': 'restore'},
          {'state': 'prepared'},
          {'state': 'unknown'},
          {'status': 'succeeded'},
          {'status': 'completed', 'code': 'cancelled'},
          {'job_id': action == 'delete' ? 'a' * 32 : null},
          if (action == 'cancel') {'job_id': requestId},
        ]) {
          expect(
            () => PanelBackupReceipt.fromJson({...row, ...mutation}, requestId),
            throwsFormatException,
            reason: mutation.toString(),
          );
        }
      },
    );
  }

  test('all rejected and failed outcomes are action specific', () {
    for (final (action, status, code) in [
      ('create', 'rejected', 'busy'),
      ('delete', 'failed', 'not_deleted'),
      ('delete', 'rejected', 'not_found'),
      ('delete', 'rejected', 'stale_file'),
      ('cancel', 'rejected', 'not_found'),
      ('cancel', 'rejected', 'not_cancellable'),
    ]) {
      final receipt = PanelBackupReceipt.fromJson(
        backupOriginal(
          action: action,
          status: status,
          code: code,
          jobId: action == 'delete'
              ? null
              : action == 'create'
              ? requestId
              : 'old',
        ),
        requestId,
      );
      expect(receipt.status, status);
      expect(receipt.code, code);
    }
  });

  for (final action in ['create', 'delete', 'cancel']) {
    test('$action admission persists only five identities before POST', () async {
      var posts = 0;
      final api = recordedBackupApi((request) async {
        if (request.url.path.endsWith('/action-capabilities')) {
          return backupJson(backupActionCapabilities());
        }
        expect(request.method, 'POST');
        posts++;
        final records = await const SharedPanelActionStore().load(
          'https://fls.example/panel',
        );
        expect(records.single.kind, 'backup');
        expect(records.single.toJson().length, 5);
        expect(request.headers['X-FLS-Installation'], installationId);
        expect(jsonDecode(request.body)['record_result'], true);
        throw http.ClientException('lost after dispatch');
      });
      final recovery = PanelBackupRecovery(api.panelId);
      final manager = PanelBackupManager(api, recovery: recovery);
      Future<Object> submit(PanelBackupManager target) => switch (action) {
        'create' => target.createRecorded(
          requestId: requestId,
          items: ['data'],
        ),
        'delete' => target.deleteRecorded(
          requestId: requestId,
          file: const PanelBackupFile(
            name: 'private.tar.gz',
            version:
                'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            sizeBytes: 1,
            modifiedAt: '',
          ),
        ),
        _ => target.cancelRecorded(requestId: requestId, jobId: 'legacy-job_1'),
      };
      await expectLater(submit(manager), throwsA(isA<PanelApiException>()));
      final operation = recovery.find(requestId)!;
      expect(operation.dispatchAttempted, true);
      expect(manager.releaseUnsent(operation), false);
      final renewed = PanelBackupManager(api, recovery: recovery);
      await expectLater(submit(renewed), throwsA(isA<StateError>()));
      expect(posts, 1);
      final raw = (await SharedPreferences.getInstance()).getString(
        SharedPanelActionStore.storageKey,
      )!;
      expect(raw, isNot(contains('private.tar.gz')));
      expect(raw, isNot(contains('legacy-job_1')));
      expect(raw, isNot(contains('items')));
      api.close();
    });
  }

  test('reconstructed recovery queries only independent result', () async {
    const store = SharedPanelActionStore();
    await store.add(
      PanelActionRecord(
        panelId: 'https://fls.example/panel',
        installationId: installationId,
        kind: 'backup',
        requestId: requestId,
        createdAt: DateTime.utc(2026, 12, 1),
      ),
    );
    var reads = 0;
    final api = recordedBackupApi((request) async {
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/panel/api/backup/native/action-requests/$requestId',
      );
      reads++;
      return backupJson({'ok': true, 'receipt': backupOriginal()});
    });
    final receipt = await PanelActionRecoveryManager(
      api,
      store,
    ).query((await store.load(api.panelId)).single);
    expect(receipt.backup!.status, 'accepted');
    expect(receipt.backup!.resultLabel, '备份请求已受理');
    expect(reads, 1);
    api.close();
  });

  for (final status in [401, 403, 503]) {
    test('$status capability errors do not fall back or dispatch', () async {
      final api = recordedBackupApi((request) async {
        expect(request.method, 'GET');
        return backupJson({'ok': false}, status);
      });
      await expectLater(
        PanelBackupActions(api).prepare(requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(await const SharedPanelActionStore().load(api.panelId), isEmpty);
      api.close();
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
    test('invalid $field capability blocks POST', () async {
      final payload = backupActionCapabilities();
      (payload['capabilities'] as Map)[field] = null;
      final api = recordedBackupApi((request) async {
        expect(request.method, 'GET');
        return backupJson(payload);
      });
      await expectLater(
        PanelBackupActions(api).prepare(requestId),
        throwsA(isA<PanelApiException>()),
      );
      api.close();
    });
  }

  test('only genuine missing capability uses legacy protocol', () async {
    final api = recordedBackupApi((request) async {
      expect(request.method, 'GET');
      return backupJson({'ok': false}, 404);
    });
    expect(await PanelBackupActions(api).prepare(requestId), false);
    api.close();
  });

  test('lifecycle invalidation during capability wait sends no POST', () async {
    final waiting = Completer<void>();
    final received = Completer<void>();
    final api = recordedBackupApi((request) async {
      expect(request.method, 'GET');
      received.complete();
      await waiting.future;
      return backupJson(backupActionCapabilities());
    });
    final manager = PanelBackupManager(api);
    final pending = manager.createRecorded(
      requestId: requestId,
      items: ['data'],
    );
    final assertion = expectLater(pending, throwsA(isA<PanelApiException>()));
    await received.future;
    manager.recovery.invalidateObservations();
    waiting.complete();
    await assertion;
    expect(await const SharedPanelActionStore().load(api.panelId), isEmpty);
    expect(manager.recovery.operations, isEmpty);
    api.close();
  });

  for (final mode in [
    'broken-store',
    'pending-store',
    'missing-installation',
    'missing-store',
  ]) {
    test('$mode prevents every backup POST', () async {
      final deferred = DeferredBackupStore(fail: mode == 'broken-store');
      var calls = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example/panel',
        actionStore: mode == 'missing-store' ? null : deferred,
        client: panelMockClient((request) async {
          expect(request.method, 'GET');
          calls++;
          if (request.url.path.endsWith('/installation')) {
            return mode == 'missing-installation'
                ? backupJson({'ok': false}, 404)
                : installationResponse();
          }
          return backupJson(backupActionCapabilities());
        }),
      );
      addTearDown(api.close);
      final manager = PanelBackupManager(api);
      if (mode == 'missing-store') {
        await expectLater(
          api.postJson('/api/backup/native/jobs', {
            'record_result': true,
            'request_id': requestId,
            'items': ['scripts'],
          }),
          throwsA(isA<PanelApiException>()),
        );
        expect(calls, 0);
      } else {
        final pending = manager.createRecorded(
          requestId: requestId,
          items: ['scripts'],
        );
        final assertion = expectLater(
          pending,
          throwsA(isA<PanelApiException>()),
        );
        if (mode == 'pending-store') {
          await deferred.started.future;
          manager.recovery.invalidateObservations();
          deferred.release.complete();
        }
        await assertion;
        expect(manager.recovery.operations, isEmpty);
        if (mode == 'pending-store') {
          expect(
            (await const SharedPanelActionStore().load(
              api.panelId,
            )).single.kind,
            'backup',
          );
        }
      }
    });
  }
}

class DeferredBackupStore implements PanelActionStore {
  DeferredBackupStore({required this.fail});
  final bool fail;
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<bool> add(PanelActionRecord record) async {
    if (fail) throw StateError('fixture storage failure');
    started.complete();
    await release.future;
    return const SharedPanelActionStore().add(record);
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) =>
      const SharedPanelActionStore().load(panelId);
  @override
  Future<void> remove(PanelActionRecord record) =>
      const SharedPanelActionStore().remove(record);
}
