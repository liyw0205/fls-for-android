import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_online_task_receipt.dart';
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
import 'panel_online_task_test_support.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in taskActions) {
    for (final generic in [
      ('unknown', 'unknown', 'unknown', 'unknown', 'interrupted'),
      ('recorded', 'unknown', 'unknown', 'unknown', 'operation_unavailable'),
      ('recorded', 'unknown', 'unknown', 'unknown', 'legacy_request_exists'),
      (
        'recorded',
        'rejected',
        'not_attempted',
        'not_attempted',
        'invalid_request',
      ),
      ('recorded', 'rejected', 'not_attempted', 'not_attempted', 'not_found'),
      ('recorded', 'rejected', 'not_attempted', 'not_attempted', 'conflict'),
    ]) {
      test('$action ${generic.$5} never infers a saved task', () {
        final parsed = PanelActionReceipt.fromJson({
          'ok': true,
          'receipt': taskResult(
            action,
            requestId,
            state: generic.$1,
            outcome: (generic.$2, generic.$3, generic.$4, generic.$5),
          ),
        }, taskRecord());
        expect(parsed.onlineTask!.code, generic.$5);
        expect(parsed.saved, isNull);
        expect(parsed.onlineTask!.publicationLabel, isNotEmpty);
        expect(parsed.onlineTask!.schedulerLabel, isNotEmpty);
      });
    }

    test(
      '$action records only five fields before sole write and rebuilds GET only',
      () async {
        var writes = 0;
        final api = recoveryControlApi((request) async {
          final read = taskProtocolRead(request);
          if (read != null) return read;
          expect(request.method, 'POST');
          final row = (await const SharedPanelActionStore().load(
            controlPanel,
          )).single;
          expect(row.kind, 'online_script_task');
          expect(row.requestId, requestId);
          expect(row.toJson(), hasLength(5));
          expect(jsonEncode(row.toJson()), isNot(contains('private')));
          expect(request.headers['x-fls-installation'], installationId);
          expect(request.headers['x-csrf-token'], controlSession.csrfToken);
          final body = jsonDecode(request.body) as Map;
          expect(body['record_result'], true);
          expect(body['request_id'], requestId);
          if (action == 'refresh_task_link') {
            expect(body['task_link_request_id'], taskParent);
          }
          if (action.endsWith('archive')) {
            expect(body['acknowledge'], 'archive');
          }
          writes++;
          throw http.ClientException('lost after original task effect');
        });
        final manager = PanelOnlineScriptsManager(
          api,
          expectedInstallation: installationId,
        );
        await expectLater(
          submitManagedTask(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(manager.taskDispatchAttempted(requestId), true);
        await expectLater(
          submitManagedTask(manager, action),
          throwsA(isA<PanelApiException>()),
        );
        expect(writes, 1);
        api.close();
        final calls = <String>[];
        final rebuilt = recoveryControlApi((request) async {
          calls.add('${request.method} ${request.url.path}');
          expect(request.method, 'GET');
          return taskProtocolRead(request) ??
              controlJson({
                'ok': true,
                'receipt': taskResult(action, requestId),
              });
        });
        addTearDown(rebuilt.close);
        final receipt = await PanelOnlineScriptsManager(
          rebuilt,
          expectedInstallation: installationId,
        ).originalTask(requestId);
        expect(receipt.action, action);
        expect(calls, [
          'GET /prefix/api/about/native/installation',
          'GET /prefix/api/online-scripts/task-action-requests/$requestId',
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
        '$action rejects $invalid capability before any index or POST',
        () async {
          final api = recoveryControlApi((request) async {
            expect(request.method, 'GET');
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (invalid == 'old') return controlJson({'ok': false}, 404);
            final payload = taskCapabilities();
            final caps = payload['capabilities'] as Map;
            switch (invalid) {
              case 'extra':
                caps['extra'] = true;
              case 'duplicate':
                caps['actions'] = List.filled(8, 'task_link');
              case 'version':
                caps['version'] = 1.0;
              case 'expiry':
                caps['automatic_expiry'] = true;
              case 'limit':
                caps['max_record_bytes'] = 16385;
              case 'actions':
                caps['actions'] = taskActions.take(7).toList();
            }
            return controlJson(payload);
          });
          addTearDown(api.close);
          final manager = PanelOnlineScriptsManager(api);
          await expectLater(
            submitManagedTask(manager, action),
            throwsA(isA<PanelApiException>()),
          );
          expect(manager.taskDispatchAttempted(requestId), false);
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
      test('$action $failure prevents a side effect', () async {
        if (failure == 'corrupt') {
          SharedPreferences.setMockInitialValues({
            SharedPanelActionStore.storageKey: '{broken',
          });
        }
        final api = recoveryControlApi((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/task-action-capabilities')) {
            return controlJson(taskCapabilities());
          }
          return failure == 'old'
              ? controlJson({'ok': false}, 404)
              : installationResponse(
                  failure == 'identity' ? 'f' * 32 : installationId,
                );
        }, store: failure == 'absent' ? null : TimeGateStore(failure));
        addTearDown(api.close);
        await expectLater(
          submitManagedTask(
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
          '$action ignores late $status at $stage after invalidation',
          () async {
            final entered = Completer<void>(), release = Completer<void>();
            final api = recoveryControlApi((request) async {
              final selected = switch (stage) {
                'capability' => request.url.path.endsWith(
                  '/task-action-capabilities',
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
                      'receipt': taskResult(action, requestId),
                  }),
                  status,
                  headers: {'set-cookie': 'fls_native_session=late'},
                );
              }
              return taskProtocolRead(request)!;
            });
            addTearDown(api.close);
            final manager = PanelOnlineScriptsManager(api);
            final pending = expectLater(
              submitManagedTask(manager, action),
              throwsA(isA<PanelApiException>()),
            );
            await entered.future;
            manager.invalidateTaskOperations();
            release.complete();
            await pending;
            expect(manager.taskReceiptFor(requestId), isNull);
            expect(api.sessionCredentials.cookie, controlSession.cookie);
            expect(api.sessionCredentials.csrfToken, controlSession.csrfToken);
          },
        );
      }
    }

    test(
      '$action preserves valid original checkpoint on HTTP 503 without calling it success',
      () async {
        final api = recoveryControlApi(
          (request) async =>
              taskProtocolRead(request) ??
              controlJson({
                'ok': false,
                'receipt': taskResult(action, requestId),
                'private': 'never retained',
              }, 503),
        );
        addTearDown(api.close);
        final manager = PanelOnlineScriptsManager(api);
        await expectLater(
          submitManagedTask(manager, action),
          throwsA(
            isA<PanelApiException>()
                .having((e) => e.statusCode, 'HTTP status', 503)
                .having(
                  (e) => e.data,
                  'redacted metadata',
                  isNot(contains('private')),
                ),
          ),
        );
        expect(manager.taskReceiptFor(requestId)!.action, action);
      },
    );

    for (final denied in [401, 403]) {
      test('$action never accepts a receipt from HTTP $denied', () async {
        final api = recoveryControlApi(
          (request) async =>
              taskProtocolRead(request) ??
              controlJson({
                'ok': false,
                'receipt': taskResult(action, requestId),
              }, denied),
        );
        addTearDown(api.close);
        final manager = PanelOnlineScriptsManager(api);
        await expectLater(
          submitManagedTask(manager, action),
          throwsA(
            isA<PanelApiException>().having(
              (e) => e.data?['receipt'],
              'no unauthenticated original',
              isNull,
            ),
          ),
        );
        expect(manager.taskReceiptFor(requestId), isNull);
      });
    }

    for (final change in <Map<String, dynamic>>[
      {'extra': true},
      {'kind': 'online_script_source'},
      {'action': 'unsupported'},
      {'request_id': taskRefresh},
      {'operation_request_id': false},
      {'refresh_request_id': requestId},
      {'state': 'finished'},
      {
        'publication': 'published',
        'scheduler': 'not_applicable',
        'status': 'imported',
      },
      {'status': 'unknown', 'publication': 'published', 'code': 'interrupted'},
    ]) {
      test('$action rejects contradictory receipt $change', () {
        expect(
          () => PanelOnlineTaskReceipt.fromJson({
            ...taskResult(action, requestId),
            ...change,
          }, requestId),
          throwsFormatException,
        );
      });
    }
  }

  for (final outcome in [
    (
      'import_tasks',
      'unchanged',
      'unchanged',
      'not_attempted',
      'tasks_already_present',
    ),
    (
      'import_tasks',
      'scheduler_pending',
      'published',
      'failed',
      'scheduler_reload_failed',
    ),
    (
      'import_confirm',
      'confirmed',
      'not_published',
      'not_attempted',
      'not_published',
    ),
    ('import_reload', 'applied', 'unknown', 'applied', 'scheduler_applied'),
    (
      'import_reload',
      'scheduler_pending',
      'published',
      'failed',
      'scheduler_reload_failed',
    ),
    (
      'import_reload',
      'scheduler_pending',
      'unknown',
      'failed',
      'scheduler_reload_failed',
    ),
    (
      'task_link',
      'unchanged',
      'unchanged',
      'not_applicable',
      'task_source_already_present',
    ),
    (
      'task_link',
      'failed',
      'not_merged',
      'not_applicable',
      'task_source_unavailable',
    ),
    (
      'refresh_task_link',
      'unchanged',
      'unchanged',
      'not_applicable',
      'task_source_already_present',
    ),
    (
      'refresh_task_link',
      'failed',
      'not_merged',
      'not_applicable',
      'task_source_unavailable',
    ),
    (
      'task_link_confirm',
      'confirmed',
      'not_merged',
      'not_applicable',
      'not_merged',
    ),
  ]) {
    test(
      '${outcome.$1} distinguishes ${outcome.$2}/${outcome.$3}/${outcome.$4}',
      () {
        final row = taskResult(
          outcome.$1,
          requestId,
          outcome: (outcome.$2, outcome.$3, outcome.$4, outcome.$5),
        );
        final receipt = PanelOnlineTaskReceipt.fromJson(row, requestId);
        expect(receipt.publication, outcome.$3);
        expect(receipt.scheduler, outcome.$4);
        expect(receipt.resultLabel, isNotEmpty);
      },
    );
  }

  test(
    'refresh action, deterministic operation and origin refresh must all differ',
    () {
      for (final change in [
        {'operation_request_id': requestId},
        {'refresh_request_id': taskParent},
        {'refresh_request_id': null},
        {'refresh_request_id': 'F' * 32},
      ]) {
        expect(
          () => PanelOnlineTaskReceipt.fromJson({
            ...taskResult('refresh_task_link', requestId),
            ...change,
          }, requestId),
          throwsFormatException,
        );
      }
    },
  );
}
