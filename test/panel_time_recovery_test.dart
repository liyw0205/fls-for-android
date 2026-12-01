import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_time_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_control_recovery_test.dart'
    show recoveryControlApi, controlJson, controlPanel;
import 'panel_time_test.dart' show reads, timeJob;

const timeModes = ['beijing', 'utc_offset', 'custom', 'reset', 'apply'];
PanelActionRecord timeRecord([String id = requestId]) => PanelActionRecord(
  panelId: controlPanel,
  installationId: installationId,
  kind: 'panel_time',
  requestId: id,
  createdAt: DateTime.utc(2026, 12, 1),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final mode in timeModes) {
    test(
      '$mode saves five fields before dispatch and rebuilds original GET',
      () async {
        const store = SharedPanelActionStore();
        var posts = 0;
        final api = recoveryControlApi((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.method != 'POST') return reads(request);
          posts++;
          final record = (await store.load(controlPanel)).single;
          expect(record.toJson().keys.toSet(), {
            'panel_id',
            'installation_id',
            'kind',
            'request_id',
            'created_at',
          });
          expect(record.kind, 'panel_time');
          expect(
            record.requestId,
            (jsonDecode(request.body) as Map)['request_id'],
          );
          expect(request.headers['x-fls-installation'], installationId);
          throw http.ClientException('reply lost after time effect');
        });
        final manager = PanelTimeManager(api);
        await manager.fetchCurrent();
        final operation = manager.prepare(
          mode,
          offset: -5,
          customTime: mode == 'custom' ? '2026-12-01T12:34:56' : '',
        );
        await expectLater(
          manager.submit(operation),
          throwsA(isA<PanelApiException>()),
        );
        expect(operation.submitted, isTrue);
        await expectLater(manager.submit(operation), throwsStateError);
        api.close();
        final calls = <String>[];
        final rebuilt = recoveryControlApi((request) async {
          calls.add('${request.method} ${request.url.path}');
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          return controlJson(
            timeJob(
              operation.requestId,
              mode: mode,
              offset: operation.offset,
              custom: operation.customTime,
              phase: 'applying',
              status: 'unknown',
              apply: 'unknown',
            ),
          );
        });
        addTearDown(rebuilt.close);
        final recovery = PanelActionRecoveryManager(rebuilt, store);
        final receipt = await recovery.query((await recovery.load()).single);
        expect(receipt.state, 'applying');
        expect(receipt.saved, isTrue);
        expect(receipt.time!.status, 'unknown');
        expect(receipt.applyStatus, 'unknown');
        expect(calls, [
          'GET /prefix/api/about/native/installation',
          'GET /prefix/api/about/native/time-requests/${operation.requestId}',
        ]);
        expect(posts, 1);
        expect((await recovery.load()).single.requestId, operation.requestId);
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
      test(
        '$mode $failure blocks the first dispatch and never retries its ID',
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
                  (i) =>
                      timeRecord(i.toRadixString(16).padLeft(32, '0')).toJson(),
                ),
              }),
            });
          }
          var posts = 0;
          final api = recoveryControlApi(
            (request) async {
              if (request.url.path.endsWith('/installation')) {
                return failure == 'old'
                    ? controlJson({'ok': false}, 404)
                    : failure == 'identity'
                    ? controlJson({'ok': false}, 503)
                    : installationResponse();
              }
              if (request.method != 'POST') return reads(request);
              posts++;
              throw StateError('must not send time mutation');
            },
            store: failure == 'absent'
                ? null
                : {'full', 'corrupt'}.contains(failure)
                ? const SharedPanelActionStore()
                : TimeGateStore(failure),
          );
          addTearDown(api.close);
          final manager = PanelTimeManager(api);
          await manager.fetchCurrent();
          final operation = manager.prepare(
            mode,
            customTime: mode == 'custom' ? '2026-12-01T12:34:56' : '',
          );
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
      '$boundary during record save prevents delayed time dispatch',
      () async {
        final store = TimeGateStore('wait');
        var visible = true, posts = 0;
        final api = recoveryControlApi((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path.endsWith('/auth/session')) {
            return controlJson({'ok': false}, 401);
          }
          if (request.method != 'POST') return reads(request);
          posts++;
          throw StateError('must not dispatch');
        }, store: store);
        addTearDown(api.close);
        final manager = PanelTimeManager(api);
        await manager.fetchCurrent();
        final operation = manager.prepare('reset');
        final pending = expectLater(
          manager.submit(
            operation,
            beforeDispatch: () {
              if (!visible) throw const PanelApiException('page replaced');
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
            visible = false;
          case 'invalidate':
            manager.invalidate();
          case 'session':
            await expectLater(
              api.authenticate('replacement'),
              throwsA(isA<PanelApiException>()),
            );
        }
        store.release.complete();
        await pending;
        expect(posts, 0);
        expect(operation.submitted, isFalse);
        expect(
          (await const SharedPanelActionStore().load(
            controlPanel,
          )).single.requestId,
          operation.requestId,
        );
      },
    );
  }

  test('a time operation cannot race while installation is loading', () async {
    final identity = Completer<http.Response>();
    var posts = 0;
    final api = recoveryControlApi((request) async {
      if (request.url.path.endsWith('/installation')) return identity.future;
      if (request.method != 'POST') return reads(request);
      posts++;
      return controlJson(
        timeJob((jsonDecode(request.body) as Map)['request_id'] as String),
      );
    });
    addTearDown(api.close);
    final manager = PanelTimeManager(api);
    await manager.fetchCurrent();
    final operation = manager.prepare('reset');
    final first = manager.submit(operation);
    await expectLater(manager.submit(operation), throwsStateError);
    identity.complete(installationResponse());
    await first;
    expect(posts, 1);
  });

  for (final code in [401, 403, 404, 503]) {
    test('original time $code retains its index and never posts', () async {
      const store = SharedPanelActionStore();
      await store.add(timeRecord());
      final api = recoveryControlApi((request) async {
        expect(request.method, 'GET');
        return request.url.path.endsWith('/installation')
            ? installationResponse()
            : controlJson({'ok': false}, code);
      });
      addTearDown(api.close);
      await expectLater(
        PanelActionRecoveryManager(api, store).query(timeRecord()),
        throwsA(isA<PanelApiException>()),
      );
      expect((await store.load(controlPanel)).single.requestId, requestId);
    });
  }

  test(
    'time identity replacement and wrong original ID never install a result',
    () async {
      const store = SharedPanelActionStore();
      for (final changed in [false, true]) {
        var originals = 0;
        final api = recoveryControlApi((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return changed
                ? installationResponse('d' * 32)
                : installationResponse();
          }
          originals++;
          return controlJson(timeJob('f' * 32));
        });
        await expectLater(
          PanelActionRecoveryManager(api, store).query(timeRecord()),
          throwsA(isA<PanelApiException>()),
        );
        expect(originals, changed ? 0 : 1);
        api.close();
      }
    },
  );
}

class TimeGateStore implements PanelActionStore {
  TimeGateStore(this.mode);
  final String mode;
  final entered = Completer<void>(), release = Completer<void>();
  @override
  Future<bool> add(PanelActionRecord record) async {
    if (mode == 'save') throw StateError('fixture storage failure');
    if (mode == 'duplicate') return false;
    if (mode == 'wait') {
      entered.complete();
      await release.future;
    }
    return const SharedPanelActionStore().add(record);
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) =>
      const SharedPanelActionStore().load(panelId);
  @override
  Future<void> remove(PanelActionRecord record) =>
      const SharedPanelActionStore().remove(record);
}
