import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/models/panel_task_config.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_tasks_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_test_http.dart';

const installationId = '11111111111111111111111111111111';
const requestId = '22222222222222222222222222222222';

PanelActionRecord actionRecord({
  String panel = 'https://fls.example',
  String id = requestId,
  String kind = 'task',
}) => PanelActionRecord(
  panelId: panel,
  installationId: installationId,
  kind: kind,
  requestId: id,
  createdAt: DateTime.utc(2026, 11, 29),
);

http.Response installationResponse([String id = installationId]) =>
    utf8Response(
      jsonEncode({
        'ok': true,
        'installation': {'status': 'ready', 'installation_id': id},
      }),
      200,
    );

http.Response actionReceiptResponse({
  String id = requestId,
  String state = 'recorded',
  String status = 'succeeded',
}) => utf8Response(
  jsonEncode({
    'ok': true,
    'receipt': {
      'request_id': id,
      'kind': 'task',
      'action': 'pin',
      'state': state,
      'saved': state == 'recorded' ? true : null,
      'results': [
        {'target_id': 'task-a', 'status': status},
      ],
    },
  }),
  200,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('idle store does not depend on a previous caller async zone', () async {
    const store = SharedPanelActionStore();
    final microtasks = <void Function()>[];
    var firstFinished = false;
    runZoned(
      () => unawaited(
        store.load('https://fls.example').then((_) {
          firstFinished = true;
        }),
      ),
      zoneSpecification: ZoneSpecification(
        scheduleMicrotask: (self, parent, zone, callback) {
          microtasks.add(() => zone.runGuarded(callback));
        },
      ),
    );
    for (var attempt = 0; attempt < 100; attempt++) {
      while (microtasks.isNotEmpty) {
        microtasks.removeAt(0)();
      }
      if (firstFinished) break;
      await Future<void>.delayed(Duration.zero);
    }
    expect(firstFinished, isTrue);
    expect(microtasks, isEmpty);
    try {
      // The previous zone is no longer being driven, like a disposed widget test.
      expect(
        await store
            .load('https://fls.example')
            .timeout(const Duration(seconds: 1)),
        isEmpty,
      );
      expect(microtasks, isEmpty);
    } finally {
      for (var attempt = 0; attempt < 10; attempt++) {
        while (microtasks.isNotEmpty) {
          microtasks.removeAt(0)();
        }
        await Future<void>.delayed(Duration.zero);
      }
    }
  });

  test(
    'task config survives reconstruction without storing path or content or repeating save',
    () async {
      const store = SharedPanelActionStore();
      final calls = <String>[];
      final client = MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.url.path.endsWith('/installation')) {
          return installationResponse();
        }
        expect(request.headers['x-fls-installation'], installationId);
        if (request.method == 'POST') {
          expect(
            (await store.load('https://fls.example')).single.kind,
            'task_config',
          );
          throw http.ClientException('lost after save');
        }
        expect(request.url.path, '/api/task/config-requests/$requestId');
        return utf8Response(
          jsonEncode({
            'ok': true,
            'receipt': {
              'request_id': requestId,
              'kind': 'task_config',
              'state': 'recorded',
              'saved': true,
              'cleanup_required': true,
              'results': [
                {'target_id': 'task-a', 'status': 'succeeded'},
              ],
            },
          }),
          200,
        );
      });
      final first = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: client,
      );
      final file = PanelTaskConfigSnapshot(
        taskId: 'task-a',
        path: 'conf/private.yml',
        content: '',
        revision: 'a' * 64,
        exists: true,
        maxBytes: 1024,
      );
      await expectLater(
        PanelTasksManager(first).saveTaskConfig(
          file,
          content: 'private-password',
          requestId: requestId,
        ),
        throwsA(isA<PanelApiException>()),
      );
      first.close();
      final second = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: client,
      );
      addTearDown(second.close);
      final manager = PanelActionRecoveryManager(second, store);
      final records = await manager.load();
      final receipt = await manager.query(records.single);
      expect(receipt.saved, isTrue);
      expect(receipt.cleanupRequired, isTrue);
      expect(receipt.results.single.targetId, 'task-a');
      expect(calls.where((call) => call.startsWith('POST')), hasLength(1));
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(SharedPanelActionStore.storageKey)!;
      for (final secret in ['private', 'task-a', 'content', 'conf/']) {
        expect(raw, isNot(contains(secret)));
      }
      await expectLater(
        PanelTasksManager(
          second,
        ).saveTaskConfig(file, content: 'different', requestId: requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls.where((call) => call.startsWith('POST')), hasLength(1));
    },
  );

  test(
    'task config receipt rejects inconsistent saved state and cleanup type',
    () {
      final record = actionRecord(kind: 'task_config');
      final valid = <String, dynamic>{
        'request_id': requestId,
        'kind': 'task_config',
        'state': 'recorded',
        'saved': true,
        'cleanup_required': false,
        'results': [
          {'target_id': 'task-a', 'status': 'succeeded'},
        ],
      };
      for (final invalid in [
        {...valid, 'saved': null},
        {...valid, 'state': 'unknown'},
        {...valid, 'saved': false},
        {...valid, 'cleanup_required': 'yes'},
        {
          ...valid,
          'results': [
            {'target_id': 'task-a', 'status': 'succeeded'},
            {'target_id': 'task-b', 'status': 'failed'},
          ],
        },
      ]) {
        expect(
          () => PanelActionReceipt.fromJson({
            'ok': true,
            'receipt': invalid,
          }, record),
          throwsFormatException,
        );
      }
      expect(
        PanelActionReceipt.fromJson({
          'ok': true,
          'receipt': {
            ...valid,
            'state': 'unknown',
            'saved': null,
            'results': [
              {'target_id': 'task-a', 'status': 'unknown'},
            ],
          },
        }, record).state,
        'unknown',
      );
    },
  );

  test(
    'stores only recovery identity before every task and collection POST',
    () async {
      const store = SharedPanelActionStore();
      var posts = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example/',
        actionStore: store,
        client: MockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          expect(request.method, 'POST');
          final records = await store.load('https://fls.example');
          expect(records, hasLength(posts + 1));
          expect(request.headers['x-fls-installation'], installationId);
          expect(request.followRedirects, isFalse);
          posts++;
          return utf8Response('{"ok":true}', 200);
        }),
      );
      addTearDown(api.close);
      for (final (index, path) in [
        '/api/task/bulk-action',
        '/api/collection/save',
        '/api/collection/delete/c1',
        '/api/collection/add-task/c1',
      ].indexed) {
        await api.postJson(path, {
          'request_id': '${index + 3}' * 32,
          'name': 'secret-name',
          'remark': 'secret-draft',
          'env': {'PASSWORD': 'secret-password'},
        });
      }
      expect(posts, 4);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(SharedPanelActionStore.storageKey)!;
      expect(raw, isNot(contains('secret-')));
      expect(raw, isNot(contains('PASSWORD')));
      final row = ((jsonDecode(raw) as Map)['records'] as List).first as Map;
      expect(
        row.keys,
        unorderedEquals([
          'panel_id',
          'installation_id',
          'kind',
          'request_id',
          'created_at',
        ]),
      );
      expect(
        (await SharedPanelActionStore().load(
          'https://fls.example/',
        )).map((record) => record.kind),
        containsAll(['task', 'collection_save', 'collection_delete']),
      );
    },
  );

  test(
    'a lost POST result survives client reconstruction and recovery sends GET only',
    () async {
      const store = SharedPanelActionStore();
      final calls = <String>[];
      final client = MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.url.path.endsWith('/installation')) {
          return installationResponse();
        }
        if (request.method == 'POST') {
          throw http.ClientException('lost after dispatch');
        }
        expect(request.headers['x-fls-installation'], installationId);
        return actionReceiptResponse();
      });
      final first = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: client,
      );
      await expectLater(
        PanelTasksManager(
          first,
        ).performAction('pin', 'task-a', pinned: true, requestId: requestId),
        throwsA(isA<PanelApiException>()),
      );
      first.close();
      final second = PanelApiClient(
        baseUrl: 'https://fls.example/',
        actionStore: const SharedPanelActionStore(),
        client: client,
      );
      addTearDown(second.close);
      final manager = PanelActionRecoveryManager(
        second,
        const SharedPanelActionStore(),
      );
      final records = await manager.load();
      expect(records.single.requestId, requestId);
      final result = await manager.query(records.single);
      expect(result.state, 'recorded');
      expect(result.results.single.status, 'succeeded');
      expect(calls.where((call) => call.startsWith('POST')), hasLength(1));
      expect(calls.last, 'GET /api/task/requests/$requestId');
    },
  );

  test(
    'failed or corrupt local storage prevents POST and preserves original bytes',
    () async {
      for (final corrupt in [false, true]) {
        SharedPreferences.setMockInitialValues(
          corrupt
              ? {SharedPanelActionStore.storageKey: '{invalid-preserve'}
              : {},
        );
        var posts = 0;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: corrupt
              ? const SharedPanelActionStore()
              : _FailingStore(),
          client: MockClient((request) async {
            if (request.method == 'POST') posts++;
            return installationResponse();
          }),
        );
        await expectLater(
          api.postJson('/api/task/bulk-action', {'request_id': requestId}),
          throwsA(isA<PanelApiException>()),
        );
        expect(posts, 0);
        if (corrupt) {
          expect(
            (await SharedPreferences.getInstance()).getString(
              SharedPanelActionStore.storageKey,
            ),
            '{invalid-preserve',
          );
        }
        api.close();
      }
    },
  );

  test('the same recorded request cannot be dispatched twice', () async {
    var posts = 0;
    final api = PanelApiClient(
      baseUrl: 'https://fls.example',
      actionStore: const SharedPanelActionStore(),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/installation')) {
          return installationResponse();
        }
        posts++;
        return utf8Response('{"ok":true}', 200);
      }),
    );
    addTearDown(api.close);
    await api.postJson('/api/task/bulk-action', {'request_id': requestId});
    await expectLater(
      api.postJson('/api/task/bulk-action', {'request_id': requestId}),
      throwsA(isA<PanelApiException>()),
    );
    expect(posts, 1);
  });

  test(
    'concurrent store instances preserve both records without storing other panels in this list',
    () async {
      final a = actionRecord();
      final b = actionRecord(
        panel: 'https://other.example/panel',
        id: '3' * 32,
      );
      await Future.wait([
        SharedPanelActionStore().add(a),
        SharedPanelActionStore().add(b),
      ]);
      expect(
        (await SharedPanelActionStore().load(a.panelId)).single.requestId,
        a.requestId,
      );
      expect(
        (await SharedPanelActionStore().load(b.panelId)).single.requestId,
        b.requestId,
      );
      await SharedPanelActionStore().remove(a);
      expect(await SharedPanelActionStore().load(a.panelId), isEmpty);
      expect(await SharedPanelActionStore().load(b.panelId), hasLength(1));
    },
  );

  for (final transition in ['pause', 'pause-resume', 'close']) {
    test(
      '$transition while the journal is saving prevents delayed dispatch',
      () async {
        final store = _DelayedStore();
        var posts = 0;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: MockClient((request) async {
            if (request.method == 'POST') posts++;
            return installationResponse();
          }),
        );
        final operation = api.postJson('/api/task/bulk-action', {
          'request_id': requestId,
        });
        final failure = expectLater(
          operation,
          throwsA(isA<PanelApiException>()),
        );
        await store.entered.future;
        if (transition == 'close') {
          api.close();
        } else {
          api.setMutationDispatchEnabled(false);
          if (transition == 'pause-resume') {
            api.setMutationDispatchEnabled(true);
          }
        }
        store.release.complete();
        await failure;
        expect(posts, 0);
        expect(store.records.single.requestId, requestId);
        api.close();
      },
    );
  }

  test(
    'a different installation at the same URL is never queried for old requests',
    () async {
      var receipts = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        client: MockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse('b' * 32);
          }
          receipts++;
          return actionReceiptResponse();
        }),
      );
      addTearDown(api.close);
      await expectLater(
        PanelActionRecoveryManager(
          api,
          const SharedPanelActionStore(),
        ).query(actionRecord()),
        throwsA(isA<PanelApiException>()),
      );
      expect(receipts, 0);
    },
  );

  test('another panel is rejected before any network request', () async {
    final api = PanelApiClient(
      baseUrl: 'https://other.example',
      client: MockClient((_) async => throw StateError('cross panel query')),
    );
    addTearDown(api.close);
    await expectLater(
      PanelActionRecoveryManager(
        api,
        const SharedPanelActionStore(),
      ).query(actionRecord()),
      throwsA(isA<PanelApiException>()),
    );
  });

  for (final status in [404, 503, 401]) {
    test(
      'HTTP $status preserves unknown outcomes and the local request',
      () async {
        const store = SharedPanelActionStore();
        await store.add(actionRecord());
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          client: MockClient((request) async {
            expect(request.method, 'GET');
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            return utf8Response('{"ok":false}', status);
          }),
        );
        addTearDown(api.close);
        await expectLater(
          PanelActionRecoveryManager(api, store).query(actionRecord()),
          throwsA(isA<PanelApiException>()),
        );
        expect(await store.load(api.panelId), hasLength(1));
      },
    );
  }

  test(
    'mismatched receipt and unknown checkpoints cannot become success',
    () async {
      expect(
        () => PanelActionReceipt.fromJson(
          jsonDecode(actionReceiptResponse(id: 'a' * 32).body),
          actionRecord(),
        ),
        throwsFormatException,
      );
      final unknown = PanelActionReceipt.fromJson(
        jsonDecode(
          actionReceiptResponse(state: 'unknown', status: 'unknown').body,
        ),
        actionRecord(),
      );
      expect(unknown.saved, isNull);
      expect(unknown.state, 'unknown');
      expect(
        () => PanelActionReceipt.fromJson(
          jsonDecode(actionReceiptResponse(status: 'unknown').body),
          actionRecord(),
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'an older backend without installation API remains usable without a false recovery record',
    () async {
      var posts = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: const SharedPanelActionStore(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return utf8Response('{}', 404);
          }
          expect(request.headers['x-fls-installation'], isNull);
          posts++;
          return utf8Response('{"ok":true}', 200);
        }),
      );
      addTearDown(api.close);
      await api.postJson('/api/task/bulk-action', {'request_id': requestId});
      expect(posts, 1);
      expect(await SharedPanelActionStore().load(api.panelId), isEmpty);
    },
  );
}

class _FailingStore implements PanelActionStore {
  @override
  Future<bool> add(PanelActionRecord record) async =>
      throw StateError('disk failure');
  @override
  Future<List<PanelActionRecord>> load(String panelId) async => [];
  @override
  Future<void> remove(PanelActionRecord record) async {}
}

class _DelayedStore implements PanelActionStore {
  final entered = Completer<void>();
  final release = Completer<void>();
  final records = <PanelActionRecord>[];
  @override
  Future<bool> add(PanelActionRecord record) async {
    entered.complete();
    await release.future;
    records.add(record);
    return true;
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) async => records;
  @override
  Future<void> remove(PanelActionRecord record) async => records.remove(record);
}
