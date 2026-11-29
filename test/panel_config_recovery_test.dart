import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_config_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_test_http.dart';

Map<String, dynamic> configReceipt({
  String kind = 'config_save',
  bool? saved = true,
  String applied = 'succeeded',
  bool reauth = false,
}) => {
  'request_id': requestId,
  'kind': kind,
  'state': applied == 'unknown' ? 'unknown' : 'recorded',
  'saved': saved,
  'apply_status': applied,
  'reauth_required': reauth,
  'results': <Object?>[],
};

Future<Object?> _write(PanelApiClient api, String kind) {
  final manager = PanelConfigManager(api);
  return kind == 'config_save'
      ? manager.save(
          requestId: requestId,
          revision: 'a' * 64,
          settings: {
            'online_script_source': 'https://private.example/?secret=draft',
          },
          credentials: {
            'token_action': 'replace',
            'admin_token': 'private-token',
          },
        )
      : manager.apply(requestId: requestId, revision: 'a' * 64);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final kind in ['config_save', 'config_apply']) {
    final operation = kind == 'config_save' ? 'save' : 'apply';
    test(
      '$kind records before POST and reconstructs with no draft or replay',
      () async {
        const store = SharedPanelActionStore();
        final calls = <http.Request>[];
        final beforePost = <PanelActionRecord>[];
        http.Client client() => panelMockClient((request) async {
          calls.add(request);
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.method == 'POST') {
            beforePost.addAll(await store.load('https://fls.example'));
            throw http.ClientException('lost after save');
          }
          return utf8Response(
            jsonEncode({'ok': true, 'receipt': configReceipt(kind: kind)}),
            200,
          );
        });
        final first = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        await expectLater(
          _write(first, kind),
          throwsA(isA<PanelApiException>()),
        );
        first.close();
        expect(beforePost.single.kind, kind);
        final second = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        addTearDown(second.close);
        final recovery = PanelActionRecoveryManager(second, store);
        final result = await recovery.query((await recovery.load()).single);
        expect(result.saved, true);
        expect(result.applyStatus, 'succeeded');
        expect(result.results, isEmpty);
        expect(
          calls.last.url.path,
          '/api/config/action-requests/$operation/$requestId',
        );
        expect(calls.last.headers['x-fls-installation'], installationId);
        await expectLater(
          _write(second, kind),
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
        for (final private in [
          'private.example',
          'draft',
          'private-token',
          'admin_token',
          'a' * 64,
        ]) {
          expect(local, isNot(contains(private)));
        }
      },
    );

    test(
      '$kind status uses indexed kind without legacy inference or config values',
      () async {
        const store = SharedPanelActionStore();
        await store.add(actionRecord(kind: kind));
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
                'receipt': configReceipt(
                  kind: kind,
                  saved: kind == 'config_apply' ? true : null,
                  applied: 'unknown',
                ),
              }),
              200,
            );
          }),
        );
        addTearDown(api.close);
        final result = await PanelConfigManager(api).status(requestId);
        expect(result.saved, kind == 'config_apply' ? true : null);
        expect(result.state, 'unknown');
        expect(result.applied, false);
        expect(result.revision, isEmpty);
        expect(calls.map((r) => r.url.path), [
          '/api/about/native/installation',
          '/api/config/action-requests/$operation/$requestId',
        ]);
        expect(calls.every((r) => r.method == 'GET'), true);
      },
    );

    for (final status in [401, 404, 409, 503]) {
      test('$kind HTTP $status keeps index and never repeats POST', () async {
        const store = SharedPanelActionStore();
        final record = actionRecord(kind: kind);
        await store.add(record);
        final calls = <http.Request>[];
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            calls.add(request);
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            return utf8Response('{"ok":false}', status);
          }),
        );
        addTearDown(api.close);
        await expectLater(
          PanelConfigManager(api).status(requestId),
          throwsA(isA<PanelApiException>()),
        );
        expect(await store.load(api.panelId), hasLength(1));
        expect(calls.every((r) => r.method == 'GET'), true);
      });
    }

    test(
      '$kind corrupted local index prevents POST and legacy result inference',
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
        await expectLater(_write(api, kind), throwsA(isA<PanelApiException>()));
        await expectLater(
          PanelConfigManager(api).status(requestId),
          throwsA(isA<PanelApiException>()),
        );
        expect(calls.map((r) => r.url.path), [
          '/api/about/native/installation',
        ]);
        expect(
          (await SharedPreferences.getInstance()).getString(
            SharedPanelActionStore.storageKey,
          ),
          '{preserve',
        );
      },
    );

    for (final transition in ['pause', 'pause-resume', 'close']) {
      test(
        '$kind $transition during index write prevents delayed POST',
        () async {
          final store = _DelayedConfigStore();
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
            _write(api, kind),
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
          expect(store.records.single.kind, kind);
          api.close();
        },
      );
    }
  }

  test('config DTO rejects contradictory save/apply conclusions', () {
    for (final kind in ['config_save', 'config_apply']) {
      final record = actionRecord(kind: kind);
      final valid = configReceipt(kind: kind);
      for (final row in [
        {...valid, 'saved': false},
        {...valid, 'saved': null},
        {...valid, 'state': 'unknown'},
        {...valid, 'apply_status': 'pending'},
        {...valid, 'reauth_required': 'true'},
        {
          ...valid,
          'results': [
            {'target_id': 'config', 'status': 'succeeded'},
          ],
        },
        if (kind == 'config_apply') {...valid, 'reauth_required': true},
      ]) {
        expect(
          () =>
              PanelActionReceipt.fromJson({'ok': true, 'receipt': row}, record),
          throwsFormatException,
        );
      }
      for (final status in ['succeeded', 'failed', 'unknown']) {
        final receipt = PanelActionReceipt.fromJson({
          'ok': true,
          'receipt': configReceipt(kind: kind, applied: status),
        }, record);
        expect(receipt.applyStatus, status);
        expect(receipt.saved, true);
      }
    }
  });

  test(
    'replacement installation never receives old config request lookup',
    () async {
      const store = SharedPanelActionStore();
      await store.add(actionRecord(kind: 'config_save'));
      final calls = <http.Request>[];
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          calls.add(request);
          return installationResponse('b' * 32);
        }),
      );
      addTearDown(api.close);
      await expectLater(
        PanelConfigManager(api).status(requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls.map((r) => r.url.path), ['/api/about/native/installation']);
      expect(await store.load(api.panelId), hasLength(1));
    },
  );

  test('same request ID in save and apply refuses ambiguous status', () async {
    const store = SharedPanelActionStore();
    await store.add(actionRecord(kind: 'config_save'));
    await store.add(actionRecord(kind: 'config_apply'));
    var calls = 0;
    final api = PanelApiClient(
      baseUrl: 'https://fls.example',
      actionStore: store,
      client: panelMockClient((_) async {
        calls++;
        return installationResponse();
      }),
    );
    addTearDown(api.close);
    await expectLater(
      PanelConfigManager(api).status(requestId),
      throwsA(isA<PanelApiException>()),
    );
    expect(calls, 0);
  });

  test(
    'legacy backend remains available without creating a false persistent index',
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
              'revision': 'b' * 64,
              'state': 'completed',
              'apply_status': 'succeeded',
              'reauth_required': false,
            }),
            200,
          );
        }),
      );
      addTearDown(api.close);
      await _write(api, 'config_save');
      expect(await store.load(api.panelId), isEmpty);
      expect(calls.last.headers['x-fls-installation'], isNull);
      expect((await PanelConfigManager(api).status(requestId)).saved, true);
      expect(calls.last.url.path, '/api/config/requests/$requestId');
    },
  );
}

class _DelayedConfigStore implements PanelActionStore {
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
