import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_online_source_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_control_recovery_test.dart'
    show recoveryControlApi, controlJson, controlPanel, controlSession;
import 'panel_time_recovery_test.dart' show TimeGateStore;

const sourceParent = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

Map<String, dynamic> sourceReceipt(String action) => {
  'request_id': requestId,
  'kind': 'online_script_source',
  'action': action,
  'state': 'recorded',
  'status': switch (action) {
    'source_save' => 'saved',
    'refresh' || 'refresh_retry' => 'accepted',
    'refresh_confirm' => 'confirmed',
    _ => 'repaired',
  },
  'refresh_request_id': switch (action) {
    'source_save' => null,
    'refresh' || 'refresh_retry' => requestId,
    _ => sourceParent,
  },
  'original_request_id': const {'source_save', 'refresh'}.contains(action)
      ? null
      : sourceParent,
  'code': switch (action) {
    'source_save' => 'source_saved',
    'refresh' => 'refresh_accepted',
    'refresh_retry' => 'retry_accepted',
    'refresh_confirm' => 'published',
    _ => 'receipt_recovered',
  },
};

PanelActionRecord sourceRecord() => PanelActionRecord(
  panelId: controlPanel,
  installationId: installationId,
  kind: 'online_script_source',
  requestId: requestId,
  createdAt: DateTime.utc(2026, 12, 1),
);

Future<Object?> dispatchSource(
  PanelApiClient api,
  String action, {
  void Function()? beforeSend,
  void Function()? onDispatch,
}) {
  final body = <String, Object?>{
    'request_id': requestId,
    'record_result': true,
    if (action == 'source_save') ...{
      'json_text': '[{"id":"private-source","link":"https://private.invalid"}]',
      'cache_revision': 'f' * 64,
    },
    if (const {'refresh', 'refresh_retry'}.contains(action))
      'proxy_id': 'private-proxy',
  };
  if (action == 'source_save') {
    return api.putJson(
      '/api/online-scripts/source',
      body,
      expectedInstallation: installationId,
      beforeSend: beforeSend,
      onDispatch: onDispatch,
    );
  }
  final path = action == 'refresh'
      ? '/api/online-scripts/refresh'
      : '/api/online-scripts/${action.replaceAll('_', '-')}/$sourceParent';
  return api.postJson(
    path,
    body,
    expectedInstallation: installationId,
    beforeSend: beforeSend,
    onDispatch: onDispatch,
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in PanelOnlineSourceReceipt.actions) {
    test('$action receipt distinguishes its original effect', () {
      final receipt = PanelOnlineSourceReceipt.fromJson(
        sourceReceipt(action),
        requestId,
      );
      expect(receipt.action, action);
      expect(receipt.requestId, requestId);
      expect(receipt.resultLabel, isNot(contains('仍未知')));
      expect(receipt.explanation, isNotEmpty);
      final parsed = PanelActionReceipt.fromJson({
        'ok': true,
        'receipt': sourceReceipt(action),
      }, sourceRecord());
      expect(parsed.onlineSource!.code, receipt.code);
      expect(parsed.saved, action == 'source_save' ? isTrue : isNull);
    });

    for (final conclusion in [
      ('unknown', 'unknown', 'interrupted'),
      ('recorded', 'unknown', 'operation_unavailable'),
      ('recorded', 'unknown', 'legacy_request_exists'),
      ('recorded', 'rejected', 'invalid_request'),
      ('recorded', 'rejected', 'not_found'),
      ('recorded', 'rejected', 'conflict'),
    ]) {
      test('$action accepts ${conclusion.$3} without inferring a save', () {
        final parsed = PanelActionReceipt.fromJson({
          'ok': true,
          'receipt': {
            ...sourceReceipt(action),
            'state': conclusion.$1,
            'status': conclusion.$2,
            'code': conclusion.$3,
          },
        }, sourceRecord());
        expect(parsed.saved, isNull);
        expect(
          parsed.state,
          conclusion.$2 == 'unknown' ? 'unknown' : 'recorded',
        );
      });
    }

    test(
      '$action records five fields before one write and rebuilds GET only',
      () async {
        const store = SharedPanelActionStore();
        var writes = 0;
        final api = recoveryControlApi((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          expect(request.method, action == 'source_save' ? 'PUT' : 'POST');
          writes++;
          final record = (await store.load(controlPanel)).single;
          expect(record.kind, 'online_script_source');
          expect(record.requestId, requestId);
          expect(record.toJson().keys.toSet(), {
            'panel_id',
            'installation_id',
            'kind',
            'request_id',
            'created_at',
          });
          expect(jsonEncode(record.toJson()), isNot(contains('private')));
          expect(request.headers['x-fls-installation'], installationId);
          expect(request.headers['x-csrf-token'], controlSession.csrfToken);
          expect((jsonDecode(request.body) as Map)['record_result'], isTrue);
          throw http.ClientException('lost after source effect');
        });
        await expectLater(
          dispatchSource(api, action),
          throwsA(isA<PanelApiException>()),
        );
        await expectLater(
          dispatchSource(api, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(writes, 1);
        api.close();
        final calls = <String>[];
        final rebuilt = recoveryControlApi((request) async {
          calls.add('${request.method} ${request.url.path}');
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          expect(request.headers['x-fls-installation'], installationId);
          return controlJson({'ok': true, 'receipt': sourceReceipt(action)});
        });
        addTearDown(rebuilt.close);
        final recovery = PanelActionRecoveryManager(rebuilt, store);
        final receipt = await recovery.query((await recovery.load()).single);
        expect(receipt.onlineSource!.action, action);
        expect(calls, [
          'GET /prefix/api/about/native/installation',
          'GET /prefix/api/online-scripts/source-action-requests/$requestId',
        ]);
        expect(writes, 1);
      },
    );

    for (final failure in [
      'absent',
      'save',
      'duplicate',
      'identity',
      'old',
      'full',
      'corrupt',
    ]) {
      test('$action $failure prevents any write', () async {
        if (failure == 'corrupt') {
          SharedPreferences.setMockInitialValues({
            SharedPanelActionStore.storageKey: '{broken',
          });
        } else if (failure == 'full') {
          SharedPreferences.setMockInitialValues({
            SharedPanelActionStore.storageKey: jsonEncode({
              'version': 1,
              'records': List.generate(
                500,
                (i) => PanelActionRecord(
                  panelId: controlPanel,
                  installationId: installationId,
                  kind: 'online_script_source',
                  requestId: i.toRadixString(16).padLeft(32, '0'),
                  createdAt: DateTime.utc(2026, 12, 1),
                ).toJson(),
              ),
            }),
          });
        }
        var writes = 0;
        final api = recoveryControlApi((request) async {
          if (request.method != 'GET') writes++;
          expect(request.url.path.endsWith('/installation'), isTrue);
          if (failure == 'old') return controlJson({'ok': false}, 404);
          return installationResponse(
            failure == 'identity' ? 'f' * 32 : installationId,
          );
        }, store: failure == 'absent' ? null : TimeGateStore(failure));
        addTearDown(api.close);
        await expectLater(
          dispatchSource(api, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(writes, 0);
      });
    }

    test(
      '$action lifecycle changes during phone persistence prevent dispatch',
      () async {
        final store = TimeGateStore('wait');
        var writes = 0;
        final api = recoveryControlApi((request) async {
          if (request.method != 'GET') writes++;
          expect(request.url.path.endsWith('/installation'), isTrue);
          return installationResponse();
        }, store: store);
        addTearDown(api.close);
        final pending = expectLater(
          dispatchSource(api, action),
          throwsA(isA<PanelApiException>()),
        );
        await store.entered.future;
        api.setMutationDispatchEnabled(false);
        store.release.complete();
        await pending;
        expect(writes, 0);
        expect(
          (await store.load(controlPanel)).single.kind,
          'online_script_source',
        );
      },
    );

    for (final status in [200, 401]) {
      test(
        '$action rejects installation late $status before cookies or CSRF',
        () async {
          final entered = Completer<void>(), reply = Completer<http.Response>();
          final api = recoveryControlApi((request) async {
            expect(request.method, 'GET');
            expect(request.url.path.endsWith('/installation'), isTrue);
            entered.complete();
            return reply.future;
          });
          addTearDown(api.close);
          final pending = expectLater(
            dispatchSource(api, action),
            throwsA(
              isA<PanelApiException>().having(
                (e) => e.statusCode,
                'ignored',
                isNull,
              ),
            ),
          );
          await entered.future;
          api.setMutationDispatchEnabled(false);
          reply.complete(
            http.Response.bytes(
              controlJson({
                if (status == 200)
                  ...jsonDecode(utf8.decode(installationResponse().bodyBytes))
                      as Map<String, dynamic>
                else
                  'ok': false,
                'csrf_token': 'late-source-csrf',
              }, status).bodyBytes,
              status,
              headers: {'set-cookie': 'fls_native_session=late-source'},
            ),
          );
          await pending;
          expect(api.sessionCredentials.cookie, controlSession.cookie);
          expect(api.sessionCredentials.csrfToken, controlSession.csrfToken);
          expect(
            await const SharedPanelActionStore().load(controlPanel),
            isEmpty,
          );
        },
      );

      test(
        '$action rejects streamed late $status while retaining original ID',
        () async {
          final entered = Completer<void>();
          final stream = StreamController<List<int>>(
            onListen: () => entered.complete(),
          );
          final api = PanelApiClient(
            baseUrl: controlPanel,
            credentials: controlSession,
            actionStore: const SharedPanelActionStore(),
            client: http_testing.MockClient.streaming((request, body) async {
              await body.drain<void>();
              if (request.url.path.endsWith('/installation')) {
                final response = installationResponse();
                return http.StreamedResponse(
                  Stream.value(response.bodyBytes),
                  200,
                );
              }
              return http.StreamedResponse(
                stream.stream,
                status,
                headers: {'set-cookie': 'fls_native_session=late-source'},
              );
            }),
          );
          addTearDown(api.close);
          final pending = expectLater(
            dispatchSource(api, action),
            throwsA(
              isA<PanelApiException>().having(
                (e) => e.statusCode,
                'ignored',
                isNull,
              ),
            ),
          );
          await entered.future;
          api.setMutationDispatchEnabled(false);
          stream.add(
            controlJson({
              'ok': status == 200,
              'receipt': sourceReceipt(action),
              'csrf_token': 'late-source-csrf',
            }, status).bodyBytes,
          );
          await stream.close();
          await pending;
          expect(api.sessionCredentials.cookie, controlSession.cookie);
          expect(api.sessionCredentials.csrfToken, controlSession.csrfToken);
          expect(
            (await const SharedPanelActionStore().load(
              controlPanel,
            )).single.kind,
            'online_script_source',
          );
        },
      );
    }
  }

  test(
    'confirmation preserves explicit not-published as a historical conclusion',
    () {
      final receipt = PanelOnlineSourceReceipt.fromJson({
        ...sourceReceipt('refresh_confirm'),
        'code': 'not_published',
      }, requestId);
      expect(receipt.status, 'confirmed');
      expect(receipt.resultLabel, '原核对当时未确认缓存发布');
    },
  );

  for (final action in PanelOnlineSourceReceipt.actions) {
    final corrupt = <String, Map<String, dynamic>>{
      'extra': {...sourceReceipt(action), 'private': 'no'},
      'missing': {...sourceReceipt(action)}..remove('code'),
      'id': {...sourceReceipt(action), 'request_id': sourceParent},
      'kind': {...sourceReceipt(action), 'kind': 'source_job'},
      'action': {...sourceReceipt(action), 'action': 'install'},
      'state': {...sourceReceipt(action), 'state': 'finished'},
      'status': {...sourceReceipt(action), 'status': 'succeeded'},
      'code': {...sourceReceipt(action), 'code': 'interrupted'},
      'link': {...sourceReceipt(action), 'original_request_id': requestId},
      'refresh': {...sourceReceipt(action), 'refresh_request_id': 'bad'},
      'source-save-code': {
        ...sourceReceipt(action),
        'status': 'accepted',
        'code': 'source_saved',
      },
    };
    for (final entry in corrupt.entries) {
      test('$action rejects ${entry.key} receipt corruption', () {
        expect(
          () => PanelOnlineSourceReceipt.fromJson(entry.value, requestId),
          throwsFormatException,
        );
      });
    }
  }

  for (final stage in ['installation', 'original']) {
    for (final status in [200, 401]) {
      test(
        'source $stage late $status cannot replace session or original result',
        () async {
          const store = SharedPanelActionStore();
          await store.add(sourceRecord());
          final entered = Completer<void>(), reply = Completer<http.Response>();
          final api = recoveryControlApi((request) async {
            expect(request.method, 'GET');
            if (stage == 'original' &&
                request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            expect(
              request.url.path.endsWith(
                stage == 'installation'
                    ? '/installation'
                    : '/source-action-requests/$requestId',
              ),
              isTrue,
            );
            entered.complete();
            return reply.future;
          });
          addTearDown(api.close);
          final pending = expectLater(
            PanelActionRecoveryManager(api, store).query(sourceRecord()),
            throwsA(
              isA<PanelApiException>().having(
                (e) => e.statusCode,
                'ignored',
                isNull,
              ),
            ),
          );
          await entered.future;
          api.setMutationDispatchEnabled(false);
          final body = stage == 'installation'
              ? jsonDecode(utf8.decode(installationResponse().bodyBytes))
                    as Map<String, dynamic>
              : {'ok': true, 'receipt': sourceReceipt('refresh')};
          reply.complete(
            http.Response.bytes(
              controlJson({
                ...body,
                'csrf_token': 'late-source-csrf',
              }, status).bodyBytes,
              status,
              headers: {'set-cookie': 'fls_native_session=late-source'},
            ),
          );
          await pending;
          expect(api.sessionCredentials.cookie, controlSession.cookie);
          expect(api.sessionCredentials.csrfToken, controlSession.csrfToken);
          expect(await store.load(controlPanel), hasLength(1));
        },
      );
    }
  }

  for (final boundary in ['identity', 'missing', 'corrupt', 'legacy']) {
    test(
      '$boundary original never falls back to current source or history',
      () async {
        const store = SharedPanelActionStore();
        await store.add(sourceRecord());
        var originals = 0;
        final api = recoveryControlApi((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return installationResponse(
              boundary == 'identity' ? 'f' * 32 : installationId,
            );
          }
          expect(
            request.url.path,
            '/prefix/api/online-scripts/source-action-requests/$requestId',
          );
          originals++;
          return controlJson({'ok': false}, boundary == 'corrupt' ? 503 : 404);
        });
        addTearDown(api.close);
        await expectLater(
          PanelActionRecoveryManager(api, store).query(sourceRecord()),
          throwsA(isA<PanelApiException>()),
        );
        expect(originals, boundary == 'identity' ? 0 : 1);
        expect(await store.load(controlPanel), hasLength(1));
      },
    );
  }
}
