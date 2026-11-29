import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_notify_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_test_http.dart';

Map<String, dynamic> notifyReceipt(String action, {bool complete = true}) => {
  'request_id': requestId,
  'kind': 'notify_config',
  'action': action,
  'state': complete ? 'recorded' : 'unknown',
  'saved': complete ? true : null,
  'results': [
    if (action != 'default')
      {'target_id': 'notify-a', 'status': complete ? 'succeeded' : 'unknown'},
  ],
};

Map<String, Object?> notifyWrite(String action) => {
  'action': action,
  'request_id': requestId,
  if (action != 'new') 'version': 'a' * 64,
  if (action != 'new' && action != 'default') 'item_id': 'notify-a',
  if (action == 'new' || action == 'edit') ...{
    'settings': {
      'name': 'private-channel',
      'channel': 'webhook',
      'enabled': true,
    },
    'credentials': {
      'WEBHOOK_URL': {
        'action': 'replace',
        'value': 'https://private.example/secret',
      },
    },
  },
  if (action == 'toggle') 'enabled': false,
  if (action == 'default') 'default_ids': ['private-default'],
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in ['new', 'edit', 'toggle', 'delete', 'default']) {
    test(
      '$action survives reconstruction without storing credentials or replaying',
      () async {
        const store = SharedPanelActionStore();
        final calls = <http.Request>[];
        http.Client client() => panelMockClient((request) async {
          calls.add(request);
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.method == 'POST') {
            expect(
              (await store.load('https://fls.example')).single.kind,
              'notify_config',
            );
            expect(request.headers['x-fls-installation'], installationId);
            throw http.ClientException('lost after mutation');
          }
          expect(request.url.path, '/api/notify/action-requests/$requestId');
          return utf8Response(
            jsonEncode({'ok': true, 'receipt': notifyReceipt(action)}),
            200,
          );
        });
        final first = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        await expectLater(
          PanelNotifyManager(first).submit(notifyWrite(action)),
          throwsA(isA<PanelApiException>()),
        );
        first.close();
        final second = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        addTearDown(second.close);
        final result = await PanelNotifyManager(second).status(requestId);
        expect(result.saved, true);
        expect(result.historicalOnly, true);
        expect(result.currentMatches, false);
        expect(result.retryAllowed, false);
        expect(result.confirmRequired, false);
        await expectLater(
          PanelNotifyManager(second).submit(notifyWrite(action)),
          throwsA(isA<PanelApiException>()),
        );
        expect(calls.where((call) => call.method == 'POST'), hasLength(1));
        final local = (await SharedPreferences.getInstance()).getString(
          SharedPanelActionStore.storageKey,
        )!;
        final record =
            ((jsonDecode(local) as Map)['records'] as List).single as Map;
        expect(
          record.keys,
          unorderedEquals([
            'panel_id',
            'installation_id',
            'kind',
            'request_id',
            'created_at',
          ]),
        );
        for (final secret in [
          'private-channel',
          'private.example',
          'secret',
          'private-default',
          'notify-a',
          'a' * 64,
          'WEBHOOK_URL',
        ]) {
          expect(local, isNot(contains(secret)));
        }
      },
    );

    test(
      '$action unfinished receipt stays unknown without granting retry',
      () async {
        const store = SharedPanelActionStore();
        await store.add(actionRecord(kind: 'notify_config'));
        final calls = <http.Request>[];
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            calls.add(request);
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            return utf8Response(
              jsonEncode({
                'ok': true,
                'receipt': notifyReceipt(action, complete: false),
              }),
              200,
            );
          }),
        );
        addTearDown(api.close);
        final result = await PanelNotifyManager(api).status(requestId);
        expect(result.saved, isNull);
        expect(result.historicalOnly, true);
        expect(result.retryAllowed, false);
        expect(result.confirmRequired, false);
        expect(calls.every((call) => call.method == 'GET'), true);
      },
    );

    for (final status in [401, 404, 409, 503]) {
      test('$action HTTP $status retains index without fallback', () async {
        const store = SharedPanelActionStore();
        await store.add(actionRecord(kind: 'notify_config'));
        final calls = <http.Request>[];
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            calls.add(request);
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            expect(request.url.path, '/api/notify/action-requests/$requestId');
            return utf8Response('{"ok":false}', status);
          }),
        );
        addTearDown(api.close);
        await expectLater(
          PanelNotifyManager(api).status(requestId),
          throwsA(isA<PanelApiException>()),
        );
        expect(await store.load(api.panelId), hasLength(1));
        expect(calls, hasLength(2));
        expect(calls.every((call) => call.method == 'GET'), true);
      });
    }

    for (final transition in [
      'pause',
      'pause-resume',
      'close',
      'storage-failure',
    ]) {
      test(
        '$action $transition before durable record prevents delayed dispatch',
        () async {
          final store = _DelayedStore();
          var posts = 0;
          final api = PanelApiClient(
            baseUrl: 'https://fls.example',
            actionStore: store,
            client: panelMockClient((request) async {
              if (request.method == 'POST') posts++;
              return installationResponse();
            }),
          );
          final failure = expectLater(
            PanelNotifyManager(api).submit(notifyWrite(action)),
            throwsA(isA<PanelApiException>()),
          );
          await store.entered.future;
          if (transition == 'close') {
            api.close();
          } else if (transition != 'storage-failure') {
            api.setMutationDispatchEnabled(false);
            if (transition == 'pause-resume') {
              api.setMutationDispatchEnabled(true);
            }
          }
          if (transition == 'storage-failure') {
            store.release.completeError(StateError('storage unavailable'));
          } else {
            store.release.complete();
          }
          await failure;
          expect(posts, 0);
          expect(store.records.single.kind, 'notify_config');
          api.close();
        },
      );
    }
  }

  test(
    'strict notification DTO rejects contradictions, private fields and invented default targets',
    () {
      final record = actionRecord(kind: 'notify_config');
      for (final action in ['edit', 'default']) {
        final valid = notifyReceipt(action);
        final invalid = <Map<String, Object?>>[
          {'action': 'send'},
          {'saved': false},
          {'saved': null},
          {'state': 'unknown'},
          {'default_ids': <String>[]},
          {'current_matches': true},
          {'intent': 'a' * 64},
          {'credentials': <String, Object?>{}},
          {
            'results': [
              {'target_id': 'a', 'status': 'failed'},
            ],
          },
          {
            'results': [
              {'target_id': 'a\n', 'status': 'succeeded'},
            ],
          },
          {
            'results': [
              {'target_id': 'a' * 201, 'status': 'succeeded'},
            ],
          },
          {
            'results': [
              {'target_id': 'a', 'status': 'succeeded', 'name': 'private'},
            ],
          },
          {
            'results': [
              {'target_id': 'a', 'status': 'succeeded'},
              {'target_id': 'b', 'status': 'succeeded'},
            ],
          },
          if (action == 'edit') {'results': <Object?>[]},
          if (action == 'default')
            {
              'results': [
                {'target_id': 'fake', 'status': 'succeeded'},
              ],
            },
        ];
        for (final changes in invalid) {
          expect(
            () => PanelActionReceipt.fromJson({
              'ok': true,
              'receipt': {...valid, ...changes},
            }, record),
            throwsFormatException,
            reason: '$action $changes',
          );
        }
      }
    },
  );

  test('corrupt local index prevents writes and legacy inference', () async {
    SharedPreferences.setMockInitialValues({
      SharedPanelActionStore.storageKey: '{preserve',
    });
    final calls = <http.Request>[];
    final api = PanelApiClient(
      baseUrl: 'https://fls.example',
      actionStore: const SharedPanelActionStore(),
      client: panelMockClient((request) async {
        calls.add(request);
        return installationResponse();
      }),
    );
    addTearDown(api.close);
    await expectLater(
      PanelNotifyManager(api).submit(notifyWrite('edit')),
      throwsA(isA<PanelApiException>()),
    );
    await expectLater(
      PanelNotifyManager(api).status(requestId),
      throwsA(isA<PanelApiException>()),
    );
    expect(calls.map((call) => call.url.path), [
      '/api/about/native/installation',
    ]);
    expect(
      (await SharedPreferences.getInstance()).getString(
        SharedPanelActionStore.storageKey,
      ),
      '{preserve',
    );
  });

  test(
    'replaced installation and ambiguous identity cannot observe another operation',
    () async {
      const store = SharedPanelActionStore();
      await store.add(actionRecord(kind: 'notify_config'));
      var calls = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((_) async {
          calls++;
          return installationResponse('b' * 32);
        }),
      );
      addTearDown(api.close);
      await expectLater(
        PanelNotifyManager(api).status(requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls, 1);
      await store.add(
        PanelActionRecord(
          panelId: api.panelId,
          installationId: 'b' * 32,
          kind: 'notify_config',
          requestId: requestId,
          createdAt: DateTime.utc(2026, 11, 30),
        ),
      );
      await expectLater(
        PanelNotifyManager(api).status(requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls, 1);
      expect(await store.load(api.panelId), hasLength(2));
    },
  );

  test(
    'legacy backend retains previous query without a false durable record',
    () async {
      const store = SharedPanelActionStore();
      final calls = <http.Request>[];
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          calls.add(request);
          if (request.url.path.endsWith('/installation')) {
            return utf8Response('{"ok":false}', 404);
          }
          return utf8Response(
            jsonEncode({
              'ok': true,
              'request_id': requestId,
              'saved': true,
              'resolved': true,
              'state': 'completed',
              'retry_allowed': false,
              'current_matches': true,
            }),
            200,
          );
        }),
      );
      addTearDown(api.close);
      await PanelNotifyManager(api).submit(notifyWrite('edit'));
      expect(await store.load(api.panelId), isEmpty);
      expect(
        (await PanelNotifyManager(api).status(requestId)).historicalOnly,
        false,
      );
      expect(calls.last.url.path, '/api/notify/requests/$requestId');
      expect(calls.last.headers['x-fls-installation'], isNull);
    },
  );
}

class _DelayedStore implements PanelActionStore {
  final entered = Completer<void>();
  final release = Completer<void>();
  final records = <PanelActionRecord>[];
  @override
  Future<bool> add(PanelActionRecord record) async {
    records.add(record);
    entered.complete();
    await release.future;
    return true;
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) async => records;
  @override
  Future<void> remove(PanelActionRecord record) async => records.remove(record);
}
