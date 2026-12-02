import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_tasks_manager.dart';
import 'package:fls_for_android/services/panel_global_env_manager.dart';
import 'package:fls_for_android/services/panel_config_manager.dart';
import 'package:fls_for_android/services/panel_proxy_manager.dart';
import 'package:fls_for_android/services/panel_notify_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '17311bb4e70aa79345ae3aa209fe9b457c57396a',
);

void main() {
  final backend = Platform.environment['FLS_PAIR_ROOT'];
  test(
    'exact action HTTP pair recovers lost results after reconstruction without repeating mutations',
    () async {
      SharedPreferences.setMockInitialValues({});
      final process = await Process.start('python3', [
        'tool/panel_action_fixture.py',
        '--backend',
        backend!,
        '--revision',
        _revision,
      ]);
      final ready = Completer<Map<String, dynamic>>();
      final diagnostics = <String>[];
      final output = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            if (line.startsWith('{"action_ready":')) {
              if (!ready.isCompleted) {
                ready.complete(jsonDecode(line) as Map<String, dynamic>);
              }
            } else {
              diagnostics.add(line);
            }
          });
      final errors = process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(diagnostics.add);
      unawaited(
        process.exitCode.then((code) {
          if (!ready.isCompleted) {
            ready.completeError(
              StateError(
                'Action fixture exited $code: ${diagnostics.join('\n')}',
              ),
            );
          }
        }),
      );
      PanelApiClient? api;
      try {
        final fixture = await ready.future.timeout(const Duration(seconds: 30));
        expect(fixture['revision'], _revision);
        api = PanelApiClient(
          baseUrl: fixture['base_url'] as String,
          allowInsecureHttp: true,
          actionStore: const SharedPanelActionStore(),
        );
        expect(
          (await api.authenticate('recovery-fixture-token')).authenticated,
          isTrue,
        );
        final tasks = PanelTasksManager(api);
        await expectLater(
          tasks.performAction(
            'pin',
            'task-a',
            pinned: true,
            requestId: 'a' * 32,
          ),
          throwsA(isA<PanelApiException>()),
        );
        final collection = await tasks.saveCollection(
          requestId: 'b' * 32,
          name: 'private-name',
          remark: 'private-draft',
        );
        final details = await tasks.fetchCollectionTasks(
          collection['collection_id'] as String,
        );
        await expectLater(
          tasks.deleteCollection(
            collectionId: details.collection.id,
            expectedMembers: details.memberIds,
            collectionVersion: details.collectionVersion,
            requestId: 'c' * 32,
          ),
          throwsA(isA<PanelApiException>()),
        );
        final config = await tasks.fetchTaskConfig('task-a');
        await expectLater(
          tasks.saveTaskConfig(
            config,
            content: 'private=config-saved\n',
            requestId: 'd' * 32,
          ),
          throwsA(isA<PanelApiException>()),
        );
        final variables = PanelGlobalEnvManager(api);
        final originalEnv = await variables.fetchContent(key: 'PRIVATE_KEY');
        await expectLater(
          variables.mutate({
            'action': 'edit',
            'request_id': 'e' * 32,
            'version': originalEnv.version,
            'original_key': 'PRIVATE_KEY',
            'key': 'PRIVATE_KEY',
            'value': 'private-first',
          }),
          throwsA(isA<PanelApiException>()),
        );
        final laterEnv = await variables.fetchContent(key: 'PRIVATE_KEY');
        await variables.mutate({
          'action': 'edit',
          'request_id': 'f' * 32,
          'version': laterEnv.version,
          'original_key': 'PRIVATE_KEY',
          'key': 'PRIVATE_KEY',
          'value': 'private-later',
        });
        final settings = PanelConfigManager(api);
        final originalSettings = await settings.fetch();
        await expectLater(
          settings.save(
            requestId: '1' * 32,
            revision: originalSettings.revision,
            settings: {'random_delay_seconds': 17},
            credentials: {},
          ),
          throwsA(isA<PanelApiException>()),
        );
        final laterSettings = await settings.fetch();
        await settings.save(
          requestId: '2' * 32,
          revision: laterSettings.revision,
          settings: {'random_delay_seconds': 23},
          credentials: {},
        );
        final beforeAuth = await settings.fetch();
        await expectLater(
          settings.save(
            requestId: '3' * 32,
            revision: beforeAuth.revision,
            settings: {},
            credentials: {
              'token_action': 'replace',
              'admin_token': 'private-rotated-fixture-token',
            },
          ),
          throwsA(isA<PanelApiException>()),
        );
        await expectLater(
          settings.status('3' * 32),
          throwsA(
            isA<PanelApiException>().having(
              (error) => error.statusCode,
              'expired old session',
              401,
            ),
          ),
        );
        expect(
          (await api.authenticate(
            'private-rotated-fixture-token',
          )).authenticated,
          isTrue,
        );
        final beforeApply = await settings.fetch();
        await expectLater(
          settings.apply(requestId: '4' * 32, revision: beforeApply.revision),
          throwsA(isA<PanelApiException>()),
        );
        final proxies = PanelProxyManager(api);
        await expectLater(
          proxies.submit({
            'action': 'new',
            'request_id': '5' * 32,
            'settings': {
              'name': 'private-proxy',
              'type': 'socks5',
              'host': 'private.example',
              'port': '1080',
              'enabled': true,
            },
            'credentials': {
              'password_action': 'replace',
              'password': 'private-proxy-password',
            },
          }),
          throwsA(isA<PanelApiException>()),
        );
        final originalProxy = (await proxies.fetchPage()).items.single;
        await expectLater(
          proxies.submit({
            'action': 'edit',
            'request_id': '6' * 32,
            'proxy_id': originalProxy.id,
            'version': originalProxy.version,
            'settings': {'name': 'private-proxy-edited'},
            'credentials': <String, Object?>{},
          }),
          throwsA(isA<PanelApiException>()),
        );
        final editedProxy = await proxies.fetch(originalProxy.id);
        await expectLater(
          proxies.startCheck({
            'request_id': '9' * 32,
            'kind': 'quality',
            'proxy_id': editedProxy.id,
            'version': editedProxy.version,
          }),
          throwsA(isA<PanelApiException>()),
        );
        await expectLater(
          proxies.startCheck({
            'request_id': '0' * 32,
            'kind': 'test',
            'draft': {
              'settings': {
                'name': 'private-check-draft',
                'type': 'http',
                'host': 'private-draft.example',
                'port': '8080',
                'enabled': true,
              },
              'credentials': {
                'password_action': 'replace',
                'password': 'private-draft-password',
              },
            },
          }),
          throwsA(isA<PanelApiException>()),
        );
        await expectLater(
          proxies.retryCheck(
            '9' * 32,
            requestId: 'ab' * 16,
            version: editedProxy.version,
          ),
          throwsA(isA<PanelApiException>()),
        );
        await expectLater(
          proxies.submit({
            'action': 'toggle',
            'request_id': '7' * 32,
            'proxy_id': editedProxy.id,
            'version': editedProxy.version,
            'enabled': false,
          }),
          throwsA(isA<PanelApiException>()),
        );
        final disabledProxy = await proxies.fetch(originalProxy.id);
        await expectLater(
          proxies.submit({
            'action': 'delete',
            'request_id': '8' * 32,
            'proxy_id': disabledProxy.id,
            'version': disabledProxy.version,
          }),
          throwsA(isA<PanelApiException>()),
        );
        expect((await proxies.fetchPage()).items, isEmpty);
        final notifications = PanelNotifyManager(api);
        await expectLater(
          notifications.submit({
            'action': 'new',
            'request_id': 'ac' * 16,
            'settings': {
              'name': 'private-notification',
              'channel': 'webhook',
              'enabled': true,
            },
            'credentials': {
              'WEBHOOK_URL': {
                'action': 'replace',
                'value': 'https://private.example/notify',
              },
            },
          }),
          throwsA(isA<PanelApiException>()),
        );
        final originalNotification =
            (await notifications.fetchPage()).items.single;
        await expectLater(
          notifications.submit({
            'action': 'edit',
            'request_id': 'ad' * 16,
            'item_id': originalNotification.id,
            'version': originalNotification.version,
            'settings': {'name': 'private-notification-edited'},
          }),
          throwsA(isA<PanelApiException>()),
        );
        final defaults = await notifications.defaults();
        await expectLater(
          notifications.submit({
            'action': 'default',
            'request_id': 'ae' * 16,
            'version': defaults.version,
            'default_ids': [originalNotification.id],
          }),
          throwsA(isA<PanelApiException>()),
        );
        final editedNotification = await notifications.fetch(
          originalNotification.id,
        );
        await expectLater(
          notifications.submit({
            'action': 'toggle',
            'request_id': 'af' * 16,
            'item_id': editedNotification.id,
            'version': editedNotification.version,
            'enabled': false,
          }),
          throwsA(isA<PanelApiException>()),
        );
        final disabledNotification = await notifications.fetch(
          originalNotification.id,
        );
        await expectLater(
          notifications.submit({
            'action': 'delete',
            'request_id': 'ca' * 16,
            'item_id': disabledNotification.id,
            'version': disabledNotification.version,
          }),
          throwsA(isA<PanelApiException>()),
        );
        expect((await notifications.fetchPage()).items, isEmpty);
        final beforeRecovery = await http.get(
          Uri.parse(fixture['evidence_url'] as String),
        );
        expect(beforeRecovery.statusCode, 200);
        final credentials = api.sessionCredentials;
        api.close();
        api = PanelApiClient(
          baseUrl: fixture['base_url'] as String,
          credentials: credentials,
          allowInsecureHttp: true,
          actionStore: const SharedPanelActionStore(),
        );
        final manager = PanelActionRecoveryManager(
          api,
          const SharedPanelActionStore(),
        );
        final records = await manager.load();
        expect(records, hasLength(22));
        for (final record in records) {
          final result = await manager.query(record);
          expect(result.saved, record.kind == 'proxy_check' ? isNull : isTrue);
          expect(result.state, 'recorded');
          if (record.kind == 'proxy_check') {
            expect(result.proxyCheck!.status, 'succeeded');
            expect(
              result.proxyCheck!.completed,
              result.proxyCheck!.items.length,
            );
            expect(
              result.proxyCheck!.source,
              record.requestId == '0' * 32 ? 'draft' : 'saved',
            );
            expect(
              result.proxyCheck!.retryOf,
              record.requestId == 'ab' * 16 ? '9' * 32 : '',
            );
            expect(result.results, isEmpty);
          } else if (record.kind == 'global_env') {
            expect(result.action, 'edit');
            expect(result.changedCount, 1);
            expect(result.results, isEmpty);
          } else if ({'config_save', 'config_apply'}.contains(record.kind)) {
            expect(result.applyStatus, 'succeeded');
            expect(result.reauthRequired, record.requestId == '3' * 32);
            expect(result.results, isEmpty);
          } else if (record.kind == 'proxy_config') {
            expect(
              result.action,
              {
                '5': 'new',
                '6': 'edit',
                '7': 'toggle',
                '8': 'delete',
              }[record.requestId[0]],
            );
            expect(result.results.single.targetId, originalProxy.id);
            expect(result.results.single.status, 'succeeded');
          } else if (record.kind == 'notify_config') {
            expect(
              result.action,
              {
                'ac': 'new',
                'ad': 'edit',
                'ae': 'default',
                'af': 'toggle',
                'ca': 'delete',
              }[record.requestId.substring(0, 2)],
            );
            if (result.action == 'default') {
              expect(result.results, isEmpty);
            } else {
              expect(result.results.single.targetId, originalNotification.id);
              expect(result.results.single.status, 'succeeded');
            }
            final historical = await PanelNotifyManager(
              api,
            ).status(record.requestId);
            expect(historical.historicalOnly, true);
            expect(historical.saved, true);
            expect(historical.retryAllowed, false);
          } else {
            expect(result.results.single.status, 'succeeded');
          }
        }
        final prefs = await SharedPreferences.getInstance();
        final local = prefs.getString(SharedPanelActionStore.storageKey)!;
        expect(local, isNot(contains('private-')));
        expect(local, isNot(contains('must-not-return')));
        expect(local, isNot(contains('config-saved')));
        expect(local, isNot(contains('recovery.yml')));
        expect(local, isNot(contains('PRIVATE_KEY')));
        expect(local, isNot(contains(originalEnv.version)));
        expect(local, isNot(contains(originalSettings.revision)));
        expect(local, isNot(contains('random_delay_seconds')));
        expect(local, isNot(contains('admin_token')));
        expect(local, isNot(contains(originalProxy.id)));
        expect(local, isNot(contains(originalProxy.version)));
        expect(local, isNot(contains(originalNotification.id)));
        expect(local, isNot(contains(originalNotification.version)));
        expect(local, isNot(contains('WEBHOOK_URL')));
        expect(local, isNot(contains('default_ids')));
        final evidence =
            jsonDecode(
                  (await http.get(
                    Uri.parse(fixture['evidence_url'] as String),
                  )).body,
                )
                as Map<String, dynamic>;
        expect(evidence['pinned'], isTrue);
        expect(evidence['config_saved'], isTrue);
        expect(evidence['env_saved'], isTrue);
        expect(evidence['env_files_unchanged'], isTrue);
        expect(evidence['settings_saved'], isTrue);
        expect(evidence['settings_token_rotated'], isTrue);
        expect(evidence['settings_files_unchanged'], isTrue);
        expect(evidence['proxies_deleted'], isTrue);
        expect(evidence['proxy_files_unchanged'], isTrue);
        expect(evidence['check_files_unchanged'], isTrue);
        expect(evidence['check_launches'], ['9' * 32, '0' * 32, 'ab' * 16]);
        expect(evidence['check_probes'], hasLength(7));
        expect(evidence['notify_deleted'], true);
        expect(evidence['notify_files_unchanged'], true);
        expect(evidence['notify_sends'], isEmpty);
        expect(evidence['receipt_bytes_unchanged'], isTrue);
        final mutations = (evidence['requests'] as List)
            .cast<Map>()
            .where(
              (call) =>
                  call['method'] == 'POST' &&
                  call['path'] != '/api/auth/session',
            )
            .toList();
        expect(mutations.map((call) => call['path']), [
          '/api/task/action/pin/task-a',
          '/api/collection/save',
          '/api/collection/delete/${details.collection.id}',
          '/api/tasks/task-a/config-file',
          '/api/env/mutate',
          '/api/env/mutate',
          '/api/config/settings',
          '/api/config/settings',
          '/api/config/settings',
          '/api/config/apply',
          ...List.filled(2, '/api/proxy/settings'),
          '/api/proxy/checks',
          '/api/proxy/checks',
          '/api/proxy/checks/${'9' * 32}/retry',
          ...List.filled(2, '/api/proxy/settings'),
          ...List.filled(5, '/api/notify/settings'),
        ]);
        expect(
          (await manager.load()).map((record) => record.requestId),
          unorderedEquals([
            'a' * 32,
            'b' * 32,
            'c' * 32,
            'd' * 32,
            'e' * 32,
            'f' * 32,
            '1' * 32,
            '2' * 32,
            '3' * 32,
            '4' * 32,
            '5' * 32,
            '6' * 32,
            '7' * 32,
            '8' * 32,
            '9' * 32,
            '0' * 32,
            'ab' * 16,
            'ac' * 16,
            'ad' * 16,
            'ae' * 16,
            'af' * 16,
            'ca' * 16,
          ]),
        );
      } finally {
        api?.close();
        process.stdin.writeln();
        await process.stdin.flush();
        await process.stdin.close();
        try {
          expect(
            await process.exitCode.timeout(const Duration(seconds: 20)),
            0,
            reason: diagnostics.join('\n'),
          );
        } on TimeoutException {
          process.kill();
          await process.exitCode;
          rethrow;
        } finally {
          await output.cancel();
          await errors.cancel();
        }
      }
    },
    skip: backend == null
        ? 'FLS_PAIR_ROOT is required for the exact HTTP pair'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
