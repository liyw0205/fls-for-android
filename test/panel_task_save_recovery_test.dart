import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_task_draft.dart';
import 'package:fls_for_android/models/panel_task_save.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_tasks_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_test_http.dart';

Map<String, Object?> taskSaveReceipt({
  String action = 'create',
  String id = requestId,
  bool? saved = true,
  String state = 'recorded',
  String reload = 'succeeded',
  String code = 'saved',
}) => {
  'request_id': id,
  'kind': 'task_save',
  'action': action,
  'task_id': action == 'create' ? id : 'daily',
  'state': state,
  'saved': saved,
  'reload_status': reload,
  'code': code,
};

Future<Map<String, dynamic>> submitTaskSave(
  PanelTasksManager manager,
  String action,
) {
  final draft = PanelTaskDraft.fromTask({
    'name': 'Private task',
    'command': 'python private.py',
    'env': {'SECRET': 'private-value'},
    'config_path': 'private/path',
  });
  return action == 'create'
      ? manager.createTask(draft, requestId: requestId)
      : manager.updateTask(
          'daily',
          draft,
          expectedUpdatedAt: 'private-revision',
          requestId: requestId,
        );
}

http.Response _json(Object? body, [int status = 200]) =>
    utf8Response(jsonEncode(body), status);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in ['create', 'edit']) {
    test(
      '$action lost response reconstructs original receipt with five identity fields',
      () async {
        const store = SharedPanelActionStore();
        final calls = <http.Request>[];
        http.Client client() => panelMockClient((request) async {
          calls.add(request);
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path == '/api/task-save/capabilities') {
            return _json({'ok': true, 'task_save_receipts': 1});
          }
          if (request.method != 'GET') {
            expect(
              (await store.load('https://fls.example')).single.kind,
              'task_save',
            );
            expect(request.method, action == 'create' ? 'POST' : 'PUT');
            expect(request.headers['x-fls-installation'], installationId);
            final body = jsonDecode(request.body) as Map;
            expect(body['record_result'], true);
            expect(body['request_id'], requestId);
            throw http.ClientException('reply lost');
          }
          expect(request.url.path, '/api/task/save-requests/$requestId');
          return _json({
            'ok': true,
            'receipt': taskSaveReceipt(action: action),
          });
        });
        final first = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        await expectLater(
          submitTaskSave(PanelTasksManager(first), action),
          throwsA(isA<PanelApiException>()),
        );
        first.close();
        final next = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        addTearDown(next.close);
        final manager = PanelTasksManager(next);
        final receipt = await manager.queryTaskSave(requestId);
        expect(receipt.action, action);
        expect(receipt.saved, true);
        expect(receipt.reloadStatus, 'succeeded');
        await expectLater(
          submitTaskSave(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(calls.where((r) => r.method != 'GET'), hasLength(1));
        final raw = (await SharedPreferences.getInstance()).getString(
          SharedPanelActionStore.storageKey,
        )!;
        final record =
            ((jsonDecode(raw) as Map)['records'] as List).single as Map;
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
          'Private task',
          'private.py',
          'SECRET',
          'private-value',
          'private/path',
          'private-revision',
          'daily',
        ]) {
          expect(raw, isNot(contains(private)));
        }
      },
    );

    for (final status in [401, 404, 409, 503]) {
      test(
        '$action original query HTTP$status never falls back to live tasks or resubmits',
        () async {
          const store = SharedPanelActionStore();
          await store.add(actionRecord(kind: 'task_save'));
          final calls = <http.Request>[];
          final api = PanelApiClient(
            baseUrl: 'https://fls.example',
            actionStore: store,
            client: panelMockClient((request) async {
              calls.add(request);
              if (request.url.path.endsWith('/installation')) {
                return installationResponse();
              }
              expect(request.method, 'GET');
              expect(request.url.path, '/api/task/save-requests/$requestId');
              return _json({'ok': false}, status);
            }),
          );
          addTearDown(api.close);
          await expectLater(
            PanelTasksManager(api).queryTaskSave(requestId),
            throwsA(isA<PanelApiException>()),
          );
          expect(calls, hasLength(2));
          expect(await store.load(api.panelId), hasLength(1));
        },
      );
    }

    test(
      '$action capability 404 alone preserves legacy save protocol',
      () async {
        const store = SharedPanelActionStore();
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            if (request.url.path == '/api/task-save/capabilities') {
              return _json({'ok': false}, 404);
            }
            expect(request.method, action == 'create' ? 'POST' : 'PUT');
            final body = jsonDecode(request.body) as Map;
            expect(body.containsKey('record_result'), false);
            if (action == 'edit') expect(body.containsKey('request_id'), false);
            return _json({
              'ok': true,
              'task': {'id': 'daily'},
            });
          }),
        );
        addTearDown(api.close);
        await submitTaskSave(PanelTasksManager(api), action);
        expect(await store.load(api.panelId), isEmpty);
      },
    );

    for (final stage in ['capability', 'index']) {
      test(
        '$action $stage wait rejects dispatch after short background',
        () async {
          final store = _DelayedStore(delay: stage == 'index');
          final entered = Completer<void>(), release = Completer<void>();
          var mutations = 0;
          final api = PanelApiClient(
            baseUrl: 'https://fls.example',
            actionStore: store,
            client: panelMockClient((request) async {
              if (request.url.path.endsWith('/installation')) {
                return installationResponse();
              }
              if (request.url.path == '/api/task-save/capabilities') {
                if (stage == 'capability') {
                  entered.complete();
                  await release.future;
                }
                return _json({'ok': true, 'task_save_receipts': 1});
              }
              mutations++;
              return _json({'ok': true});
            }),
          );
          addTearDown(api.close);
          final operation = submitTaskSave(PanelTasksManager(api), action);
          final expected = expectLater(
            operation,
            throwsA(isA<PanelApiException>()),
          );
          await (stage == 'capability' ? entered.future : store.entered.future);
          api.setMutationDispatchEnabled(false);
          api.setMutationDispatchEnabled(true);
          if (stage == 'capability') {
            release.complete();
          } else {
            store.release.complete();
          }
          await expected;
          expect(mutations, 0);
          expect(store.records, hasLength(stage == 'index' ? 1 : 0));
        },
      );
    }
  }

  for (final status in [401, 403, 405, 503]) {
    test(
      'capability HTTP$status blocks mutation without legacy fallback',
      () async {
        final calls = <http.Request>[];
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: const SharedPanelActionStore(),
          client: panelMockClient((request) async {
            calls.add(request);
            return _json({'ok': false}, status);
          }),
        );
        addTearDown(api.close);
        await expectLater(
          submitTaskSave(PanelTasksManager(api), 'create'),
          throwsA(isA<PanelApiException>()),
        );
        expect(calls.single.method, 'GET');
        expect(calls.single.url.path, '/api/task-save/capabilities');
      },
    );
  }

  for (final value in [null, true, '1', 0, 2]) {
    test('invalid capability $value blocks all mutation', () async {
      final calls = <http.Request>[];
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          calls.add(request);
          return _json({'ok': true, 'task_save_receipts': value});
        }),
      );
      addTearDown(api.close);
      await expectLater(
        submitTaskSave(PanelTasksManager(api), 'create'),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls, hasLength(1));
    });
  }

  test(
    'damaged local index and unavailable installation prevent all sends',
    () async {
      SharedPreferences.setMockInitialValues({
        SharedPanelActionStore.storageKey: '{preserve',
      });
      var sends = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path == '/api/task-save/capabilities') {
            return _json({'ok': true, 'task_save_receipts': 1});
          }
          sends++;
          return _json({'ok': true});
        }),
      );
      addTearDown(api.close);
      await expectLater(
        submitTaskSave(PanelTasksManager(api), 'create'),
        throwsA(isA<PanelApiException>()),
      );
      expect(sends, 0);
      expect(
        (await SharedPreferences.getInstance()).getString(
          SharedPanelActionStore.storageKey,
        ),
        '{preserve',
      );
    },
  );

  test(
    'changed or ambiguous installation never queries original task id',
    () async {
      const store = SharedPanelActionStore();
      await store.add(actionRecord(kind: 'task_save'));
      var calls = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          calls++;
          return installationResponse('b' * 32);
        }),
      );
      addTearDown(api.close);
      await expectLater(
        PanelTasksManager(api).queryTaskSave(requestId),
        throwsA(isA<PanelApiException>()),
      );
      await store.add(
        PanelActionRecord(
          panelId: api.panelId,
          installationId: 'b' * 32,
          kind: 'task_save',
          requestId: requestId,
          createdAt: DateTime.utc(2026),
        ),
      );
      await expectLater(
        PanelTasksManager(api).queryTaskSave(requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(calls, 1);
    },
  );

  test(
    'strict DTO distinguishes saved checkpoint from final reload and rejects private or contradictory fields',
    () {
      for (final saved in [null, true]) {
        final receipt = PanelTaskSaveReceipt.fromJson(
          taskSaveReceipt(
            saved: saved,
            state: 'unknown',
            reload: 'unknown',
            code: 'interrupted',
          ),
          requestId,
        );
        expect(receipt.saved, saved);
        expect(receipt.state, 'unknown');
      }
      for (final code in ['conflict', 'missing', 'invalid']) {
        expect(
          PanelTaskSaveReceipt.fromJson(
            taskSaveReceipt(saved: false, reload: 'not_attempted', code: code),
            requestId,
          ).saved,
          false,
        );
      }
      for (final changed in <Map<String, Object?>>[
        {'saved': 'true'},
        {'saved': 1},
        {'state': 'prepared'},
        {'code': 'other'},
        {'task_id': 'wrong'},
        {'task_id': ''},
        {'reload_status': 'unknown'},
        {'saved': false},
        {'task': {}},
        {'env': {}},
        {'signature': 'a' * 64},
        {'request_id': 'b' * 32},
        {'kind': 'task'},
        {'command': 'private'},
      ]) {
        expect(
          () => PanelTaskSaveReceipt.fromJson({
            ...taskSaveReceipt(),
            ...changed,
          }, requestId),
          throwsFormatException,
        );
      }
      final action = PanelActionReceipt.fromJson({
        'ok': true,
        'receipt': taskSaveReceipt(reload: 'failed', code: 'reload_failed'),
      }, actionRecord(kind: 'task_save'));
      expect(action.saved, true);
      expect(action.reloadRequired, true);
      expect(action.results, isEmpty);
    },
  );
}

class _DelayedStore implements PanelActionStore {
  _DelayedStore({required this.delay});
  final bool delay;
  final entered = Completer<void>(), release = Completer<void>();
  final records = <PanelActionRecord>[];
  @override
  Future<bool> add(PanelActionRecord record) async {
    records.add(record);
    if (delay) {
      entered.complete();
      await release.future;
    }
    return true;
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) async => records;
  @override
  Future<void> remove(PanelActionRecord record) async => records.remove(record);
}
