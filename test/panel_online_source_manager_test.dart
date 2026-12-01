import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_online_scripts_manager.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationId, requestId;
import 'panel_control_recovery_test.dart'
    show recoveryControlApi, controlJson, controlPanel;
import 'panel_online_source_test_support.dart';

const sourceManagerParent = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

Future<Map<String, dynamic>> submitManagedSource(
  PanelOnlineScriptsManager manager,
  String action, {
  void Function()? beforeDispatch,
}) => switch (action) {
  'source_save' => manager.saveSourceCache(
    requestId: requestId,
    jsonText: '[{"id":"private"}]',
    cacheRevision: 'f' * 64,
    beforeDispatch: beforeDispatch,
  ),
  'refresh' => manager.startRefresh(
    requestId: requestId,
    proxyId: 'private',
    beforeDispatch: beforeDispatch,
  ),
  'refresh_retry' => manager.retryRefresh(
    requestId: sourceManagerParent,
    retryRequestId: requestId,
    beforeDispatch: beforeDispatch,
  ),
  'refresh_confirm' => manager.confirmRefresh(
    sourceManagerParent,
    requestId: requestId,
    beforeDispatch: beforeDispatch,
  ),
  _ => manager.recoverRefresh(
    sourceManagerParent,
    requestId: requestId,
    beforeDispatch: beforeDispatch,
  ),
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in sourceActions) {
    test(
      '$action manager records before sole write and rebuild queries original only',
      () async {
        const store = SharedPanelActionStore();
        var writes = 0;
        final api = recoveryControlApi((request) async {
          final read = sourceProtocolRead(request);
          if (read != null) return read;
          writes++;
          expect(request.method, action == 'source_save' ? 'PUT' : 'POST');
          expect(request.headers['x-fls-installation'], installationId);
          final record = (await store.load(controlPanel)).single;
          expect(record.kind, 'online_script_source');
          expect(record.requestId, requestId);
          expect(record.toJson(), hasLength(5));
          expect(jsonEncode(record.toJson()), isNot(contains('private')));
          expect((jsonDecode(request.body) as Map)['record_result'], true);
          throw http.ClientException('response lost after effect');
        });
        final manager = PanelOnlineScriptsManager(
          api,
          expectedInstallation: installationId,
        );
        await expectLater(
          submitManagedSource(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(manager.sourceDispatchAttempted(requestId), true);
        await expectLater(
          submitManagedSource(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(writes, 1);
        api.close();
        final calls = <String>[];
        final rebuilt = recoveryControlApi((request) async {
          calls.add('${request.method} ${request.url.path}');
          return sourceProtocolRead(request) ??
              controlJson({
                'ok': true,
                'receipt': sourceResult(action, requestId),
              });
        });
        addTearDown(rebuilt.close);
        final original = await PanelOnlineScriptsManager(
          rebuilt,
          expectedInstallation: installationId,
        ).originalSource(requestId);
        expect(original.action, action);
        expect(calls, [
          'GET /prefix/api/about/native/installation',
          'GET /prefix/api/online-scripts/source-action-requests/$requestId',
        ]);
      },
    );

    for (final bad in [
      'old',
      'extra',
      'duplicate',
      'version',
      'expiry',
      'limit',
    ]) {
      test(
        '$action rejects $bad capability before phone index or side effect',
        () async {
          var writes = 0;
          final api = recoveryControlApi((request) async {
            if (request.method != 'GET') {
              writes++;
              throw StateError('Unexpected write');
            }
            if (request.url.path.endsWith('/installation')) {
              return sourceProtocolRead(request)!;
            }
            if (bad == 'old') return controlJson({'ok': false}, 404);
            final payload = sourceCapabilities();
            final caps = payload['capabilities'] as Map<String, dynamic>;
            switch (bad) {
              case 'extra':
                caps['extra'] = true;
              case 'duplicate':
                caps['actions'] = List.filled(5, 'refresh');
              case 'version':
                caps['version'] = 1.0;
              case 'expiry':
                caps['automatic_expiry'] = true;
              case 'limit':
                caps['max_records'] = 4095;
            }
            return controlJson(payload);
          });
          addTearDown(api.close);
          final manager = PanelOnlineScriptsManager(api);
          await expectLater(
            submitManagedSource(manager, action),
            throwsA(isA<PanelApiException>()),
          );
          expect(writes, 0);
          expect(manager.sourceDispatchAttempted(requestId), false);
          expect(
            await const SharedPanelActionStore().load(controlPanel),
            isEmpty,
          );
        },
      );
    }

    for (final invalidateAt in ['capability', 'response']) {
      test('$action ignores $invalidateAt after manager replacement', () async {
        final reached = Completer<void>(), release = Completer<void>();
        var writes = 0;
        final api = recoveryControlApi((request) async {
          if (request.url.path.endsWith('/installation')) {
            return sourceProtocolRead(request)!;
          }
          if (request.url.path.endsWith('/source-action-capabilities')) {
            if (invalidateAt == 'capability') {
              reached.complete();
              await release.future;
            }
            return controlJson(sourceCapabilities());
          }
          writes++;
          reached.complete();
          await release.future;
          return controlJson({
            'ok': true,
            'receipt': sourceResult(action, requestId),
          });
        });
        addTearDown(api.close);
        final manager = PanelOnlineScriptsManager(api);
        final result = submitManagedSource(manager, action);
        final checked = expectLater(result, throwsA(isA<PanelApiException>()));
        await reached.future;
        manager.invalidateSourceOperations();
        release.complete();
        await checked;
        expect(writes, invalidateAt == 'capability' ? 0 : 1);
        expect(manager.sourceReceiptFor(requestId), isNull);
      });
    }
  }
}
