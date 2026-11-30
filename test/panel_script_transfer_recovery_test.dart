import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/models/panel_script_transfer_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_script_import_manager.dart';
import 'package:fls_for_android/services/panel_script_pull_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_test_http.dart';

Map<String, Object?> transferReceipt({
  String transport = 'file',
  String action = 'start',
  String state = 'recorded',
  String status = 'completed',
  String code = 'published',
  String? jobId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
}) => {
  'request_id': requestId,
  'kind': 'script_transfer',
  'transport': transport,
  'action': action,
  'state': state,
  'status': status,
  'job_id': jobId,
  'code': code,
};

http.Response transferCapabilities() => _json({
  'ok': true,
  'capabilities': {
    'version': 1,
    'original_results': true,
    'transports': ['file', 'repo', 'import'],
    'actions': ['start', 'cancel'],
    'max_records': 4096,
    'max_record_bytes': 16384,
    'automatic_expiry': false,
  },
});

http.Response _json(Object? value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final transport in ['file', 'repo', 'import']) {
    for (final action in ['start', 'cancel']) {
      test(
        '$transport $action records before POST and recovers without replay',
        () async {
          const store = SharedPanelActionStore();
          final temporary = await Directory.systemTemp.createTemp('transfer-');
          addTearDown(() => temporary.delete(recursive: true));
          final file = File('${temporary.path}/private.py');
          await file.writeAsString('private script bytes');
          final calls = <http.Request>[];
          final api = PanelApiClient(
            baseUrl: 'https://fls.example',
            actionStore: store,
            client: panelMockClient((request) async {
              calls.add(request);
              if (request.url.path.endsWith('/installation')) {
                return installationResponse();
              }
              if (request.url.path.endsWith('/transfer-action-capabilities')) {
                return transferCapabilities();
              }
              expect(request.headers['x-fls-installation'], installationId);
              if (request.method == 'POST') {
                final records = await store.load('https://fls.example');
                expect(records.single.kind, 'script_transfer');
                expect(records.single.requestId, requestId);
                if (transport == 'import' && action == 'start') {
                  expect(
                    request.body,
                    contains('name="record_result"\r\n\r\ntrue'),
                  );
                  expect(request.body, contains('private script bytes'));
                } else {
                  expect(
                    jsonDecode(request.body),
                    containsPair('record_result', true),
                  );
                  expect(
                    jsonDecode(request.body),
                    containsPair('request_id', requestId),
                  );
                }
                throw http.ClientException('reply lost after dispatch');
              }
              expect(
                request.url.path,
                '/api/scripts/transfer-action-requests/$requestId',
              );
              expect(request.url.query, isEmpty);
              return _json({
                'ok': true,
                'receipt': transferReceipt(
                  transport: transport,
                  action: action,
                  status: action == 'cancel' ? 'accepted' : 'completed',
                  code: action == 'cancel' ? 'cancel_requested' : 'published',
                ),
              });
            }),
          );
          addTearDown(api.close);
          final pulls = PanelScriptPullManager(api);
          final imports = PanelScriptImportManager(api);
          Future<void> submit() async {
            if (action == 'cancel') {
              if (transport == 'import') {
                await imports.cancel('a' * 32, requestId: requestId);
              } else {
                await pulls.cancel(
                  'a' * 32,
                  kind: transport,
                  requestId: requestId,
                );
              }
            } else if (transport == 'import') {
              await imports.submit(
                filePath: file.path,
                filename: 'private.py',
                path: 'private/target.py',
                requestId: requestId,
                onProgress: (_, _) {},
              );
            } else if (transport == 'repo') {
              await pulls.submitRepository(
                url: 'https://git.example/private.git',
                path: 'private/repo',
                requestId: requestId,
              );
            } else {
              await pulls.submitFile(
                url: 'https://files.example/private.py',
                path: 'private/target.py',
                requestId: requestId,
              );
            }
          }

          await expectLater(submit(), throwsA(isA<PanelApiException>()));
          // Reconstruct the recovery manager without relying on mutable job history.
          final recovery = PanelActionRecoveryManager(api, store);
          final record = (await recovery.load()).single;
          final original = (await recovery.query(record)).scriptTransfer!;
          expect(original.transport, transport);
          expect(original.action, action);
          expect(
            original.status,
            action == 'cancel' ? 'accepted' : 'completed',
          );
          await expectLater(submit(), throwsA(isA<PanelApiException>()));
          expect(calls.where((call) => call.method == 'POST'), hasLength(1));
          expect(record.toJson().keys.toSet(), {
            'panel_id',
            'installation_id',
            'kind',
            'request_id',
            'created_at',
          });
          expect(jsonEncode(record.toJson()), isNot(contains('private')));
        },
      );
    }
  }

  test(
    'strict original DTO rejects extra fields and contradictory outcomes',
    () {
      for (final change in <Map<String, Object?>>[
        {'path': 'private.py'},
        {'kind': 'script_file'},
        {'request_id': 'b' * 32},
        {'job_id': null},
        {'job_id': '../bad'},
        {'state': 'unknown'},
        {'status': 'accepted'},
        {'action': 'cancel'},
        {'code': 'anything'},
        {'transport': 'other'},
        {'status': 'failed', 'code': 'clone_failed'},
      ]) {
        expect(
          () => PanelScriptTransferReceipt.fromJson({
            ...transferReceipt(),
            ...change,
          }, requestId),
          throwsFormatException,
        );
      }
      final prepared = PanelScriptTransferReceipt.fromJson(
        transferReceipt(
          state: 'unknown',
          status: 'unknown',
          code: 'interrupted',
          jobId: null,
        ),
        requestId,
      );
      expect(prepared.status, 'unknown');
      final frozenUnknown = PanelScriptTransferReceipt.fromJson(
        transferReceipt(status: 'unknown', code: 'publish_unknown'),
        requestId,
      );
      expect(frozenUnknown.state, 'recorded');
      expect(frozenUnknown.resultLabel, contains('未知'));
      final cancellation = PanelScriptTransferReceipt.fromJson(
        transferReceipt(
          action: 'cancel',
          status: 'accepted',
          code: 'cancel_requested',
        ),
        requestId,
      );
      expect(cancellation.resultLabel, contains('受理'));
      expect(cancellation.resultLabel, isNot(contains('已停止')));
    },
  );

  for (final transport in ['file', 'repo', 'import']) {
    for (final stage in ['capability', 'identity', 'journal']) {
      for (final transition in ['background', 'switch', 'close']) {
        test(
          '$transport $transition during $stage never sends a POST',
          () async {
            final store = _ControlledStore(delay: stage == 'journal');
            final entered = Completer<void>(), release = Completer<void>();
            var posts = 0, allowed = true;
            final temporary = await Directory.systemTemp.createTemp(
              'transfer-wait-',
            );
            addTearDown(() => temporary.delete(recursive: true));
            final file = File('${temporary.path}/small.py');
            await file.writeAsBytes([1]);
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: store,
              client: panelMockClient((request) async {
                final identity = request.url.path.endsWith('/installation');
                if ((stage == 'identity' && identity) ||
                    (stage == 'capability' &&
                        request.url.path.endsWith(
                          '/transfer-action-capabilities',
                        ))) {
                  entered.complete();
                  await release.future;
                }
                if (identity) return installationResponse();
                if (request.method == 'POST') posts++;
                return transferCapabilities();
              }),
            );
            addTearDown(api.close);
            void check() {
              if (!allowed) throw const PanelApiException('Page replaced');
            }

            Future<Object?> submit() => switch (transport) {
              'file' => PanelScriptPullManager(api).submitFile(
                url: 'https://files.example/a.py',
                path: 'a.py',
                requestId: requestId,
                beforeDispatch: check,
              ),
              'repo' => PanelScriptPullManager(api).submitRepository(
                url: 'https://git.example/r.git',
                path: 'repo',
                requestId: requestId,
                beforeDispatch: check,
              ),
              _ => PanelScriptImportManager(api).submit(
                filePath: file.path,
                filename: 'small.py',
                path: 'small.py',
                requestId: requestId,
                onProgress: (_, _) => fail('Stale upload progressed'),
                beforeDispatch: check,
              ),
            };
            final result = expectLater(
              submit(),
              throwsA(isA<PanelApiException>()),
            );
            await (stage == 'journal' ? store.entered.future : entered.future)
                .timeout(const Duration(seconds: 5));
            switch (transition) {
              case 'background':
                api.setMutationDispatchEnabled(false);
              case 'switch':
                allowed = false;
              case 'close':
                api.close();
            }
            if (stage == 'journal') {
              store.release.complete();
            } else {
              release.complete();
            }
            await result;
            expect(posts, 0);
            expect(store.records, hasLength(stage == 'journal' ? 1 : 0));
          },
        );
      }
    }
  }

  for (final status in [401, 403, 503]) {
    test('capability HTTP$status never downgrades or uploads', () async {
      var posts = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: _ControlledStore(),
        client: panelMockClient((request) async {
          if (request.method == 'POST') posts++;
          return _json({'ok': false}, status);
        }),
      );
      addTearDown(api.close);
      await expectLater(
        PanelScriptPullManager(api).submitFile(
          url: 'https://files.example/a.py',
          path: 'a.py',
          requestId: requestId,
        ),
        throwsA(
          isA<PanelApiException>().having(
            (e) => e.statusCode,
            'status',
            status,
          ),
        ),
      );
      expect(posts, 0);
    });
  }

  test('multipart journal failure prevents all network upload bytes', () async {
    final temporary = await Directory.systemTemp.createTemp(
      'transfer-store-fail-',
    );
    addTearDown(() => temporary.delete(recursive: true));
    final file = File('${temporary.path}/small.py');
    await file.writeAsBytes([1, 2, 3]);
    var posts = 0;
    final api = PanelApiClient(
      baseUrl: 'https://fls.example',
      actionStore: _ControlledStore(fail: true),
      client: panelMockClient((request) async {
        if (request.method == 'POST') posts++;
        if (request.url.path.endsWith('/installation')) {
          return installationResponse();
        }
        return transferCapabilities();
      }),
    );
    addTearDown(api.close);
    await expectLater(
      PanelScriptImportManager(api).submit(
        filePath: file.path,
        filename: 'small.py',
        path: 'small.py',
        requestId: requestId,
        onProgress: (_, _) => fail('Unrecorded upload progressed'),
      ),
      throwsA(isA<PanelApiException>()),
    );
    expect(posts, 0);
  });

  for (final status in [200, 401]) {
    for (final transition in ['background', 'login', 'switch']) {
      for (final multipart in [false, true]) {
        test(
          '${multipart ? 'multipart' : 'JSON'} stale HTTP$status after $transition cannot replace session or report 401',
          () async {
            final temporary = await Directory.systemTemp.createTemp(
              'transfer-reply-',
            );
            addTearDown(() => temporary.delete(recursive: true));
            final file = File('${temporary.path}/small.py');
            await file.writeAsBytes([1]);
            final entered = Completer<void>(), release = Completer<void>();
            var current = true;
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: _ControlledStore(),
              credentials: const PanelSessionCredentials(
                cookie: 'session=original',
                csrfToken: 'csrf-original',
              ),
              client: panelMockClient((request) async {
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                if (request.url.path.endsWith(
                  '/transfer-action-capabilities',
                )) {
                  return transferCapabilities();
                }
                if (request.url.path == '/api/auth/session') {
                  return utf8Response(
                    jsonEncode({
                      'ok': true,
                      'authenticated': true,
                      'csrf_token': 'csrf-new',
                    }),
                    200,
                    headers: {'set-cookie': 'session=new; HttpOnly'},
                  );
                }
                entered.complete();
                await release.future;
                return utf8Response(
                  '{"ok":false,"csrf_token":"csrf-stale"}',
                  status,
                  headers: {'set-cookie': 'session=stale; HttpOnly'},
                );
              }),
            );
            addTearDown(api.close);
            void check() {
              if (!current) throw const PanelApiException('Page replaced');
            }

            final operation = multipart
                ? PanelScriptImportManager(api).submit(
                    filePath: file.path,
                    filename: 'small.py',
                    path: 'small.py',
                    requestId: requestId,
                    onProgress: (_, _) {},
                    beforeDispatch: check,
                  )
                : PanelScriptPullManager(api).submitFile(
                    url: 'https://files.example/a.py',
                    path: 'a.py',
                    requestId: requestId,
                    beforeDispatch: check,
                  );
            final result = expectLater(
              operation,
              throwsA(
                isA<PanelApiException>().having(
                  (e) => e.statusCode,
                  'stale status',
                  isNull,
                ),
              ),
            );
            await entered.future.timeout(const Duration(seconds: 5));
            if (transition == 'background') {
              api.setMutationDispatchEnabled(false);
            }
            if (transition == 'switch') current = false;
            if (transition == 'login') await api.authenticate('new-token');
            release.complete();
            await result;
            expect(
              api.sessionCredentials.cookie,
              transition == 'login' ? 'session=new' : 'session=original',
            );
            expect(
              api.sessionCredentials.csrfToken,
              transition == 'login' ? 'csrf-new' : 'csrf-original',
            );
          },
        );
      }
    }
  }
}

class _ControlledStore implements PanelActionStore {
  _ControlledStore({this.delay = false, this.fail = false});
  final bool delay;
  final bool fail;
  final entered = Completer<void>(), release = Completer<void>();
  final records = <PanelActionRecord>[];
  @override
  Future<bool> add(PanelActionRecord record) async {
    if (fail) throw StateError('storage unavailable');
    if (records.any((row) => row.sameRequest(record))) return false;
    if (delay) {
      entered.complete();
      await release.future;
    }
    records.add(record);
    return true;
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) async =>
      List.of(records);
  @override
  Future<void> remove(PanelActionRecord record) async => records.remove(record);
}
