import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_script_file_receipt.dart';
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

Map<String, Object?> scriptFileReceipt({
  String action = 'edit',
  String id = requestId,
  String state = 'recorded',
  bool? saved = true,
  bool? changed = true,
  String? code,
}) => {
  'request_id': id,
  'kind': 'script_file',
  'action': action,
  'state': state,
  'saved': saved,
  'changed': changed,
  'code':
      code ??
      (action.startsWith('create_')
          ? 'created'
          : action == 'delete'
          ? 'deleted'
          : 'saved'),
};

Future<void> submitScriptFile(
  PanelScriptFilesManager manager,
  String action, {
  void Function()? beforeDispatch,
}) async {
  if (action.startsWith('create_')) {
    await manager.createFile(
      path: 'private/path',
      kind: action.substring(7),
      content: '',
      requestId: requestId,
      beforeDispatch: beforeDispatch,
    );
  } else if (action == 'edit') {
    await manager.saveFile(
      path: 'private/path',
      content: 'private-content',
      revision: 'a' * 64,
      requestId: requestId,
      beforeDispatch: beforeDispatch,
    );
  } else {
    await manager.deleteFile(
      path: 'private/path',
      revision: 'a' * 64,
      confirmReferences: true,
      requestId: requestId,
      beforeDispatch: beforeDispatch,
    );
  }
}

http.Response _json(Object? body, [int status = 200]) =>
    utf8Response(jsonEncode(body), status);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in ['create_file', 'create_directory', 'edit', 'delete']) {
    test(
      '$action stores only identity before dispatch and recovers after reconstruction without replay',
      () async {
        const store = SharedPanelActionStore();
        final calls = <http.Request>[];
        http.Client client() => panelMockClient((request) async {
          calls.add(request);
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path.endsWith('/capabilities')) {
            return _json({'ok': true, 'script_file_receipts': 1});
          }
          if (request.method != 'GET') {
            expect(
              (await store.load('https://fls.example')).single.kind,
              'script_file',
            );
            expect(
              request.method,
              action.startsWith('create_')
                  ? 'POST'
                  : action == 'edit'
                  ? 'PUT'
                  : 'DELETE',
            );
            expect(request.headers['x-fls-installation'], installationId);
            expect(
              jsonDecode(request.body),
              containsPair('record_result', true),
            );
            expect(
              jsonDecode(request.body),
              containsPair('request_id', requestId),
            );
            throw http.ClientException('reply lost');
          }
          expect(
            request.url.path,
            '/api/script-file-actions/requests/$requestId',
          );
          expect(request.url.query, isEmpty);
          return _json({
            'ok': true,
            'receipt': scriptFileReceipt(action: action),
          });
        });
        final first = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: client(),
        );
        await expectLater(
          submitScriptFile(PanelScriptFilesManager(first), action),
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
        final receipt = await manager.queryFileAction(requestId);
        expect(receipt.action, action);
        expect(receipt.saved, true);
        await expectLater(
          submitScriptFile(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(calls.where((r) => r.method != 'GET'), hasLength(1));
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
          'private/path',
          'private-content',
          'revision',
          'a' * 64,
        ]) {
          expect(raw, isNot(contains(secret)));
        }
      },
    );

    for (final stage in ['capability', 'index', 'view_index']) {
      test(
        '$action cancelled while awaiting $stage never dispatches',
        () async {
          final store = _DelayedStore(delay: stage != 'capability');
          final entered = Completer<void>(), release = Completer<void>();
          var writes = 0;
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
                return _json({'ok': true, 'script_file_receipts': 1});
              }
              writes++;
              return _json({'ok': true});
            }),
          );
          addTearDown(api.close);
          var current = true;
          final expected = expectLater(
            submitScriptFile(
              PanelScriptFilesManager(api),
              action,
              beforeDispatch: () {
                if (!current) {
                  throw const PanelApiException('File page replaced');
                }
              },
            ),
            throwsA(isA<PanelApiException>()),
          );
          await (stage != 'capability' ? store.entered.future : entered.future);
          if (stage == 'view_index') {
            current = false;
          } else {
            api.setMutationDispatchEnabled(false);
            api.setMutationDispatchEnabled(true);
          }
          if (stage != 'capability') {
            store.release.complete();
          } else {
            release.complete();
          }
          await expected;
          expect(writes, 0);
          expect(store.records, hasLength(stage != 'capability' ? 1 : 0));
        },
      );
    }
  }
  for (final status in [401, 403, 405, 503]) {
    test('capability HTTP$status never downgrades or dispatches', () async {
      var writes = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          if (request.method != 'GET') writes++;
          return _json({'ok': false}, status);
        }),
      );
      addTearDown(api.close);
      await expectLater(
        submitScriptFile(PanelScriptFilesManager(api), 'delete'),
        throwsA(isA<PanelApiException>()),
      );
      expect(writes, 0);
    });
  }
  for (final capability in [true, 1.0, '1', 0, null]) {
    test('rejects malformed capability $capability', () async {
      var writes = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          if (request.method != 'GET') writes++;
          return _json({'ok': true, 'script_file_receipts': capability});
        }),
      );
      addTearDown(api.close);
      await expectLater(
        submitScriptFile(PanelScriptFilesManager(api), 'edit'),
        throwsA(isA<PanelApiException>()),
      );
      expect(writes, 0);
    });
  }
  test(
    'missing installation identity prevents new file protocol writes',
    () async {
      var writes = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/capabilities')) {
            return _json({'ok': true, 'script_file_receipts': 1});
          }
          if (request.method != 'GET') writes++;
          return _json({'ok': false}, 404);
        }),
      );
      addTearDown(api.close);
      await expectLater(
        submitScriptFile(PanelScriptFilesManager(api), 'delete'),
        throwsA(isA<PanelApiException>()),
      );
      expect(writes, 0);
    },
  );
  test('replacement installation does not query old file receipt', () async {
    const store = SharedPanelActionStore();
    await store.add(actionRecord(kind: 'script_file'));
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
      PanelScriptFilesManager(api).queryFileAction(requestId),
      throwsA(isA<PanelApiException>()),
    );
    expect(calls, hasLength(1));
  });
  for (final action in ['create_file', 'create_directory', 'edit', 'delete']) {
    test('strict seven field $action DTO and shared recovery adapter', () {
      final row = scriptFileReceipt(action: action);
      final receipt = PanelActionReceipt.fromJson({
        'ok': true,
        'receipt': row,
      }, actionRecord(kind: 'script_file'));
      expect(receipt.scriptFile!.action, action);
      expect(receipt.results, isEmpty);
      for (final bad in [
        {...row, 'path': 'private/path'},
        {...row, 'request_id': 'b' * 32},
        {...row, 'kind': 'task'},
        {...row, 'saved': 1},
        {...row, 'changed': 1},
        {...row, 'state': 'unknown'},
        {...row, 'code': 'unexpected'},
        {...row, 'saved': false},
        {...row, 'action': 'rename'},
        if (action != 'edit') {...row, 'changed': false},
      ]) {
        expect(
          () => PanelScriptFileReceipt.fromJson(bad, requestId),
          throwsFormatException,
        );
      }
    });
  }
  test('no-op, rejection and unknown remain distinct original conclusions', () {
    expect(
      PanelScriptFileReceipt.fromJson(
        scriptFileReceipt(changed: false),
        requestId,
      ).changed,
      false,
    );
    for (final code in PanelScriptFileReceipt.rejections) {
      expect(
        PanelScriptFileReceipt.fromJson(
          scriptFileReceipt(saved: false, changed: false, code: code),
          requestId,
        ).saved,
        false,
      );
    }
    final unknown = scriptFileReceipt(
      state: 'unknown',
      saved: null,
      changed: null,
      code: 'interrupted',
    );
    expect(PanelScriptFileReceipt.fromJson(unknown, requestId).saved, isNull);
    expect(
      () => PanelScriptFileReceipt.fromJson({
        ...unknown,
        'changed': false,
      }, requestId),
      throwsFormatException,
    );
  });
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
