import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_online_install_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_online_scripts_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_control_recovery_test.dart'
    show recoveryControlApi, controlJson, controlPanel, controlSession;
import 'panel_time_recovery_test.dart' show TimeGateStore;
import 'panel_online_install_test_support.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in installActions) {
    for (final generic in [
      ('unknown', 'unknown', 'unknown', 'unknown', 'unknown', 'interrupted'),
      (
        'recorded',
        'unknown',
        'unknown',
        'unknown',
        'unknown',
        'operation_unavailable',
      ),
      (
        'recorded',
        'unknown',
        'unknown',
        'unknown',
        'unknown',
        'legacy_request_exists',
      ),
      for (final code in [
        'invalid_request',
        'not_found',
        'conflict',
        'overwrite_confirmation_required',
      ])
        (
          'recorded',
          'rejected',
          'not_attempted',
          'not_attempted',
          'not_attempted',
          code,
        ),
    ]) {
      test('$action ${generic.$6} never infers completed installation', () {
        final receipt = PanelActionReceipt.fromJson({
          'ok': true,
          'receipt': installResult(
            action,
            requestId,
            state: generic.$1,
            outcome: (
              generic.$2,
              generic.$3,
              generic.$4,
              generic.$5,
              generic.$6,
            ),
          ),
        }, installRecord());
        expect(receipt.saved, isNull);
        expect(receipt.onlineInstall!.code, generic.$6);
        expect(receipt.onlineInstall!.childInstallId, isNull);
      });
    }
    test(
      '$action persists five fields before sole POST and rebuilds GET only',
      () async {
        var writes = 0;
        final api = recoveryControlApi((request) async {
          final read = installProtocolRead(request);
          if (read != null) return read;
          expect(request.method, 'POST');
          final record = (await const SharedPanelActionStore().load(
            controlPanel,
          )).single;
          expect(record.kind, 'online_script_install');
          expect(record.requestId, requestId);
          expect(record.toJson(), hasLength(5));
          expect(jsonEncode(record.toJson()), isNot(contains('private')));
          expect(request.headers['x-fls-installation'], installationId);
          expect(request.headers['x-csrf-token'], controlSession.csrfToken);
          final body = jsonDecode(request.body) as Map;
          expect(body['request_id'], requestId);
          expect(body['record_result'], true);
          expect(body, {
            'request_id': requestId,
            'record_result': true,
            if (action == 'install' || action == 'install_retry') ...{
              'proxy_id': 'private-proxy',
              'force': false,
            },
            if (action == 'install') ...{
              'import_task': true,
              'enable_task': false,
              'task_indexes': ['2'],
            },
          });
          writes++;
          throw http.ClientException('lost after installation action');
        });
        final manager = PanelOnlineScriptsManager(
          api,
          expectedInstallation: installationId,
        );
        await expectLater(
          submitManagedInstall(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(manager.installDispatchAttempted(requestId), true);
        await expectLater(
          submitManagedInstall(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(writes, 1);
        api.close();
        final calls = <String>[];
        final rebuilt = recoveryControlApi((request) async {
          calls.add('${request.method} ${request.url.path}');
          expect(request.method, 'GET');
          return installProtocolRead(request) ??
              controlJson({
                'ok': true,
                'receipt': installResult(action, requestId),
              });
        });
        addTearDown(rebuilt.close);
        final receipt = await PanelOnlineScriptsManager(
          rebuilt,
          expectedInstallation: installationId,
        ).originalInstall(requestId);
        expect(receipt.action, action);
        expect(calls, [
          'GET /prefix/api/about/native/installation',
          'GET /prefix/api/online-scripts/install-action-requests/$requestId',
        ]);
        expect(writes, 1);
      },
    );
    for (final invalid in [
      'old',
      'extra',
      'duplicate',
      'version',
      'expiry',
      'limit',
      'actions',
    ]) {
      test(
        '$action rejects $invalid capability with zero POST or index',
        () async {
          final api = recoveryControlApi((request) async {
            expect(request.method, 'GET');
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (invalid == 'old') return controlJson({'ok': false}, 404);
            final payload = installCapabilities(),
                caps = payload['capabilities'] as Map;
            switch (invalid) {
              case 'extra':
                caps['extra'] = true;
              case 'duplicate':
                caps['actions'] = List.filled(7, 'install');
              case 'version':
                caps['version'] = 1.0;
              case 'expiry':
                caps['automatic_expiry'] = true;
              case 'limit':
                caps['max_records'] = 4097;
              case 'actions':
                caps['actions'] = installActions.take(6).toList();
            }
            return controlJson(payload);
          });
          addTearDown(api.close);
          final manager = PanelOnlineScriptsManager(api);
          await expectLater(
            submitManagedInstall(manager, action),
            throwsA(isA<PanelApiException>()),
          );
          expect(manager.installDispatchAttempted(requestId), false);
          expect(
            await const SharedPanelActionStore().load(controlPanel),
            isEmpty,
          );
        },
      );
    }
    for (final failure in [
      'absent',
      'save',
      'duplicate',
      'identity',
      'old',
      'corrupt',
    ]) {
      test('$action $failure prevents write', () async {
        if (failure == 'corrupt') {
          SharedPreferences.setMockInitialValues({
            SharedPanelActionStore.storageKey: '{broken',
          });
        }
        final api = recoveryControlApi((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/install-action-capabilities')) {
            return controlJson(installCapabilities());
          }
          return failure == 'old'
              ? controlJson({'ok': false}, 404)
              : installationResponse(
                  failure == 'identity' ? 'f' * 32 : installationId,
                );
        }, store: failure == 'absent' ? null : TimeGateStore(failure));
        addTearDown(api.close);
        await expectLater(
          submitManagedInstall(
            PanelOnlineScriptsManager(
              api,
              expectedInstallation: installationId,
            ),
            action,
          ),
          throwsA(isA<PanelApiException>()),
        );
      });
    }
    for (final stage in ['capability', 'installation', 'response']) {
      for (final status in [200, 401, 503]) {
        test(
          '$action ignores late $status at $stage including cookies',
          () async {
            final entered = Completer<void>(), release = Completer<void>();
            final api = recoveryControlApi((request) async {
              final selected = switch (stage) {
                'capability' => request.url.path.endsWith(
                  '/install-action-capabilities',
                ),
                'installation' => request.url.path.endsWith('/installation'),
                _ => request.method == 'POST',
              };
              if (selected) {
                entered.complete();
                await release.future;
                return http.Response(
                  jsonEncode({
                    'ok': status == 200,
                    if (stage == 'response')
                      'receipt': installResult(action, requestId),
                  }),
                  status,
                  headers: {'set-cookie': 'fls_native_session=late'},
                );
              }
              return installProtocolRead(request)!;
            });
            addTearDown(api.close);
            final manager = PanelOnlineScriptsManager(api);
            final pending = expectLater(
              submitManagedInstall(manager, action),
              throwsA(isA<PanelApiException>()),
            );
            await entered.future;
            manager.invalidateInstallOperations();
            release.complete();
            await pending;
            expect(manager.installReceiptFor(requestId), isNull);
            expect(api.sessionCredentials.cookie, controlSession.cookie);
          },
        );
      }
    }
    for (final status in [503, 401, 403]) {
      test(
        '$action retains only authenticated strict checkpoint on HTTP $status',
        () async {
          final api = recoveryControlApi(
            (request) async =>
                installProtocolRead(request) ??
                controlJson({
                  'ok': false,
                  'receipt': installResult(action, requestId),
                  'private': 'never retained',
                }, status),
          );
          addTearDown(api.close);
          final manager = PanelOnlineScriptsManager(api);
          await expectLater(
            submitManagedInstall(manager, action),
            throwsA(
              isA<PanelApiException>().having(
                (e) => e.data,
                'redacted',
                isNot(contains('private')),
              ),
            ),
          );
          expect(
            manager.installReceiptFor(requestId)?.action,
            status == 503 ? action : null,
          );
        },
      );
    }
    for (final change in <Map<String, dynamic>>[
      {'extra': true},
      {'kind': 'online_script_task'},
      {'action': 'unsupported'},
      {'request_id': installChild},
      {'install_id': false},
      {'child_install_id': requestId},
      {'state': 'finished'},
      {'stop': 'persisted', 'status': 'accepted'},
      {'status': 'unknown', 'publication': 'published', 'code': 'interrupted'},
    ]) {
      test('$action rejects contradictory receipt $change', () {
        expect(
          () => PanelOnlineInstallReceipt.fromJson({
            ...installResult(action, requestId),
            ...change,
          }, requestId),
          throwsFormatException,
        );
      });
    }
  }
  for (final outcome in [
    (
      'install_stop',
      'unchanged',
      'already_requested',
      'not_applicable',
      'not_applicable',
      'stop_already_requested',
    ),
    (
      'install_retry',
      'unchanged',
      'not_applicable',
      'unknown',
      'unknown',
      'retry_already_exists',
    ),
    (
      'install_task_confirm',
      'confirmed',
      'not_applicable',
      'not_published',
      'not_attempted',
      'not_published',
    ),
    (
      'install_task_retry',
      'unchanged',
      'not_applicable',
      'unchanged',
      'not_attempted',
      'tasks_already_present',
    ),
    (
      'install_task_retry',
      'scheduler_pending',
      'not_applicable',
      'published',
      'failed',
      'scheduler_reload_failed',
    ),
    (
      'install_task_retry',
      'unknown',
      'not_applicable',
      'published',
      'unknown',
      'operation_unavailable',
    ),
    (
      'install_reload',
      'applied',
      'not_applicable',
      'unknown',
      'applied',
      'scheduler_applied',
    ),
    (
      'install_reload',
      'scheduler_pending',
      'not_applicable',
      'published',
      'failed',
      'scheduler_reload_failed',
    ),
    (
      'install_reload',
      'scheduler_pending',
      'not_applicable',
      'unknown',
      'failed',
      'scheduler_reload_failed',
    ),
  ]) {
    test(
      '${outcome.$1} preserves ${outcome.$2}/${outcome.$4}/${outcome.$5}',
      () {
        final receipt = PanelOnlineInstallReceipt.fromJson(
          installResult(
            outcome.$1,
            requestId,
            outcome: (
              outcome.$2,
              outcome.$3,
              outcome.$4,
              outcome.$5,
              outcome.$6,
            ),
          ),
          requestId,
        );
        expect(receipt.stop, outcome.$3);
        expect(receipt.publication, outcome.$4);
        expect(receipt.scheduler, outcome.$5);
        expect(receipt.resultLabel, isNotEmpty);
      },
    );
  }
  for (final child in [null, requestId, installParent, 'F' * 32]) {
    test('retry requires distinct exact child $child', () {
      expect(
        () => PanelOnlineInstallReceipt.fromJson({
          ...installResult('install_retry', requestId),
          'child_install_id': child,
        }, requestId),
        throwsFormatException,
      );
    });
  }
}
