import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_backup_view.dart';
import 'package:fls_for_android/models/panel_backup.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show requestId;
import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_preflight_recovery_test.dart' show currentPreflightPayload;
import 'panel_backup_original_view_test.dart'
    show waitForBackupQuery, backgroundBackupView, resumeBackupView;
import 'panel_backup_restore_recovery_test.dart';
import 'panel_backup_restore_view_test.dart' show saveRestoreIdentity;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

class RestoreFlowFixture {
  RestoreFlowFixture(this.action);
  final String action;
  final calls = <http.Request>[];
  String? actionId;
  Completer<void>? beforeCapability;
  Completer<void>? beforeResponse;
  int responseStatus = 503;

  Future<http.Response> handle(http.Request request) async {
    calls.add(request);
    final path = request.url.path;
    if (path.endsWith('/restore-action-capabilities')) {
      await beforeCapability?.future;
      return backupJson(
        restoreCapabilities(),
        beforeCapability == null ? 200 : responseStatus,
      );
    }
    if (request.method == 'POST') {
      actionId = (jsonDecode(request.body) as Map)['request_id'] as String;
      expect(path, switch (action) {
        'submit' => '/panel/api/backup/native/restores',
        'resolve' => '/panel/api/backup/native/restores/$restoreTarget/resolve',
        _ =>
          '/panel/api/backup/native/restores/$restoreTarget/recover-directories',
      });
      expect(jsonDecode(request.body)['record_result'], true);
      await beforeResponse?.future;
      return backupJson({
        'ok': responseStatus == 200,
        'msg': 'fixture response lost',
        'receipt': restoreOriginal(id: actionId!, action: action),
      }, responseStatus);
    }
    if (path.contains('/restore-action-requests/')) {
      return backupJson({
        'ok': true,
        'receipt': restoreOriginal(id: path.split('/').last, action: action),
      });
    }
    if (path.contains('/restores/')) {
      return backupJson(
        currentRestorePayload(
          id: action == 'submit' ? actionId! : restoreTarget,
        ),
      );
    }
    if (path.endsWith('/capabilities')) {
      return backupJson({
        'ok': true,
        'items': ['data', 'scripts'],
        'formats': ['tar.gz'],
        'upload_limit_bytes': 10000,
        'extracted_limit_bytes': 10000,
        'entry_limit': 100,
        'preflight_enabled': true,
        'restore_enabled': true,
        'preflight_limit': 5,
        'preflight_ttl_seconds': 300,
      });
    }
    if (path.endsWith('/files') || path.endsWith('/jobs')) {
      return backupJson({
        'ok': true,
        'items': [],
        'page': 1,
        'pages': 1,
        'total': 0,
      });
    }
    if (path.endsWith('/restore-maintenance')) {
      return backupJson({'ok': false}, 404);
    }
    throw StateError('Unexpected restore request $path');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in restoreActions) {
    for (final boundary in ['capability', 'response']) {
      for (final status in [200, 401]) {
        for (final lifecycle in ['background', 'covered', 'replacement']) {
          testWidgets(
            '$action $boundary late $status after $lifecycle is isolated',
            (tester) async {
              final release = Completer<void>();
              final fixture = RestoreFlowFixture(action)
                ..responseStatus = status;
              if (boundary == 'capability') {
                fixture.beforeCapability = release;
              } else {
                fixture.beforeResponse = release;
              }
              final api = recordedBackupApi(fixture.handle);
              addTearDown(api.close);
              var unauthorized = 0;
              final manager = PanelBackupManager(api);
              var currentManager = manager;
              late StateSetter rebuild;
              final navigator = GlobalKey<NavigatorState>();
              await tester.pumpWidget(
                MaterialApp(
                  navigatorKey: navigator,
                  home: StatefulBuilder(
                    builder: (context, update) {
                      rebuild = update;
                      return PanelBackupView(
                        manager: currentManager,
                        onUnauthorized: (_) async {
                          unauthorized++;
                        },
                        initialPreflight: action == 'submit'
                            ? PanelBackupPreflight.fromJson(
                                currentPreflightPayload(),
                              )
                            : null,
                        initialRestore: action == 'submit'
                            ? null
                            : PanelBackupRestore.fromJson(
                                currentRestorePayload(
                                  id: restoreTarget,
                                  state: 'unknown',
                                  directory: action == 'recover_directories',
                                ),
                              ),
                      );
                    },
                  ),
                ),
              );
              final control = find.text(switch (action) {
                'submit' => '检查并提交恢复',
                'resolve' => '确认原目录未变',
                _ => '恢复目录现场',
              });
              await pumpUntilFound(tester, control);
              await tester.pumpAndSettle();
              await tapScriptControl(tester, control);
              await tapScriptControl(
                tester,
                find.text(switch (action) {
                  'submit' => '提交恢复',
                  'resolve' => '我已检查并确认',
                  _ => '确认恢复现场',
                }),
              );
              await pumpUntil(
                tester,
                () => boundary == 'capability'
                    ? fixture.calls.any(
                        (r) =>
                            r.url.path.endsWith('/restore-action-capabilities'),
                      )
                    : fixture.calls.any((r) => r.method == 'POST'),
              );
              if (lifecycle == 'background') {
                backgroundBackupView(tester);
              } else if (lifecycle == 'covered') {
                unawaited(
                  navigator.currentState!.push(
                    MaterialPageRoute<void>(
                      builder: (_) => const Scaffold(body: Text('Other view')),
                    ),
                  ),
                );
                await tester.pumpAndSettle();
              } else {
                rebuild(() => currentManager = PanelBackupManager(api));
              }
              await tester.pump();
              release.complete();
              if (lifecycle == 'replacement') {
                await pumpUntilFound(tester, control);
              }
              await tester.pumpAndSettle();
              if (lifecycle == 'background') {
                await resumeBackupView(tester);
              } else if (lifecycle == 'covered') {
                navigator.currentState!.pop();
              }
              await tester.pumpAndSettle();
              expect(unauthorized, 0);
              final rows = await const SharedPanelActionStore().load(
                api.panelId,
              );
              if (boundary == 'capability') {
                expect(rows, isEmpty);
                expect(fixture.calls.where((r) => r.method == 'POST'), isEmpty);
                final button = tester.widget<ButtonStyleButton>(
                  find
                      .ancestor(
                        of: control,
                        matching: find.byWidgetPredicate(
                          (w) => w is ButtonStyleButton,
                        ),
                      )
                      .first,
                );
                expect(button.onPressed, isNotNull);
              } else {
                expect(rows.length, 1);
                expect(
                  manager.recovery.find(rows.single.requestId)!.restoreOriginal,
                  isNull,
                );
                if (lifecycle == 'replacement') {
                  expect(find.byTooltip('查询原恢复结果'), findsNothing);
                  PanelActionReceipt? recovered;
                  final query = PanelActionRecoveryManager(
                    api,
                    const SharedPanelActionStore(),
                  ).query(rows.single).then((value) => recovered = value);
                  await pumpUntil(tester, () => recovered != null);
                  await query;
                  expect(recovered!.backupRestore!.action, action);
                } else {
                  await pumpUntilFound(tester, find.byTooltip('查询原恢复结果'));
                  final query = find.byWidgetPredicate(
                    (w) => w is IconButton && w.tooltip == '查询原恢复结果',
                  );
                  expect(tester.widget<IconButton>(query).onPressed, isNotNull);
                  await tapScriptControl(tester, find.byTooltip('查询原恢复结果'));
                  await pumpUntilFound(
                    tester,
                    find.text(switch (action) {
                      'submit' => '恢复提交已受理',
                      'resolve' => '已保存人工确认：恢复未应用',
                      _ => '本次已回滚未完成的目录替换',
                    }),
                  );
                }
                expect(
                  fixture.calls.where((r) => r.method == 'POST').length,
                  1,
                );
                expect(
                  fixture.calls.where(
                    (r) =>
                        r.method == 'GET' && r.url.path.contains('/restores/'),
                  ),
                  isEmpty,
                );
              }
              expect(tester.takeException(), isNull);
            },
            timeout: const Timeout(Duration(minutes: 1)),
          );
        }
      }
    }

    testWidgets(
      '$action native confirmation and lost reply keep original/current separate',
      (tester) async {
        final fixture = RestoreFlowFixture(action);
        final api = recordedBackupApi(fixture.handle);
        addTearDown(api.close);
        final manager = PanelBackupManager(api);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelBackupView(
              manager: manager,
              onUnauthorized: (_) async {},
              initialPreflight: action == 'submit'
                  ? PanelBackupPreflight.fromJson(currentPreflightPayload())
                  : null,
              initialRestore: action == 'submit'
                  ? null
                  : PanelBackupRestore.fromJson(
                      currentRestorePayload(
                        id: restoreTarget,
                        state: 'unknown',
                        directory: action == 'recover_directories',
                      ),
                    ),
            ),
          ),
        );
        final control = find.text(switch (action) {
          'submit' => '检查并提交恢复',
          'resolve' => '确认原目录未变',
          _ => '恢复目录现场',
        });
        await pumpUntilFound(tester, control);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, control);
        final confirmation = find.text(switch (action) {
          'submit' => '提交恢复',
          'resolve' => '我已检查并确认',
          _ => '确认恢复现场',
        });
        await pumpUntilFound(tester, confirmation);
        expect(fixture.calls.where((r) => r.method == 'POST'), isEmpty);
        await tapScriptControl(tester, confirmation);
        await pumpUntilFound(tester, find.byTooltip('查询原恢复结果'));
        await pumpUntil(
          tester,
          () =>
              tester
                  .widget<IconButton>(
                    find.byWidgetPredicate(
                      (w) => w is IconButton && w.tooltip == '查询原恢复结果',
                    ),
                  )
                  .onPressed !=
              null,
        );
        expect(fixture.calls.where((r) => r.method == 'POST').length, 1);
        expect(
          fixture.calls.where(
            (r) => r.method == 'GET' && r.url.path.contains('/restores/'),
          ),
          isEmpty,
        );
        expect(
          fixture.calls.where(
            (r) => r.url.path.contains('/restore-action-requests/'),
          ),
          isEmpty,
        );
        await tapScriptControl(tester, find.byTooltip('查询原恢复结果'));
        final label = switch (action) {
          'submit' => '恢复提交已受理',
          'resolve' => '已保存人工确认：恢复未应用',
          _ => '本次已回滚未完成的目录替换',
        };
        await pumpUntilFound(tester, find.text(label));
        await waitForBackupQuery(tester);
        expect(
          fixture.calls.where(
            (r) => r.method == 'GET' && r.url.path.contains('/restores/'),
          ),
          isEmpty,
        );
        await tapScriptControl(tester, find.byTooltip('核对当前恢复'));
        await pumpUntilFound(tester, find.text('当前目录已恢复'));
        expect(find.text(label), findsOneWidget);
        expect(fixture.calls.where((r) => r.method == 'POST').length, 1);
        expect(
          (await const SharedPanelActionStore().load(api.panelId)).single.kind,
          'backup_restore',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$action background invalidates open confirmation before dispatch',
      (tester) async {
        final fixture = RestoreFlowFixture(action);
        final api = recordedBackupApi(fixture.handle);
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelBackupView(
              manager: PanelBackupManager(api),
              onUnauthorized: (_) async {},
              initialPreflight: action == 'submit'
                  ? PanelBackupPreflight.fromJson(currentPreflightPayload())
                  : null,
              initialRestore: action == 'submit'
                  ? null
                  : PanelBackupRestore.fromJson(
                      currentRestorePayload(
                        id: restoreTarget,
                        state: 'unknown',
                        directory: action == 'recover_directories',
                      ),
                    ),
            ),
          ),
        );
        final label = switch (action) {
          'submit' => '检查并提交恢复',
          'resolve' => '确认原目录未变',
          _ => '恢复目录现场',
        };
        await pumpUntilFound(tester, find.text(label));
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text(label));
        await tester.pumpAndSettle();
        backgroundBackupView(tester);
        await tester.pumpAndSettle();
        await resumeBackupView(tester);
        expect(find.byType(AlertDialog), findsNothing);
        expect(fixture.calls.where((r) => r.method == 'POST'), isEmpty);
        expect(await const SharedPanelActionStore().load(api.panelId), isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'reconstructed restore index reads original, then explicitly opens current record',
    (tester) async {
      await saveRestoreIdentity();
      final fixture = RestoreFlowFixture('submit')..actionId = requestId;
      final api = recordedBackupApi(fixture.handle);
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelActionRecoveryView(
            manager: PanelActionRecoveryManager(
              api,
              const SharedPanelActionStore(),
            ),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('恢复提交与目录处理'));
      expect(fixture.calls, isEmpty);
      await tapScriptControl(tester, find.byTooltip('查询原请求'));
      await pumpUntilFound(tester, find.text('恢复提交已受理'));
      expect(find.text('打开恢复记录'), findsNothing);
      await tapScriptControl(tester, find.byTooltip('核对当前恢复'));
      await pumpUntilFound(tester, find.text('打开恢复记录'));
      await waitForBackupQuery(tester);
      await tapScriptControl(tester, find.text('打开恢复记录'));
      await pumpUntilFound(tester, find.text('恢复与目录现场'));
      expect(find.text('查询当前恢复与目录现场'), findsOneWidget);
      expect(fixture.calls.every((r) => r.method == 'GET'), true);
      expect(
        fixture.calls
            .where((r) => r.url.path.endsWith('/restores/$requestId'))
            .length,
        1,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
