import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_global_env_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_test_http.dart';

Map<String, Object?> envMutation(String action) => {
  'action': action,
  'request_id': requestId,
  'version': 'a' * 64,
  if (action == 'new' || action == 'edit') ...{
    'key': 'PRIVATE_KEY',
    'value': 'private-value',
  },
  if (action == 'edit' || action == 'delete') 'original_key': 'PRIVATE_KEY',
  if (action == 'replace') 'env_text': 'PRIVATE_KEY="private-value"',
  if (action == 'import') ...{
    'items': <String>['private-task::PRIVATE_KEY'],
    'sources': <String, String>{'private-task::PRIVATE_KEY': 'b' * 64},
    'overwrite': false,
  },
};

Map<String, dynamic> envReceipt({
  String action = 'edit',
  bool completed = true,
}) => {
  'request_id': requestId,
  'kind': 'global_env',
  'action': action,
  'state': completed ? 'recorded' : 'unknown',
  'saved': completed ? true : null,
  'results': <Object?>[],
  'changed_count': completed ? 2 : null,
  'skipped_count': completed ? 1 : null,
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in ['new', 'edit', 'delete', 'replace', 'import']) {
    test(
      '$action survives reconstruction with only five identity fields and no replay',
      () async {
        final calls = <http.Request>[];
        final recordedBeforePost = <List<PanelActionRecord>>[];
        http.Client client() => panelMockClient((request) async {
          calls.add(request);
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.method == 'POST') {
            recordedBeforePost.add(
              await SharedPanelActionStore().load('https://fls.example'),
            );
            throw http.ClientException('lost reply');
          }
          return utf8Response(
            jsonEncode({'ok': true, 'receipt': envReceipt(action: action)}),
            200,
          );
        });
        final first = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: const SharedPanelActionStore(),
          client: client(),
        );
        await expectLater(
          PanelGlobalEnvManager(first).mutate(envMutation(action)),
          throwsA(isA<PanelApiException>()),
        );
        first.close();
        expect(recordedBeforePost.single.single.kind, 'global_env');
        final second = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: const SharedPanelActionStore(),
          client: client(),
        );
        addTearDown(second.close);
        final recovery = PanelActionRecoveryManager(
          second,
          const SharedPanelActionStore(),
        );
        final records = await recovery.load();
        expect(records.single.kind, 'global_env');
        expect(
          await PanelGlobalEnvManager(second).canRetryRequest(requestId),
          isFalse,
        );
        final result = await recovery.query(records.single);
        expect(result.saved, isTrue);
        expect(result.state, 'recorded');
        expect(result.action, action);
        expect(result.results, isEmpty);
        expect(calls.last.url.path, '/api/env/action-requests/$requestId');
        expect(calls.last.headers['x-fls-installation'], installationId);
        await expectLater(
          PanelGlobalEnvManager(second).mutate(envMutation(action)),
          throwsA(isA<PanelApiException>()),
        );
        expect(calls.where((call) => call.method == 'POST'), hasLength(1));
        final local = (await SharedPreferences.getInstance()).getString(
          SharedPanelActionStore.storageKey,
        )!;
        final row =
            ((jsonDecode(local) as Map)['records'] as List).single as Map;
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
        for (final private in [
          'PRIVATE_KEY',
          'private-value',
          'private-task',
          'a' * 64,
          'b' * 64,
        ]) {
          expect(local, isNot(contains(private)));
        }
      },
    );
  }

  test('aggregate receipts reject invented successes and nonempty targets', () {
    final record = actionRecord(kind: 'global_env');
    final valid = envReceipt();
    for (final row in [
      {...valid, 'saved': false},
      {...valid, 'saved': null},
      {...valid, 'state': 'unknown'},
      {...valid, 'action': 'run'},
      {...valid, 'changed_count': -1},
      {...valid, 'skipped_count': '1'},
      {
        ...valid,
        'results': [
          {'target_id': 'PRIVATE_KEY', 'status': 'succeeded'},
        ],
      },
      {...envReceipt(completed: false), 'changed_count': 2},
    ]) {
      expect(
        () => PanelActionReceipt.fromJson({'ok': true, 'receipt': row}, record),
        throwsFormatException,
      );
    }
    expect(
      PanelActionReceipt.fromJson({
        'ok': true,
        'receipt': envReceipt(completed: false),
      }, record).saved,
      isNull,
    );
  });

  for (final status in [401, 404, 409, 503]) {
    test(
      'HTTP $status preserves global env record and sends GET only',
      () async {
        const store = SharedPanelActionStore();
        final record = actionRecord(kind: 'global_env');
        await store.add(record);
        final calls = <http.Request>[];
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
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
          PanelActionRecoveryManager(api, store).query(record),
          throwsA(isA<PanelApiException>()),
        );
        expect(calls.every((call) => call.method == 'GET'), isTrue);
        expect(await store.load(api.panelId), hasLength(1));
      },
    );
  }

  test(
    'stored env status uses original receipt and never the current-value endpoint',
    () async {
      const store = SharedPanelActionStore();
      await store.add(actionRecord(kind: 'global_env'));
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
            jsonEncode({'ok': true, 'receipt': envReceipt(completed: false)}),
            200,
          );
        }),
      );
      addTearDown(api.close);
      expect(
        (await PanelGlobalEnvManager(api).status(requestId)).saved,
        isNull,
      );
      expect(calls.map((call) => call.url.path), [
        '/api/about/native/installation',
        '/api/env/action-requests/$requestId',
      ]);
    },
  );

  test(
    'corrupt phone storage prevents env mutation and preserves bytes',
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
        PanelGlobalEnvManager(api).mutate(envMutation('new')),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls.every((call) => call.method == 'GET'), isTrue);
      expect(
        (await SharedPreferences.getInstance()).getString(
          SharedPanelActionStore.storageKey,
        ),
        '{preserve',
      );
    },
  );

  for (final transition in ['pause', 'pause-resume', 'close']) {
    test('$transition while env index saves prevents delayed POST', () async {
      final store = _DelayedEnvStore();
      var posts = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          if (request.method == 'POST') posts++;
          return installationResponse();
        }),
      );
      final operation = PanelGlobalEnvManager(api).mutate(envMutation('new'));
      final failure = expectLater(operation, throwsA(isA<PanelApiException>()));
      await store.entered.future;
      if (transition == 'close') {
        api.close();
      } else {
        api.setMutationDispatchEnabled(false);
        if (transition == 'pause-resume') api.setMutationDispatchEnabled(true);
      }
      store.release.complete();
      await failure;
      expect(posts, 0);
      expect(store.records.single.kind, 'global_env');
      api.close();
    });
  }
}

class _DelayedEnvStore implements PanelActionStore {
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
