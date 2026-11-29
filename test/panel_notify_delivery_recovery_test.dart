import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_notify.dart';
import 'package:fls_for_android/models/panel_notify_delivery.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_notify_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_notify_deliveries_test.dart' show deliveryFixture, requestFixture;
import 'panel_notify_test.dart' show notifyItemFixture;
import 'panel_test_http.dart';

Map<String, Object?> deliveryReceipt({
  String action = 'test',
  String status = 'succeeded',
  String code = 'accepted',
  String state = 'recorded',
  String id = requestId,
}) => {
  'request_id': id,
  'kind': 'notify_delivery',
  'action': action,
  'state': state,
  'delivery_id': 'd' * 32,
  'attempt': action == 'test' ? 1 : 2,
  'status': status,
  'code': code,
};

Future<NotifyDeliveryRequest> _submit(
  PanelNotifyManager manager,
  String action,
) {
  final item = PanelNotifyItem.parse(notifyItemFixture());
  return action == 'test'
      ? manager.sendTest(item, requestId)
      : manager.retryDelivery(
          NotifyDelivery.parse(deliveryFixture(), detail: true),
          item,
          requestId,
          confirmTruncated: false,
        );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in ['test', 'retry']) {
    test(
      '$action lost reply reconstructs only original attempt with five-field index',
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
              'notify_delivery',
            );
            expect(request.headers['x-fls-installation'], installationId);
            throw http.ClientException('reply lost after dispatch');
          }
          expect(
            request.url.path,
            '/api/notify/delivery-action-requests/$requestId',
          );
          return utf8Response(
            jsonEncode({
              'ok': true,
              'receipt': deliveryReceipt(action: action),
            }),
            200,
          );
        });
        final first = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        await expectLater(
          _submit(PanelNotifyManager(first), action),
          throwsA(isA<PanelApiException>()),
        );
        first.close();
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        addTearDown(api.close);
        final result = await PanelNotifyManager(api).deliveryStatus(requestId);
        expect(result.historicalOnly, true);
        expect(result.status, 'succeeded');
        expect(result.code, 'accepted');
        expect(result.attempt, action == 'test' ? 1 : 2);
        expect(result.active, false);
        expect(result.historyAvailable, false);
        expect(result.currentAttempt, isNull);
        expect(result.currentMatches, false);
        await expectLater(
          _submit(PanelNotifyManager(api), action),
          throwsA(isA<PanelApiException>()),
        );
        expect(
          calls.where((request) => request.method == 'POST'),
          hasLength(1),
        );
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
          'Test channel',
          'Test title',
          'private',
          'item_id',
          'item_version',
          'expected_attempt',
          'confirm_truncated',
          'a' * 64,
          'b' * 64,
          'd' * 32,
        ]) {
          expect(local, isNot(contains(secret)));
        }
      },
    );

    for (final status in [401, 404, 409, 503]) {
      test(
        '$action HTTP $status preserves index and never uses live-history fallback',
        () async {
          const store = SharedPanelActionStore();
          await store.add(actionRecord(kind: 'notify_delivery'));
          final calls = <http.Request>[];
          final api = PanelApiClient(
            baseUrl: 'https://fls.example',
            actionStore: store,
            client: panelMockClient((request) async {
              calls.add(request);
              if (request.url.path.endsWith('/installation')) {
                return installationResponse();
              }
              expect(
                request.url.path,
                '/api/notify/delivery-action-requests/$requestId',
              );
              return utf8Response('{"ok":false}', status);
            }),
          );
          addTearDown(api.close);
          await expectLater(
            PanelNotifyManager(api).deliveryStatus(requestId),
            throwsA(isA<PanelApiException>()),
          );
          expect(await store.load(api.panelId), hasLength(1));
          expect(calls, hasLength(2));
          expect(calls.every((request) => request.method == 'GET'), true);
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
        '$action $transition before durable index prevents delayed sending',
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
            _submit(PanelNotifyManager(api), action),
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
          expect(store.records.single.kind, 'notify_delivery');
          api.close();
        },
      );
    }
  }

  for (final code in [
    'upstream_rejected',
    'invalid_response',
    'network_error',
    'timeout',
    'response_limit',
    'redirect',
    'interrupted',
  ]) {
    test('recorded $code is an unknown delivery result without live state', () {
      final receipt = PanelActionReceipt.fromJson({
        'ok': true,
        'receipt': deliveryReceipt(status: 'unknown', code: code),
      }, actionRecord(kind: 'notify_delivery'));
      expect(receipt.state, 'recorded');
      expect(receipt.saved, isNull);
      expect(receipt.results, isEmpty);
      final result = receipt.notifyDelivery!.toRequest();
      expect(result.status, 'unknown');
      expect(result.active, false);
      expect(result.historicalOnly, true);
    });
  }

  test(
    'strict delivery receipt rejects private fields, inconsistent results and attempt identities',
    () {
      final valid = deliveryReceipt();
      for (final changes in <Map<String, Object?>>[
        {'request_id': 'a' * 32},
        {'kind': 'notify_config'},
        {'action': 'send'},
        {'state': 'running'},
        {'state': 'unknown'},
        {'status': 'running', 'code': ''},
        {'status': 'succeeded', 'code': 'timeout'},
        {'status': 'failed', 'code': 'accepted'},
        {'status': 'unknown', 'code': 'invalid_config'},
        {'attempt': true},
        {'attempt': 0},
        {'attempt': 1000000000},
        {'attempt': 2},
        {'action': 'retry'},
        {'delivery_id': ''},
        {'delivery_id': ' x '},
        {'delivery_id': 'x\n'},
        {'delivery_id': 'x' * 201},
        {'saved': true},
        {'results': <Object?>[]},
        {'item_id': 'private'},
        {'content': 'private'},
        {'current_matches': true},
        {'signature': 'private'},
        {'intent': 'private'},
      ]) {
        expect(
          () => PanelActionReceipt.fromJson({
            'ok': true,
            'receipt': {...valid, ...changes},
          }, actionRecord(kind: 'notify_delivery')),
          throwsFormatException,
          reason: '$changes',
        );
      }
      for (final code in ['invalid_config', 'start_failed']) {
        expect(
          PanelNotifyDeliveryReceipt.fromJson(
            deliveryReceipt(status: 'failed', code: code),
            requestId,
          ).status,
          'failed',
        );
      }
      final unknown = PanelNotifyDeliveryReceipt.fromJson(
        deliveryReceipt(
          state: 'unknown',
          status: 'unknown',
          code: 'interrupted',
        ),
        requestId,
      ).toRequest();
      expect(unknown.historical, false);
      expect(unknown.unresolved, true);
    },
  );

  test('corrupt local index blocks dispatch and legacy inference', () async {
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
      _submit(PanelNotifyManager(api), 'test'),
      throwsA(isA<PanelApiException>()),
    );
    await expectLater(
      PanelNotifyManager(api).deliveryStatus(requestId),
      throwsA(isA<PanelApiException>()),
    );
    expect(calls.map((request) => request.url.path), [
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
    'replaced installation and ambiguous IDs never query another original attempt',
    () async {
      const store = SharedPanelActionStore();
      await store.add(actionRecord(kind: 'notify_delivery'));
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
        PanelNotifyManager(api).deliveryStatus(requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls, 1);
      await store.add(
        PanelActionRecord(
          panelId: api.panelId,
          installationId: 'b' * 32,
          kind: 'notify_delivery',
          requestId: requestId,
          createdAt: DateTime.utc(2026, 11, 30),
        ),
      );
      await expectLater(
        PanelNotifyManager(api).deliveryStatus(requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls, 1);
    },
  );

  test(
    'legacy backend keeps existing query without a false durable index',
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
          return utf8Response(jsonEncode(requestFixture(requestId)), 200);
        }),
      );
      addTearDown(api.close);
      await _submit(PanelNotifyManager(api), 'test');
      expect(await store.load(api.panelId), isEmpty);
      expect(
        (await PanelNotifyManager(
          api,
        ).deliveryStatus(requestId)).historicalOnly,
        false,
      );
      expect(calls.last.url.path, '/api/notify/delivery-requests/$requestId');
    },
  );
}

class _DelayedStore implements PanelActionStore {
  final entered = Completer<void>(), release = Completer<void>();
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
