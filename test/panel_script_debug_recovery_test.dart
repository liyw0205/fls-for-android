import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_script_debug_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_script_debug_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_control_recovery_test.dart'
    show recoveryControlApi, controlJson, controlPanel, controlSession;
import 'panel_time_recovery_test.dart' show TimeGateStore;

const debugTarget = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
Map<String, dynamic> debugCapabilities() => {
  'ok': true,
  'capabilities': {
    'version': 1,
    'original_results': true,
    'actions': ['start', 'stop'],
    'max_records': 4096,
    'max_record_bytes': 16384,
    'automatic_expiry': false,
  },
};

Map<String, dynamic> debugReceipt(
  String action, {
  String id = requestId,
  String? target,
  String state = 'recorded',
  String status = 'accepted',
  String? code,
}) => {
  'request_id': id,
  'kind': 'script_debug',
  'action': action,
  'state': state,
  'status': status,
  'debug_id': target ?? (action == 'start' ? id : debugTarget),
  'code': code ?? (action == 'start' ? 'start_accepted' : 'stop_requested'),
};

PanelActionRecord debugRecord([String id = requestId]) => PanelActionRecord(
  panelId: controlPanel,
  installationId: installationId,
  kind: 'script_debug',
  requestId: id,
  createdAt: DateTime.utc(2026, 12, 1),
);

http.Response? debugProtocolRead(http.Request request) {
  if (request.url.path.endsWith('/installation')) return installationResponse();
  if (request.url.path.endsWith('/debug-action-capabilities')) {
    return controlJson(debugCapabilities());
  }
  return null;
}

Future<Object?> submitDebug(
  PanelScriptDebugManager manager,
  String action, {
  String id = requestId,
  void Function()? beforeDispatch,
}) => action == 'start'
    ? manager.start(
        path: 'private/demo.py',
        requestId: id,
        beforeDispatch: beforeDispatch,
      )
    : manager.stop(debugTarget, requestId: id, beforeDispatch: beforeDispatch);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in ['start', 'stop']) {
    test(
      '$action persists only five fields before sole POST and rebuilds only original GET',
      () async {
        const store = SharedPanelActionStore();
        var posts = 0;
        final api = recoveryControlApi((request) async {
          final read = debugProtocolRead(request);
          if (read != null) return read;
          expect(request.method, 'POST');
          posts++;
          final saved = (await store.load(controlPanel)).single;
          expect(saved.kind, 'script_debug');
          expect(saved.requestId, requestId);
          expect(saved.toJson().keys.toSet(), {
            'panel_id',
            'installation_id',
            'kind',
            'request_id',
            'created_at',
          });
          expect(jsonEncode(saved.toJson()), isNot(contains('private')));
          expect(request.headers['x-fls-installation'], installationId);
          final body = jsonDecode(request.body) as Map;
          expect(body['record_result'], isTrue);
          expect(body['request_id'], requestId);
          if (action == 'stop') {
            expect(body.keys.toSet(), {'record_result', 'request_id'});
          }
          throw http.ClientException('lost after debug effect');
        });
        final manager = PanelScriptDebugManager(api);
        await expectLater(
          submitDebug(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(manager.dispatchAttempted(requestId), isTrue);
        await expectLater(submitDebug(manager, action), throwsStateError);
        api.close();
        final calls = <String>[];
        final rebuilt = recoveryControlApi((request) async {
          calls.add('${request.method} ${request.url.path}');
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          expect(request.headers['x-fls-installation'], installationId);
          return controlJson({'ok': true, 'receipt': debugReceipt(action)});
        });
        addTearDown(rebuilt.close);
        final receipt = await PanelScriptDebugManager(
          rebuilt,
        ).original(requestId);
        expect(receipt.action, action);
        expect(receipt.status, 'accepted');
        expect(calls, [
          'GET /prefix/api/about/native/installation',
          'GET /prefix/api/scripts/debug-action-requests/$requestId',
        ]);
        expect(posts, 1);
        expect((await store.load(controlPanel)).single.requestId, requestId);
      },
    );

    for (final failure in [
      'absent',
      'save',
      'duplicate',
      'identity',
      'old_identity',
      'full',
      'corrupt',
    ]) {
      test(
        '$action $failure blocks dispatch and prevents reuse of the same ID',
        () async {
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
                  (i) => debugRecord(
                    i.toRadixString(16).padLeft(32, '0'),
                  ).toJson(),
                ),
              }),
            });
          }
          var posts = 0;
          final api = recoveryControlApi(
            (request) async {
              if (request.url.path.endsWith('/installation')) {
                return failure == 'old_identity'
                    ? controlJson({'ok': false}, 404)
                    : failure == 'identity'
                    ? controlJson({'ok': false}, 503)
                    : installationResponse();
              }
              if (request.url.path.endsWith('/debug-action-capabilities')) {
                return controlJson(debugCapabilities());
              }
              posts++;
              throw StateError('must not send');
            },
            store: failure == 'absent'
                ? null
                : {'full', 'corrupt'}.contains(failure)
                ? const SharedPanelActionStore()
                : TimeGateStore(failure),
          );
          addTearDown(api.close);
          final manager = PanelScriptDebugManager(api);
          await expectLater(
            submitDebug(manager, action),
            throwsA(isA<PanelApiException>()),
          );
          await expectLater(submitDebug(manager, action), throwsStateError);
          expect(manager.dispatchAttempted(requestId), isFalse);
          expect(posts, 0);
        },
      );
    }

    for (final boundary in ['manager', 'api', 'view']) {
      test(
        '$action $boundary invalidation while saving retains ID with zero POST',
        () async {
          final gate = TimeGateStore('wait');
          var posts = 0, visible = true;
          final api = recoveryControlApi((request) async {
            final read = debugProtocolRead(request);
            if (read != null) return read;
            posts++;
            throw StateError('must not send');
          }, store: gate);
          addTearDown(api.close);
          final manager = PanelScriptDebugManager(api);
          final pending = expectLater(
            submitDebug(
              manager,
              action,
              beforeDispatch: () {
                if (!visible) throw const PanelApiException('view replaced');
              },
            ),
            throwsA(isA<PanelApiException>()),
          );
          await gate.entered.future;
          if (boundary == 'manager') manager.invalidate();
          if (boundary == 'api') api.setMutationDispatchEnabled(false);
          if (boundary == 'view') visible = false;
          gate.release.complete();
          await pending;
          expect(posts, 0);
          expect(manager.dispatchAttempted(requestId), isFalse);
          expect((await gate.load(controlPanel)).single.requestId, requestId);
        },
      );
    }
  }

  for (final status in [401, 403, 404, 503]) {
    test('capability $status never downgrades to an unrecorded POST', () async {
      var posts = 0;
      final api = recoveryControlApi((request) async {
        if (request.method == 'POST') posts++;
        return controlJson({
          'ok': false,
          'msg': 'capability unavailable',
        }, status);
      });
      addTearDown(api.close);
      final manager = PanelScriptDebugManager(api);
      await expectLater(
        submitDebug(manager, 'start'),
        throwsA(
          isA<PanelApiException>().having(
            (e) => e.statusCode,
            'status',
            status,
          ),
        ),
      );
      expect(posts, 0);
      expect(await const SharedPanelActionStore().load(controlPanel), isEmpty);
    });
  }
  for (final malformed in ['version', 'actions', 'expiry', 'extra', 'size']) {
    test('malformed $malformed capabilities prevent POST', () async {
      final value = debugCapabilities();
      final caps = value['capabilities'] as Map;
      switch (malformed) {
        case 'version':
          caps['version'] = 1.0;
        case 'actions':
          caps['actions'] = ['start', 'start'];
        case 'expiry':
          caps['automatic_expiry'] = true;
        case 'extra':
          caps['extra'] = true;
        case 'size':
          caps['max_record_bytes'] = 16384.0;
      }
      final api = recoveryControlApi((request) async {
        expect(request.method, 'GET');
        return controlJson(value);
      });
      addTearDown(api.close);
      await expectLater(
        submitDebug(PanelScriptDebugManager(api), 'stop'),
        throwsA(isA<PanelApiException>()),
      );
    });
  }

  test(
    'receipt parser rejects extra fields, mismatched IDs and contradictory conclusions',
    () {
      for (final value in [
        {...debugReceipt('start'), 'path': 'private.py'},
        {...debugReceipt('start'), 'request_id': debugTarget},
        {...debugReceipt('start'), 'debug_id': debugTarget},
        {...debugReceipt('stop'), 'debug_id': requestId},
        {...debugReceipt('start'), 'code': 'stop_requested'},
        {...debugReceipt('stop'), 'state': 'unknown'},
        {...debugReceipt('stop'), 'kind': 'environment'},
        {...debugReceipt('stop'), 'debug_id': null},
      ]) {
        expect(
          () => PanelScriptDebugReceipt.fromJson(value, requestId),
          throwsFormatException,
        );
      }
      for (final action in ['start', 'stop']) {
        expect(
          PanelScriptDebugReceipt.fromJson(
            debugReceipt(
              action,
              state: 'unknown',
              status: 'unknown',
              code: 'interrupted',
            ),
            requestId,
          ).status,
          'unknown',
        );
        expect(
          PanelScriptDebugReceipt.fromJson(
            debugReceipt(
              action,
              status: 'unknown',
              code: 'operation_unavailable',
            ),
            requestId,
          ).state,
          'recorded',
        );
      }
    },
  );

  for (final status in [200, 401]) {
    test(
      'late $status from a capability lookup is rejected after session invalidation',
      () async {
        final response = Completer<http.Response>(),
            entered = Completer<void>();
        var posts = 0;
        final api = recoveryControlApi((request) async {
          if (request.method == 'POST') posts++;
          entered.complete();
          return response.future;
        });
        addTearDown(api.close);
        final pending = expectLater(
          submitDebug(PanelScriptDebugManager(api), 'start'),
          throwsA(
            isA<PanelApiException>().having(
              (e) => e.statusCode,
              'ignored status',
              isNull,
            ),
          ),
        );
        await entered.future;
        api.setMutationDispatchEnabled(false);
        response.complete(
          controlJson(
            status == 200 ? debugCapabilities() : {'ok': false},
            status,
          ),
        );
        await pending;
        expect(posts, 0);
        expect(
          await const SharedPanelActionStore().load(controlPanel),
          isEmpty,
        );
      },
    );
  }

  for (final phase in ['submit', 'original']) {
    for (final action in ['start', 'stop']) {
      for (final status in [200, 401]) {
        test(
          '$action $phase ignores installation late $status before accepting session fields',
          () async {
            if (phase == 'original') {
              await const SharedPanelActionStore().add(debugRecord());
            }
            final response = Completer<http.Response>(),
                entered = Completer<void>();
            final calls = <String>[];
            final api = recoveryControlApi((request) async {
              calls.add('${request.method} ${request.url.path}');
              if (request.url.path.endsWith('/debug-action-capabilities')) {
                return controlJson(debugCapabilities());
              }
              expect(request.url.path.endsWith('/installation'), isTrue);
              entered.complete();
              return response.future;
            });
            addTearDown(api.close);
            final manager = PanelScriptDebugManager(api);
            final pending = expectLater(
              phase == 'submit'
                  ? submitDebug(manager, action)
                  : manager.original(requestId),
              throwsA(
                isA<PanelApiException>().having(
                  (e) => e.statusCode,
                  'ignored response',
                  isNull,
                ),
              ),
            );
            await entered.future;
            manager.invalidate();
            final body = controlJson({
              if (status == 200)
                ...jsonDecode(utf8.decode(installationResponse().bodyBytes))
                    as Map<String, dynamic>
              else
                'ok': false,
              'csrf_token': 'stale-installation-csrf',
            }, status).bodyBytes;
            response.complete(
              http.Response.bytes(
                body,
                status,
                headers: {
                  'set-cookie': 'fls_native_session=stale-installation',
                },
              ),
            );
            await pending;
            expect(api.sessionCredentials.cookie, controlSession.cookie);
            expect(api.sessionCredentials.csrfToken, controlSession.csrfToken);
            expect(calls.where((call) => call.startsWith('POST')), isEmpty);
            expect(
              calls.where((call) => call.contains('/debug-action-requests/')),
              isEmpty,
            );
            expect(
              await const SharedPanelActionStore().load(controlPanel),
              hasLength(phase == 'original' ? 1 : 0),
            );
          },
        );
      }
    }
  }

  test(
    'changed installation and missing originals never query mutable history',
    () async {
      await const SharedPanelActionStore().add(debugRecord());
      for (final changed in [true, false]) {
        var originals = 0;
        final api = recoveryControlApi((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return installationResponse(changed ? 'f' * 32 : installationId);
          }
          expect(
            request.url.path.endsWith('/debug-action-requests/$requestId'),
            isTrue,
          );
          originals++;
          return controlJson({
            'ok': false,
            'code': 'debug_receipt_missing',
          }, 404);
        });
        await expectLater(
          PanelActionRecoveryManager(
            api,
            const SharedPanelActionStore(),
          ).query(debugRecord()),
          throwsA(isA<PanelApiException>()),
        );
        expect(originals, changed ? 0 : 1);
        api.close();
      }
    },
  );
}
