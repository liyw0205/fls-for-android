import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_control_manager.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_control_test.dart' show controlInfo, controlReceipt;
import 'panel_test_http.dart';

const controlPanel = 'https://control.example/prefix';
const controlSession = PanelSessionCredentials(
  cookie: 'fls_native_session=control-recovery',
  csrfToken: 'control-csrf',
);

http.Response controlJson(Object? body, [int status = 200]) =>
    utf8Response(jsonEncode(body), status);

PanelApiClient recoveryControlApi(
  Future<http.Response> Function(http.Request) handler, {
  PanelActionStore? store = const SharedPanelActionStore(),
}) => PanelApiClient(
  baseUrl: controlPanel,
  credentials: controlSession,
  actionStore: store,
  client: panelMockClient(handler),
);

PanelActionRecord controlRecord([String id = requestId]) => PanelActionRecord(
  panelId: controlPanel,
  installationId: installationId,
  kind: 'panel_control',
  requestId: id,
  createdAt: DateTime.utc(2026, 12, 1),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in ['restart', 'stop']) {
    test('$action persists before sole POST and rebuilds GET only', () async {
      const store = SharedPanelActionStore();
      var posts = 0;
      late String id;
      final first = recoveryControlApi((request) async {
        if (request.url.path.endsWith('/installation')) {
          return installationResponse();
        }
        if (request.url.path.endsWith('/info')) {
          return controlJson(controlInfo());
        }
        expect(request.method, 'POST');
        posts++;
        id = (jsonDecode(request.body) as Map)['request_id'] as String;
        final record = (await store.load(controlPanel)).single;
        expect(record.requestId, id);
        expect(record.kind, 'panel_control');
        expect(record.toJson().keys.toSet(), {
          'panel_id',
          'installation_id',
          'kind',
          'request_id',
          'created_at',
        });
        expect(request.headers['x-fls-installation'], installationId);
        expect(request.headers['x-csrf-token'], controlSession.csrfToken);
        throw http.ClientException('reply lost after control accepted');
      });
      final manager = PanelControlManager(first);
      await manager.fetchInfo();
      final operation = manager.prepare(action);
      await expectLater(
        manager.submit(operation),
        throwsA(isA<PanelApiException>()),
      );
      expect(operation.submitted, isTrue);
      await expectLater(manager.submit(operation), throwsStateError);
      first.close();
      final calls = <String>[];
      final rebuilt = recoveryControlApi((request) async {
        calls.add('${request.method} ${request.url.path}');
        expect(request.method, 'GET');
        if (request.url.path.endsWith('/installation')) {
          return installationResponse();
        }
        expect(request.headers['x-fls-installation'], installationId);
        return controlJson(
          controlReceipt(
            id,
            action: action,
            phase: action == 'restart' ? 'start_requested' : 'owner_released',
            status: 'dispatched',
          ),
        );
      });
      addTearDown(rebuilt.close);
      final recovery = PanelActionRecoveryManager(rebuilt, store);
      final result = await recovery.query((await recovery.load()).single);
      expect(
        result.state,
        action == 'restart' ? 'start_requested' : 'owner_released',
      );
      expect(result.control!.status, 'dispatched');
      expect(calls, [
        'GET /prefix/api/about/native/installation',
        'GET /prefix/api/about/native/control-requests/$id',
      ]);
      expect(posts, 1);
      expect((await recovery.load()).single.requestId, id);
    });

    for (final failure in [
      'absent',
      'save',
      'duplicate',
      'identity',
      'old',
      'full',
      'corrupt',
    ]) {
      test(
        '$action $failure prevents dispatch and never repeats attempted ID',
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
                  (i) => controlRecord(
                    i.toRadixString(16).padLeft(32, '0'),
                  ).toJson(),
                ),
              }),
            });
          }
          final store = _ControlStore(failure);
          var posts = 0;
          final api = recoveryControlApi(
            (request) async {
              if (request.url.path.endsWith('/info')) {
                return controlJson(controlInfo());
              }
              if (request.url.path.endsWith('/installation')) {
                return failure == 'old'
                    ? controlJson({'ok': false}, 404)
                    : failure == 'identity'
                    ? controlJson({'ok': false}, 503)
                    : installationResponse();
              }
              posts++;
              throw StateError('must not send control');
            },
            store: failure == 'absent'
                ? null
                : {'full', 'corrupt'}.contains(failure)
                ? const SharedPanelActionStore()
                : store,
          );
          addTearDown(api.close);
          final manager = PanelControlManager(api);
          await manager.fetchInfo();
          final operation = manager.prepare(action);
          await expectLater(
            manager.submit(operation),
            throwsA(isA<PanelApiException>()),
          );
          expect(operation.submitted, isFalse);
          await expectLater(manager.submit(operation), throwsStateError);
          expect(posts, 0);
        },
      );
    }
  }

  for (final boundary in [
    'background',
    'close',
    'page',
    'invalidate',
    'session',
  ]) {
    test(
      '$boundary while saving keeps record and prevents control dispatch',
      () async {
        final store = _ControlStore('wait');
        var current = true, posts = 0;
        final api = recoveryControlApi((request) async {
          if (request.url.path.endsWith('/info')) {
            return controlJson(controlInfo());
          }
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path.endsWith('/auth/session')) {
            return controlJson({'ok': false}, 401);
          }
          posts++;
          throw StateError('must not dispatch');
        }, store: store);
        addTearDown(api.close);
        final manager = PanelControlManager(api);
        await manager.fetchInfo();
        final operation = manager.prepare('restart');
        final pending = expectLater(
          manager.submit(
            operation,
            beforeDispatch: () {
              if (!current) throw const PanelApiException('page replaced');
            },
          ),
          throwsA(isA<PanelApiException>()),
        );
        await store.entered.future;
        switch (boundary) {
          case 'background':
            api.setMutationDispatchEnabled(false);
          case 'close':
            api.close();
          case 'page':
            current = false;
          case 'invalidate':
            manager.invalidate();
          case 'session':
            await expectLater(
              api.authenticate('replacement'),
              throwsA(isA<PanelApiException>()),
            );
        }
        store.release.complete(true);
        await pending;
        expect(posts, 0);
        expect(operation.submitted, isFalse);
        expect(store.records.single.requestId, operation.requestId);
      },
    );
  }

  test('same operation cannot race while its identity is loading', () async {
    final identity = Completer<http.Response>();
    var posts = 0;
    final api = recoveryControlApi((request) async {
      if (request.url.path.endsWith('/info')) return controlJson(controlInfo());
      if (request.url.path.endsWith('/installation')) return identity.future;
      posts++;
      final id = (jsonDecode(request.body) as Map)['request_id'] as String;
      return controlJson(controlReceipt(id));
    });
    addTearDown(api.close);
    final manager = PanelControlManager(api);
    await manager.fetchInfo();
    final operation = manager.prepare('restart');
    final pending = manager.submit(operation);
    await expectLater(manager.submit(operation), throwsStateError);
    identity.complete(installationResponse());
    await pending;
    expect(posts, 1);
  });

  for (final failure in [
    '401',
    '403',
    '404',
    '503',
    'changed',
    'old',
    'wrong-id',
  ]) {
    test(
      'recovery $failure preserves record without info/history/POST',
      () async {
        const store = SharedPanelActionStore();
        final record = controlRecord();
        await store.add(record);
        var queries = 0;
        final api = recoveryControlApi((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return failure == 'old'
                ? controlJson({'ok': false}, 404)
                : installationResponse(
                    failure == 'changed' ? 'f' * 32 : installationId,
                  );
          }
          queries++;
          expect(
            request.url.path,
            '/prefix/api/about/native/control-requests/$requestId',
          );
          return failure == 'wrong-id'
              ? controlJson(controlReceipt('f' * 32))
              : controlJson({'ok': false}, int.parse(failure));
        });
        addTearDown(api.close);
        await expectLater(
          PanelActionRecoveryManager(api, store).query(record),
          throwsA(isA<PanelApiException>()),
        );
        expect(queries, {'changed', 'old'}.contains(failure) ? 0 : 1);
        expect((await store.load(controlPanel)).single.requestId, requestId);
      },
    );
  }

  test('persisted phase remains distinct from a newer boot observation', () {
    final receipt = PanelActionReceipt.fromJson(
      controlReceipt(
        requestId,
        phase: 'start_returned',
        status: 'restart_observed',
      ),
      controlRecord(),
    );
    expect(receipt.state, 'start_returned');
    expect(receipt.control!.status, 'restart_observed');
    expect(receipt.control!.observedBootId, 'd' * 32);
  });
}

class _ControlStore implements PanelActionStore {
  _ControlStore(this.mode);
  final String mode;
  final entered = Completer<void>();
  final release = Completer<bool>();
  final records = <PanelActionRecord>[];
  @override
  Future<bool> add(PanelActionRecord record) async {
    if (mode == 'save') throw StateError('storage unavailable');
    if (mode == 'duplicate') return false;
    records.add(record);
    entered.complete();
    return mode == 'wait' ? release.future : true;
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) async => records;
  @override
  Future<void> remove(PanelActionRecord record) async => records.remove(record);
}
