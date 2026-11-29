import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_proxy_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_test_http.dart';

Map<String, dynamic> proxyReceipt(String action, {bool complete = true}) => {
  'request_id': requestId,
  'kind': 'proxy_config',
  'action': action,
  'state': complete ? 'recorded' : 'unknown',
  'saved': complete ? true : null,
  'results': [
    {'target_id': 'proxy-a', 'status': complete ? 'succeeded' : 'unknown'},
  ],
};

Map<String, Object?> proxyWrite(String action) => {
  'action': action,
  'request_id': requestId,
  if (action != 'new') ...{'proxy_id': 'proxy-a', 'version': 'a' * 64},
  if (action == 'new' || action == 'edit') ...{
    'settings': {
      'name': 'private-name',
      'type': 'socks5',
      'host': 'private.example',
      'port': '1080',
      'enabled': true,
    },
    'credentials': {
      'password_action': 'replace',
      'password': 'private-password',
    },
  },
  if (action == 'toggle') 'enabled': false,
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in ['new', 'edit', 'toggle', 'delete']) {
    test(
      '$action records before POST and reconstructs without secrets or replay',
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
              'proxy_config',
            );
            expect(request.headers['x-fls-installation'], installationId);
            throw http.ClientException('lost after mutation');
          }
          expect(request.url.path, '/api/proxy/action-requests/$requestId');
          return utf8Response(
            jsonEncode({'ok': true, 'receipt': proxyReceipt(action)}),
            200,
          );
        });
        final first = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        await expectLater(
          PanelProxyManager(first).submit(proxyWrite(action)),
          throwsA(isA<PanelApiException>()),
        );
        first.close();
        final second = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        addTearDown(second.close);
        final result = await PanelProxyManager(second).status(requestId);
        expect(result.saved, true);
        expect(result.historicalOnly, true);
        expect(result.proxyId, 'proxy-a');
        expect(result.retryAllowed, false);
        expect(result.confirmRequired, false);
        expect(result.currentMatches, false);
        await expectLater(
          PanelProxyManager(second).submit(proxyWrite(action)),
          throwsA(isA<PanelApiException>()),
        );
        expect(calls.where((r) => r.method == 'POST'), hasLength(1));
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
          'private-name',
          'private.example',
          'private-password',
          'proxy-a',
          'a' * 64,
        ]) {
          expect(local, isNot(contains(secret)));
        }
      },
    );

    test(
      '$action intermediate receipt stays unknown and cannot retry',
      () async {
        const store = SharedPanelActionStore();
        await store.add(actionRecord(kind: 'proxy_config'));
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
                'receipt': proxyReceipt(action, complete: false),
              }),
              200,
            );
          }),
        );
        addTearDown(api.close);
        final result = await PanelProxyManager(api).status(requestId);
        expect(result.saved, isNull);
        expect(result.state, 'unknown');
        expect(result.historicalOnly, true);
        expect(result.retryAllowed, false);
        expect(result.confirmRequired, false);
        expect(calls.every((r) => r.method == 'GET'), true);
      },
    );

    for (final status in [401, 404, 409, 503]) {
      test(
        '$action HTTP $status preserves record with no fallback or POST',
        () async {
          const store = SharedPanelActionStore();
          await store.add(actionRecord(kind: 'proxy_config'));
          final calls = <http.Request>[];
          final api = PanelApiClient(
            baseUrl: 'https://fls.example',
            actionStore: store,
            client: panelMockClient((request) async {
              calls.add(request);
              if (request.url.path.endsWith('/installation')) {
                return installationResponse();
              }
              expect(request.url.path, '/api/proxy/action-requests/$requestId');
              return utf8Response('{"ok":false}', status);
            }),
          );
          addTearDown(api.close);
          await expectLater(
            PanelProxyManager(api).status(requestId),
            throwsA(isA<PanelApiException>()),
          );
          expect(await store.load(api.panelId), hasLength(1));
          expect(calls, hasLength(2));
          expect(calls.every((r) => r.method == 'GET'), true);
        },
      );
    }

    for (final transition in [
      'pause',
      'pause-resume',
      'close',
      'storage-failure',
    ]) {
      test(
        '$action $transition while recording prevents delayed POST',
        () async {
          final store = _DelayedProxyStore();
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
            PanelProxyManager(api).submit(proxyWrite(action)),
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
          expect(store.records.single.kind, 'proxy_config');
          api.close();
        },
      );
    }
  }

  test('proxy DTO rejects contradictory, malformed and multiple results', () {
    final record = actionRecord(kind: 'proxy_config');
    final valid = proxyReceipt('edit');
    for (final changes in <Map<String, Object?>>[
      {'action': 'probe'},
      {'saved': false},
      {'saved': null},
      {'state': 'unknown'},
      {'results': <Object?>[]},
      {
        'results': [
          {'target_id': 'p', 'status': 'failed'},
        ],
      },
      {
        'results': [
          {'target_id': 'p\n', 'status': 'succeeded'},
        ],
      },
      {
        'results': [
          {'target_id': 'p' * 201, 'status': 'succeeded'},
        ],
      },
      {
        'results': [
          {'target_id': 'p', 'status': 'succeeded'},
          {'target_id': 'q', 'status': 'succeeded'},
        ],
      },
    ]) {
      expect(
        () => PanelActionReceipt.fromJson({
          'ok': true,
          'receipt': {...valid, ...changes},
        }, record),
        throwsFormatException,
      );
    }
  });

  test(
    'corrupt phone index blocks both writes and legacy result inference',
    () async {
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
        PanelProxyManager(api).submit(proxyWrite('edit')),
        throwsA(isA<PanelApiException>()),
      );
      await expectLater(
        PanelProxyManager(api).status(requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls.map((r) => r.url.path), ['/api/about/native/installation']);
      expect(
        (await SharedPreferences.getInstance()).getString(
          SharedPanelActionStore.storageKey,
        ),
        '{preserve',
      );
    },
  );

  test(
    'replaced installation and ambiguous request identity block lookup',
    () async {
      const store = SharedPanelActionStore();
      await store.add(actionRecord(kind: 'proxy_config'));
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
        PanelProxyManager(api).status(requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls, 1);
      await store.add(
        PanelActionRecord(
          panelId: api.panelId,
          installationId: 'b' * 32,
          kind: 'proxy_config',
          requestId: requestId,
          createdAt: DateTime.utc(2026, 11, 29),
        ),
      );
      await expectLater(
        PanelProxyManager(api).status(requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls, 1);
      expect(await store.load(api.panelId), hasLength(2));
    },
  );

  test(
    'legacy backend preserves original path without a false durable index',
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
              'proxy_id': 'proxy-a',
              'state': 'completed',
              'resolved': true,
              'current_matches': true,
              'confirm_required': false,
              'retry_allowed': false,
            }),
            200,
          );
        }),
      );
      addTearDown(api.close);
      await PanelProxyManager(api).submit(proxyWrite('edit'));
      expect(await store.load(api.panelId), isEmpty);
      expect(
        (await PanelProxyManager(api).status(requestId)).historicalOnly,
        false,
      );
      expect(calls.last.url.path, '/api/proxy/requests/$requestId');
      expect(calls.last.headers['x-fls-installation'], isNull);
    },
  );
}

class _DelayedProxyStore implements PanelActionStore {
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
