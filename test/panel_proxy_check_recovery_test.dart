import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_proxy_check.dart';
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

Map<String, dynamic> checkReceipt({
  String status = 'succeeded',
  String source = 'saved',
  String kind = 'quality',
  String retryOf = '',
}) => {
  'request_id': requestId,
  'kind': 'proxy_check',
  'state': status == 'unknown' ? 'unknown' : 'recorded',
  'check_kind': kind,
  'source': source,
  'status': status,
  'error_code': status == 'unknown' ? 'interrupted' : '',
  'retry_of': retryOf,
  'completed': status == 'unknown' ? 1 : 2,
  'total': 2,
  'items': <Map<String, dynamic>>[
    for (var index = 1; index <= 2; index++)
      {
        'index': index,
        'mode': 'http',
        'status': status == 'unknown' && index == 2
            ? 'unknown'
            : status == 'failed' || status == 'partial' && index == 2
            ? 'failed'
            : 'succeeded',
        'reachable': status == 'unknown' && index == 2 ? null : true,
        'http_success': status == 'unknown' && index == 2 ? null : false,
        'status_code': status == 'unknown' && index == 2 ? null : 503,
        'elapsed_ms': status == 'unknown' && index == 2 ? null : 12,
        'error_code': status == 'failed' || status == 'partial' && index == 2
            ? 'http_status'
            : '',
      },
  ],
};

Map<String, Object?> checkWrite(String source) => {
  'request_id': requestId,
  'kind': 'quality',
  'targets': ['https://private.example'],
  if (source == 'saved') ...{'proxy_id': 'private-proxy', 'version': 'a' * 64},
  if (source == 'draft')
    'draft': {
      'settings': {'name': 'private-draft', 'host': 'private-host'},
      'credentials': {
        'password_action': 'replace',
        'password': 'private-password',
      },
    },
};

Future<Object?> sendCheck(PanelProxyManager manager, String source) =>
    source == 'retry'
    ? manager.retryCheck('a' * 32, requestId: requestId, version: 'a' * 64)
    : manager.startCheck(checkWrite(source));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final source in ['saved', 'draft', 'retry']) {
    test(
      '$source persists before dispatch and reconstructs a lost check without replay',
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
              'proxy_check',
            );
            expect(request.headers['x-fls-installation'], installationId);
            throw http.ClientException('lost after starting check');
          }
          expect(request.url.path, '/api/proxy/check-requests/$requestId');
          return utf8Response(
            jsonEncode({
              'ok': true,
              'receipt': checkReceipt(
                source: source == 'draft' ? 'draft' : 'saved',
                retryOf: source == 'retry' ? 'a' * 32 : '',
              ),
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
          sendCheck(PanelProxyManager(first), source),
          throwsA(isA<PanelApiException>()),
        );
        first.close();
        final second = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        addTearDown(second.close);
        final recovery = PanelActionRecoveryManager(second, store);
        final result = await recovery.query((await recovery.load()).single);
        expect(result.saved, isNull);
        expect(result.results, isEmpty);
        expect(result.proxyCheck!.status, 'succeeded');
        expect(result.proxyCheck!.items.first.statusCode, 503);
        expect(result.proxyCheck!.items.first.httpSuccess, false);
        await expectLater(
          sendCheck(PanelProxyManager(second), source),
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
        expect(local, isNot(contains('private')));
        expect(local, isNot(contains('a' * 64)));
      },
    );

    for (final transition in [
      'pause',
      'pause-resume',
      'close',
      'storage-failure',
    ]) {
      test(
        '$source $transition during persistence prevents delayed detection',
        () async {
          final store = DelayedCheckStore();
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
            sendCheck(PanelProxyManager(api), source),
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
            store.release.completeError(StateError('unavailable'));
          } else {
            store.release.complete();
          }
          await failure;
          expect(posts, 0);
          expect(store.records.single.kind, 'proxy_check');
          api.close();
        },
      );
    }
  }

  for (final status in ['succeeded', 'partial', 'failed', 'unknown']) {
    test('$status preserves only original check observations', () {
      final result = PanelActionReceipt.fromJson({
        'ok': true,
        'receipt': checkReceipt(status: status),
      }, actionRecord(kind: 'proxy_check'));
      expect(result.saved, isNull);
      expect(result.state, status == 'unknown' ? 'unknown' : 'recorded');
      expect(result.proxyCheck!.completed, status == 'unknown' ? 1 : 2);
      expect(result.proxyCheck!.items.last.target, '历史目标已隐藏');
    });
  }

  test(
    'start failure is distinct from completed failed network observations',
    () {
      final row = checkReceipt(status: 'failed');
      row['error_code'] = 'start_failed';
      row['completed'] = 0;
      for (final item in row['items'] as List) {
        (item as Map<String, dynamic>).addAll({
          'status': 'unknown',
          'reachable': null,
          'http_success': null,
          'status_code': null,
          'elapsed_ms': null,
          'error_code': '',
        });
      }
      final result = PanelProxyCheckReceipt.fromJson(row, requestId);
      expect(result.errorCode, 'start_failed');
      expect(result.completed, 0);
    },
  );

  test(
    'check recovery DTO rejects private fields and contradictory conclusions',
    () {
      for (final change in <Map<String, dynamic>>[
        {'request_id': 'a' * 32},
        {'kind': 'proxy_config'},
        {'state': 'unknown'},
        {'saved': true},
        {'proxy_name': 'private'},
        {
          'targets': ['https://private.example'],
        },
        {'source': 'legacy'},
        {'check_kind': 'other'},
        {'retry_of': 'invalid'},
        {'status': 'partial'},
        {'completed': 0},
        {'total': 3},
        {'items': []},
        {'error_code': 'start_failed'},
        {'error_code': 'private'},
      ]) {
        expect(
          () => PanelProxyCheckReceipt.fromJson({
            ...checkReceipt(),
            ...change,
          }, requestId),
          throwsFormatException,
        );
      }
      for (final change in <Map<String, dynamic>>[
        {'index': 0},
        {'target': 'https://private.example'},
        {'status': 'pending'},
        {'status_code': 99},
        {'http_success': true},
        {'elapsed_ms': true},
        {'mode': 'github_git'},
        {'reachable': false},
        {'error_code': 'private'},
        {'status': 'failed'},
        {'elapsed_ms': null},
      ]) {
        final row = checkReceipt();
        (row['items'] as List)[0] = {
          ...(row['items'] as List)[0] as Map<String, dynamic>,
          ...change,
        };
        expect(
          () => PanelProxyCheckReceipt.fromJson(row, requestId),
          throwsFormatException,
        );
      }
    },
  );

  for (final status in [401, 404, 409, 503]) {
    test(
      'HTTP $status never falls back to current proxy details or resubmits',
      () async {
        const store = SharedPanelActionStore();
        await store.add(actionRecord(kind: 'proxy_check'));
        final calls = <http.Request>[];
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            calls.add(request);
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            expect(request.url.path, '/api/proxy/check-requests/$requestId');
            return utf8Response('{"ok":false}', status);
          }),
        );
        addTearDown(api.close);
        await expectLater(
          PanelActionRecoveryManager(
            api,
            store,
          ).query((await store.load(api.panelId)).single),
          throwsA(isA<PanelApiException>()),
        );
        expect(await store.load(api.panelId), hasLength(1));
        expect(calls.every((request) => request.method == 'GET'), true);
        expect(calls, hasLength(2));
      },
    );
  }

  test('replaced installation cannot query original detection', () async {
    const store = SharedPanelActionStore();
    await store.add(actionRecord(kind: 'proxy_check'));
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
      PanelActionRecoveryManager(
        api,
        store,
      ).query((await store.load(api.panelId)).single),
      throwsA(isA<PanelApiException>()),
    );
    expect(calls, 1);
    expect(await store.load(api.panelId), hasLength(1));
  });
}

class DelayedCheckStore implements PanelActionStore {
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
