import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_script_file.dart';
import 'package:fls_for_android/models/panel_script_rename_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_script_files_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_test_http.dart';

const renameOperationId = '33333333333333333333333333333333';

Map<String, Object?> renameReceipt({
  String id = requestId,
  String action = 'resume',
  String? operationId,
  String state = 'recorded',
  bool? saved = true,
  String reload = 'succeeded',
  String? code,
}) => {
  'request_id': id,
  'kind': 'script_rename',
  'operation_id': operationId ?? (action == 'rename' ? id : renameOperationId),
  'action': action,
  'state': state,
  'saved': saved,
  'reload_status': reload,
  'code': code ?? PanelScriptRenameReceipt.success[action],
};

Map<String, Object?> renameOperation({
  String id = renameOperationId,
  String status = 'tasks_saved',
  bool finished = false,
}) => {
  'id': id,
  'source': 'private/source.py',
  'destination': 'private/destination.py',
  'status': status,
  'finished': finished,
  'reload_available': !finished,
  'actual': {
    'source_exists': false,
    'destination_exists': true,
    'tasks': [
      {'task_id': 'private-task', 'state': 'updated'},
    ],
  },
};

Future<void> submitRename(
  PanelScriptFilesManager manager,
  String action, {
  void Function()? beforeDispatch,
  String? expectedInstallation,
}) async {
  if (action == 'rename') {
    await manager.renameFile(
      path: 'private/source.py',
      newName: 'destination.py',
      revision: 'a' * 64,
      operationId: requestId,
      references: const [
        PanelScriptRenameReferenceUpdate(
          taskId: 'private-task',
          command: 'private-command',
          configPath: 'private-config',
        ),
      ],
      beforeDispatch: beforeDispatch,
    );
  } else {
    await manager.recoverRename(
      operationId: renameOperationId,
      action: action,
      requestId: requestId,
      expectedInstallation: expectedInstallation,
      beforeDispatch: beforeDispatch,
    );
  }
}

http.Response renameJson(Object? body, [int status = 200]) =>
    utf8Response(jsonEncode(body), status);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in PanelScriptRenameReceipt.success.keys) {
    test('$action validates successful response identity and action', () async {
      for (final mismatch in ['none', 'action', 'operation']) {
        SharedPreferences.setMockInitialValues({});
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: const SharedPanelActionStore(),
          client: panelMockClient((request) async {
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (request.url.path.endsWith('/capabilities')) {
              return renameJson({'ok': true, 'script_rename_receipts': 1});
            }
            final row = renameReceipt(action: action);
            if (mismatch == 'action') {
              row['action'] = action == 'resume' ? 'reload' : 'resume';
            }
            if (mismatch == 'operation') row['operation_id'] = 'f' * 32;
            return renameJson({
              'ok': true,
              'receipt': row,
              'operation': renameOperation(
                id: action == 'rename' ? requestId : renameOperationId,
              ),
            });
          }),
        );
        try {
          final future = submitRename(PanelScriptFilesManager(api), action);
          if (mismatch == 'none') {
            await future;
          } else {
            await expectLater(future, throwsA(isA<PanelApiException>()));
          }
        } finally {
          api.close();
        }
      }
    });
    test(
      '$action stores five fields before POST, reconstructs and never replays',
      () async {
        const store = SharedPanelActionStore();
        final calls = <http.Request>[];
        http.Client client() => panelMockClient((request) async {
          calls.add(request);
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path.endsWith('/capabilities')) {
            expect(request.url.path, '/api/script-rename-actions/capabilities');
            return renameJson({'ok': true, 'script_rename_receipts': 1});
          }
          if (request.method == 'POST') {
            final record = (await store.load('https://fls.example')).single;
            expect(record.kind, 'script_rename');
            expect(record.requestId, requestId);
            expect(request.headers['x-fls-installation'], installationId);
            final body = jsonDecode(request.body) as Map;
            expect(body['request_id'], requestId);
            expect(body['record_result'], true);
            expect(
              request.url.path,
              action == 'rename'
                  ? '/api/scripts/rename'
                  : '/api/scripts/rename/$renameOperationId/recovery',
            );
            throw http.ClientException('reply lost');
          }
          expect(
            request.url.path,
            '/api/script-rename-actions/requests/$requestId',
          );
          expect(request.url.query, isEmpty);
          expect(request.headers['x-fls-installation'], installationId);
          return renameJson({
            'ok': true,
            'receipt': renameReceipt(action: action),
          });
        });
        final first = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        await expectLater(
          submitRename(PanelScriptFilesManager(first), action),
          throwsA(isA<PanelApiException>()),
        );
        first.close();
        final next = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        addTearDown(next.close);
        final manager = PanelScriptFilesManager(next);
        expect((await manager.queryRenameAction(requestId)).action, action);
        await expectLater(
          submitRename(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(calls.where((r) => r.method == 'POST'), hasLength(1));
        final raw = (await SharedPreferences.getInstance()).getString(
          SharedPanelActionStore.storageKey,
        )!;
        final rows = (jsonDecode(raw) as Map)['records'] as List;
        expect(
          (rows.single as Map).keys,
          unorderedEquals([
            'panel_id',
            'installation_id',
            'kind',
            'request_id',
            'created_at',
          ]),
        );
        for (final secret in [
          'private/source.py',
          'destination.py',
          'private-task',
          'private-command',
          'private-config',
          'revision',
          'a' * 64,
          renameOperationId,
        ]) {
          expect(raw, isNot(contains(secret)));
        }
      },
    );

    for (final stage in ['capability', 'index', 'view_index']) {
      test('$action invalidated during $stage does not POST', () async {
        final store = _DelayedStore(stage != 'capability');
        final entered = Completer<void>(), release = Completer<void>();
        var writes = 0, current = true;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (request.url.path.endsWith('/capabilities')) {
              if (stage == 'capability') {
                entered.complete();
                await release.future;
              }
              return renameJson({'ok': true, 'script_rename_receipts': 1});
            }
            writes++;
            return renameJson({'ok': true});
          }),
        );
        addTearDown(api.close);
        final expected = expectLater(
          submitRename(
            PanelScriptFilesManager(api),
            action,
            beforeDispatch: () {
              if (!current) throw const PanelApiException('stale page');
            },
          ),
          throwsA(isA<PanelApiException>()),
        );
        await (stage == 'capability' ? entered.future : store.entered.future);
        if (stage == 'view_index') {
          current = false;
        } else {
          api.setMutationDispatchEnabled(false);
          api.setMutationDispatchEnabled(true);
        }
        if (stage == 'capability') {
          release.complete();
        } else {
          store.release.complete();
        }
        await expected;
        expect(writes, 0);
      });
    }

    for (final result in [
      'success',
      'reload_failed',
      'unknown',
      ...PanelScriptRenameReceipt.rejections,
    ]) {
      test(
        '$action strictly accepts $result and rejects contradictory states',
        () {
          final row = renameReceipt(
            action: action,
            state: result == 'unknown' ? 'unknown' : 'recorded',
            saved: result == 'unknown'
                ? null
                : ['success', 'reload_failed'].contains(result),
            reload: result == 'unknown'
                ? 'unknown'
                : result == 'success'
                ? 'succeeded'
                : result == 'reload_failed'
                ? 'failed'
                : 'not_attempted',
            code: result == 'unknown'
                ? 'interrupted'
                : result == 'success'
                ? null
                : result,
          );
          final dto = PanelScriptRenameReceipt.fromJson(row, requestId);
          expect(dto.action, action);
          final generic = PanelActionReceipt.fromJson({
            'ok': true,
            'receipt': row,
          }, actionRecord(kind: 'script_rename'));
          expect(generic.scriptRename!.code, dto.code);
          for (final invalid in [
            {...row, 'saved': 1},
            {...row, 'state': 'completed'},
            {...row, 'reload_status': true},
            {...row, 'path': 'private-path'},
            {...row, 'request_id': renameOperationId},
            {...row, 'operation_id': 'invalid'},
            {...row, 'code': 'invented'},
            {...row}..remove('saved'),
          ]) {
            expect(
              () => PanelScriptRenameReceipt.fromJson(invalid, requestId),
              throwsFormatException,
            );
          }
        },
      );
    }
  }

  for (final status in [400, 401, 403, 409, 503]) {
    test('capability HTTP$status never downgrades or writes', () async {
      var writes = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          if (request.method == 'POST') writes++;
          return renameJson({'ok': false}, status);
        }),
      );
      addTearDown(api.close);
      await expectLater(
        submitRename(PanelScriptFilesManager(api), 'rename'),
        throwsA(isA<PanelApiException>()),
      );
      expect(writes, 0);
    });
  }
  for (final value in [true, 0, 2, '1', null]) {
    test(
      'invalid capability value $value refuses downgrade and POST',
      () async {
        var posts = 0;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: const SharedPanelActionStore(),
          client: panelMockClient((request) async {
            if (request.method == 'POST') posts++;
            return renameJson({'ok': true, 'script_rename_receipts': value});
          }),
        );
        addTearDown(api.close);
        await expectLater(
          submitRename(PanelScriptFilesManager(api), 'rename'),
          throwsA(isA<PanelApiException>()),
        );
        expect(posts, 0);
      },
    );
  }
  for (final action in ['rename', 'resume', 'rollback']) {
    test(
      'only capability404 permits legacy $action without receipt metadata',
      () async {
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: const SharedPanelActionStore(),
          client: panelMockClient((request) async {
            if (request.method == 'GET') return renameJson({'ok': false}, 404);
            final body = jsonDecode(request.body) as Map;
            expect(body.containsKey('record_result'), false);
            expect(body.containsKey('request_id'), false);
            return renameJson({
              'ok': true,
              'operation': renameOperation(
                id: action == 'rename' ? requestId : renameOperationId,
              ),
            });
          }),
        );
        addTearDown(api.close);
        final manager = PanelScriptFilesManager(api);
        await submitRename(manager, action);
        expect(manager.usesRenameReceipts(requestId), false);
      },
    );
  }
  test(
    'history installation binds inspect and explicit recovery, changed identity never dispatches',
    () async {
      const store = SharedPanelActionStore();
      var posts = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse('f' * 32);
          }
          if (request.url.path.endsWith('/capabilities')) {
            return renameJson({'ok': true, 'script_rename_receipts': 1});
          }
          if (request.method == 'POST') posts++;
          expect(request.headers['x-fls-installation'], installationId);
          return renameJson({'ok': true, 'operation': renameOperation()});
        }),
      );
      addTearDown(api.close);
      final manager = PanelScriptFilesManager(api);
      await manager.fetchRenameOperation(
        renameOperationId,
        expectedInstallation: installationId,
      );
      await expectLater(
        submitRename(manager, 'resume', expectedInstallation: installationId),
        throwsA(isA<PanelApiException>()),
      );
      expect(posts, 0);
      expect(await store.load(api.panelId), isEmpty);
    },
  );
  test(
    'current operation rejects invalid optional reload capability and mismatched identity',
    () async {
      expect(
        () => PanelScriptRenameOperation.fromJson({
          ...renameOperation(),
          'reload_available': 1,
        }),
        throwsFormatException,
      );
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        client: panelMockClient(
          (_) async => renameJson({
            'ok': true,
            'operation': renameOperation(id: requestId),
          }),
        ),
      );
      addTearDown(api.close);
      await expectLater(
        PanelScriptFilesManager(api).fetchRenameOperation(renameOperationId),
        throwsA(isA<PanelApiException>()),
      );
    },
  );
}

class _DelayedStore implements PanelActionStore {
  _DelayedStore(this.delay);
  final bool delay;
  final entered = Completer<void>(), release = Completer<void>();
  final rows = <PanelActionRecord>[];
  @override
  Future<bool> add(PanelActionRecord record) async {
    rows.add(record);
    if (delay) {
      entered.complete();
      await release.future;
    }
    return true;
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) async => rows;
  @override
  Future<void> remove(PanelActionRecord record) async => rows.remove(record);
}
