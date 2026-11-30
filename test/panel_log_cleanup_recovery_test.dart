import 'dart:convert';

import 'package:fls_for_android/models/panel_log_cleanup.dart';
import 'package:fls_for_android/models/panel_log_cleanup_receipt.dart';
import 'package:fls_for_android/models/panel_records.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_log_cleanup_actions.dart';
import 'package:fls_for_android/services/panel_log_cleanup_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_log_cleanup_fixtures.dart';
import 'panel_test_http.dart';

Map<String, Object?> logOriginal({
  String id = requestId,
  String action = 'delete',
  String state = 'recorded',
  String status = 'unknown',
  String code = 'deletion_unknown',
  String? cleanupId = requestId,
  Map<String, Object?>? counts = const {
    'deleted': 1,
    'missing': 0,
    'busy': 0,
    'conflict': 0,
    'failed': 0,
    'unknown': 1,
  },
}) => {
  'request_id': id,
  'kind': 'log_cleanup',
  'action': action,
  'state': state,
  'status': status,
  'code': code,
  'cleanup_id': cleanupId,
  'counts': counts,
};

Map<String, Object?> logActionCapabilities() => {
  'ok': true,
  'capabilities': {
    'version': 1,
    'original_results': true,
    'actions': ['delete', 'reconcile'],
    'max_records': 4096,
    'max_record_bytes': 16384,
    'max_items': 200,
    'automatic_expiry': false,
  },
};

PanelApiClient recordedCleanupApi(
  Future<http.Response> Function(http.Request) handler, {
  PanelActionStore store = const SharedPanelActionStore(),
}) => PanelApiClient(
  baseUrl: 'https://fls.example',
  actionStore: store,
  credentials: const PanelSessionCredentials(
    cookie: 'fls_native_session=cleanup',
    csrfToken: 'cleanup-csrf',
  ),
  client: panelMockClient((request) async {
    if (request.url.path.endsWith('/installation')) {
      return installationResponse();
    }
    return handler(request);
  }),
);

PanelLogCleanupManager recordedCleanupManager(PanelApiClient api) =>
    PanelLogCleanupManager(
      api,
      panelId: api.panelId,
      panelLabel: '测试面板',
      recovery: PanelLogCleanupRecovery(api.panelId),
    );

const logSelection = [
  PanelLogFile(
    filename: 'worker0.log',
    group: 'Workers',
    sizeBytes: 12,
    modifiedAt: 'now',
    version: 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd',
  ),
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'strict anonymous original result schema preserves prepared uncertainty',
    () {
      final receipt = PanelLogCleanupReceipt.fromJson(logOriginal(), requestId);
      expect(receipt.status, 'unknown');
      final prepared = PanelLogCleanupReceipt.fromJson(
        logOriginal(
          state: 'unknown',
          code: 'interrupted',
          counts: const {
            'deleted': 2,
            'missing': 0,
            'busy': 0,
            'conflict': 0,
            'failed': 0,
            'unknown': 0,
          },
        ),
        requestId,
      );
      expect(prepared.status, 'unknown');
      expect(prepared.state, 'unknown');
      expect(
        PanelLogCleanupReceipt.fromJson(
          logOriginal(
            state: 'unknown',
            code: 'interrupted',
            cleanupId: null,
            counts: null,
          ),
          requestId,
        ).counts,
        isNull,
      );
      expect(() => receipt.counts!['deleted'] = 2, throwsUnsupportedError);
      final observation = PanelLogCleanupReceipt.fromJson(
        logOriginal(
          action: 'reconcile',
          cleanupId: 'a' * 32,
          code: 'observation_finished',
          status: 'completed',
          counts: const {
            'missing': 1,
            'conflict': 0,
            'unknown': 0,
            'skipped': 1,
          },
        ),
        requestId,
      );
      expect(observation.action, 'reconcile');
    },
  );

  final invalid = <String, Map<String, Object?>>{
    'extra sensitive fields': {...logOriginal(), 'filename': 'private.log'},
    'wrong request': {...logOriginal(), 'request_id': 'a' * 32},
    'wrong kind': {...logOriginal(), 'kind': 'environment'},
    'wrong action': {...logOriginal(), 'action': 'unlink'},
    'wrong cleanup binding': {...logOriginal(), 'cleanup_id': 'a' * 32},
    'null binding with counts': {...logOriginal(), 'cleanup_id': null},
    'contradictory status': {...logOriginal(), 'status': 'completed'},
    'prepared completed': {
      ...logOriginal(),
      'state': 'unknown',
      'status': 'completed',
    },
    'invalid rejection': {
      ...logOriginal(),
      'status': 'rejected',
      'code': 'anything',
      'counts': null,
    },
    'empty counts': {...logOriginal(), 'counts': <String, Object?>{}},
    'bool counts': {
      ...logOriginal(),
      'counts': {
        'deleted': true,
        'missing': 0,
        'busy': 0,
        'conflict': 0,
        'failed': 0,
        'unknown': 1,
      },
    },
    'negative counts': {
      ...logOriginal(),
      'counts': {
        'deleted': -1,
        'missing': 0,
        'busy': 0,
        'conflict': 0,
        'failed': 0,
        'unknown': 1,
      },
    },
    'overflow counts': {
      ...logOriginal(),
      'counts': {
        'deleted': 200,
        'missing': 0,
        'busy': 0,
        'conflict': 0,
        'failed': 0,
        'unknown': 1,
      },
    },
    'unknown without unknown items': {
      ...logOriginal(),
      'counts': {
        'deleted': 2,
        'missing': 0,
        'busy': 0,
        'conflict': 0,
        'failed': 0,
        'unknown': 0,
      },
    },
  };
  for (final entry in invalid.entries) {
    test('rejects ${entry.key}', () {
      expect(
        () => PanelLogCleanupReceipt.fromJson(entry.value, requestId),
        throwsFormatException,
      );
    });
  }

  test(
    'delete persists five identity fields before dispatch and restart only queries original',
    () async {
      const store = SharedPanelActionStore();
      var submits = 0;
      String? id;
      final calls = <String>[];
      final api = recordedCleanupApi((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.url.path.endsWith('/action-capabilities')) {
          return cleanupJson(logActionCapabilities());
        }
        if (request.url.path.endsWith('/capabilities')) {
          return cleanupJson(cleanupCapabilities());
        }
        if (request.url.path.endsWith('/preview')) {
          return cleanupJson(cleanupPreview(count: 1));
        }
        if (request.method == 'POST') {
          submits++;
          final body = jsonDecode(request.body) as Map;
          id = body['request_id'] as String;
          expect(body.keys.toSet(), {
            'request_id',
            'preview_id',
            'digest',
            'record_result',
          });
          expect(body['record_result'], true);
          expect(request.headers['x-fls-installation'], installationId);
          expect(request.headers['x-csrf-token'], 'cleanup-csrf');
          final record = (await store.load(apiPanel)).single;
          expect(record.requestId, id);
          expect(record.kind, 'log_cleanup');
          expect(record.toJson().keys.toSet(), {
            'panel_id',
            'installation_id',
            'kind',
            'request_id',
            'created_at',
          });
          throw http.ClientException('lost reply');
        }
        expect(request.url.path, '$cleanupPath/action-requests/$id');
        expect(request.url.query, isEmpty);
        return cleanupJson({
          'ok': true,
          'receipt': logOriginal(id: id!, cleanupId: id),
        });
      });
      addTearDown(api.close);
      final manager = recordedCleanupManager(api);
      final operation = manager.prepare(
        await manager.preview(files: logSelection),
      );
      await expectLater(
        manager.submit(operation),
        throwsA(isA<PanelApiException>()),
      );
      expect(manager.releaseUnsent(operation), isFalse);
      final renewed = PanelLogCleanupManager(
        api,
        panelId: api.panelId,
        panelLabel: '重新连接',
        recovery: manager.recovery,
      );
      expect(renewed.releaseUnsent(operation), isFalse);
      expect(renewed.recovery.operations.single, same(operation));
      expect(operation.usesReceipts, isTrue);
      expect(operation.result, isNull);
      calls.clear();
      final record = (await const SharedPanelActionStore().load(
        apiPanel,
      )).single;
      final restored = await PanelActionRecoveryManager(
        api,
        store,
      ).query(record);
      expect(restored.logCleanup!.status, 'unknown');
      expect(calls, ['GET $cleanupPath/action-requests/$id']);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(SharedPanelActionStore.storageKey)!;
      for (final secret in [
        'worker0',
        'Workers',
        'preview',
        'digest',
        'cookie',
        'csrf',
      ]) {
        expect(raw, isNot(contains(secret)));
      }
      await expectLater(manager.submit(operation), throwsStateError);
      expect(submits, 1);
    },
  );

  test(
    'independent reconcile persists new identity and lost reply cannot be replayed',
    () async {
      var writes = 0;
      final newId = 'b' * 32;
      final api = recordedCleanupApi((request) async {
        if (request.url.path.endsWith('/action-capabilities')) {
          return cleanupJson(logActionCapabilities());
        }
        if (request.method == 'POST') {
          writes++;
          expect(
            request.url.path,
            '$cleanupPath/requests/$requestId/reconcile',
          );
          expect(jsonDecode(request.body), {
            'request_id': newId,
            'record_result': true,
          });
          expect(
            (await const SharedPanelActionStore().load(
              apiPanel,
            )).single.requestId,
            newId,
          );
          throw http.ClientException('lost observation');
        }
        expect(request.url.path, '$cleanupPath/action-requests/$newId');
        return cleanupJson({
          'ok': true,
          'receipt': logOriginal(
            id: newId,
            action: 'reconcile',
            cleanupId: requestId,
            code: 'observation_unknown',
            counts: const {
              'missing': 0,
              'conflict': 0,
              'unknown': 1,
              'skipped': 1,
            },
          ),
        });
      });
      addTearDown(api.close);
      final actions = PanelLogCleanupActions(api);
      await expectLater(
        actions.reconcile(
          requestId,
          newId,
          expectedInstallation: installationId,
        ),
        throwsA(isA<PanelApiException>()),
      );
      await expectLater(
        actions.reconcile(
          requestId,
          newId,
          expectedInstallation: installationId,
        ),
        throwsStateError,
      );
      expect(
        (await PanelLogCleanupActions(api).original(newId)).action,
        'reconcile',
      );
      expect(writes, 1);
    },
  );

  for (final status in [401, 403, 503, 200]) {
    test(
      'capability failure $status prevents deletion and permits fresh preview use',
      () async {
        var deletes = 0;
        final api = recordedCleanupApi((request) async {
          if (request.url.path.endsWith('/action-capabilities')) {
            return cleanupJson({'ok': false}, status);
          }
          if (request.url.path.endsWith('/capabilities')) {
            return cleanupJson(cleanupCapabilities());
          }
          if (request.url.path.endsWith('/preview')) {
            return cleanupJson(cleanupPreview(count: 1));
          }
          deletes++;
          throw StateError('must not delete');
        });
        addTearDown(api.close);
        final manager = recordedCleanupManager(api);
        final preview = await manager.preview(files: logSelection);
        final operation = manager.prepare(preview);
        await expectLater(
          manager.submit(operation),
          throwsA(isA<PanelApiException>()),
        );
        expect(manager.releaseUnsent(operation), isTrue);
        expect(manager.prepare(preview).requestId, isNot(operation.requestId));
        expect(deletes, 0);
      },
    );
  }

  test(
    'capability 404 alone falls back to existing session protocol',
    () async {
      var writes = 0;
      final preview = cleanupPreview(count: 1);
      final api = recordedCleanupApi((request) async {
        if (request.url.path.endsWith('/action-capabilities')) {
          return cleanupJson({'ok': false}, 404);
        }
        if (request.url.path.endsWith('/capabilities')) {
          return cleanupJson(cleanupCapabilities());
        }
        if (request.url.path.endsWith('/preview')) return cleanupJson(preview);
        writes++;
        final body = jsonDecode(request.body) as Map;
        expect(body.containsKey('record_result'), false);
        return cleanupJson(
          cleanupResult(
            preview,
            body['request_id'] as String,
            statuses: ['deleted'],
          ),
        );
      });
      addTearDown(api.close);
      final manager = recordedCleanupManager(api);
      final operation = manager.prepare(
        await manager.preview(files: logSelection),
      );
      await manager.submit(operation);
      expect(operation.usesReceipts, isFalse);
      expect(operation.result!.counts['deleted'], 1);
      expect(await const SharedPanelActionStore().load(apiPanel), isEmpty);
      expect(writes, 1);
    },
  );

  test(
    'storage failure sends no deletion and releases only unsent session identity',
    () async {
      var writes = 0;
      final api = recordedCleanupApi((request) async {
        if (request.url.path.endsWith('/action-capabilities')) {
          return cleanupJson(logActionCapabilities());
        }
        if (request.url.path.endsWith('/capabilities')) {
          return cleanupJson(cleanupCapabilities());
        }
        if (request.url.path.endsWith('/preview')) {
          return cleanupJson(cleanupPreview(count: 1));
        }
        writes++;
        throw StateError('must not delete');
      }, store: BrokenLogStore());
      addTearDown(api.close);
      final manager = recordedCleanupManager(api);
      final operation = manager.prepare(
        await manager.preview(files: logSelection),
      );
      await expectLater(
        manager.submit(operation),
        throwsA(isA<PanelApiException>()),
      );
      expect(manager.releaseUnsent(operation), isTrue);
      expect(writes, 0);
    },
  );

  test(
    'current record validates independently without inventing a preview',
    () {
      final result = PanelLogCleanupResult.fromJson(
        cleanupResult(cleanupPreview(), requestId),
        requestId: requestId,
      );
      expect(result.items.length, 2);
      final malformed = cleanupResult(cleanupPreview(), requestId);
      (malformed['request'] as Map)['digest'] = 'invalid';
      expect(
        () => PanelLogCleanupResult.fromJson(malformed, requestId: requestId),
        throwsFormatException,
      );
    },
  );
}

const apiPanel = 'https://fls.example';

class BrokenLogStore implements PanelActionStore {
  @override
  Future<bool> add(PanelActionRecord record) async =>
      throw StateError('disk full');
  @override
  Future<List<PanelActionRecord>> load(String panelId) async => [];
  @override
  Future<void> remove(PanelActionRecord record) async {}
}
