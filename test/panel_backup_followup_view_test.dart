import 'dart:async';

import 'package:fls_for_android/features/panel_backup_original_view.dart';
import 'package:fls_for_android/models/panel_backup_followup_receipt.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationId, requestId;
import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_followup_recovery_test.dart';
import 'panel_backup_original_view_test.dart'
    show waitForBackupQuery, backgroundBackupView, resumeBackupView;
import 'panel_backup_restore_recovery_test.dart'
    show currentRestorePayload, restoreTarget;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

Map<String, Object?> followupCurrent({
  String action = 'reload_scheduler',
  String operationId = requestId,
  String state = 'succeeded',
  bool cleanup = false,
}) {
  final payload = currentRestorePayload(id: restoreTarget);
  final restore = payload['restore'] as Map<String, Object?>;
  final scheduler = action == 'reload_scheduler';
  if (!scheduler) restore['restore_dependencies'] = true;
  restore[scheduler ? 'scheduler' : 'dependencies'] = {
    'state': state,
    'operation_id': operationId,
    if (scheduler) 'required': true,
    'error': '',
    'output': '',
    'cleanup_required': cleanup,
  };
  return payload;
}

Future<void> saveFollowupIdentity() => const SharedPanelActionStore()
    .add(
      PanelActionRecord(
        panelId: 'https://fls.example/panel',
        installationId: installationId,
        kind: 'backup_followup',
        requestId: requestId,
        createdAt: DateTime.utc(2026, 12, 1),
      ),
    )
    .then((_) {});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final brightness in Brightness.values) {
    for (final size in [const Size(320, 640), const Size(900, 360)]) {
      for (final action in followupActions) {
        testWidgets(
          'followup $action original/current ${brightness.name} $size',
          (tester) async {
            await saveFollowupIdentity();
            final row = followupOriginal(action: action);
            final receipt = PanelBackupFollowupReceipt.fromJson(row, requestId);
            var originals = 0;
            var currents = 0;
            final api = recordedBackupApi((request) async {
              expect(request.method, 'GET');
              if (request.url.path.contains('/followup-action-requests/')) {
                originals++;
                return backupJson({'ok': true, 'receipt': row});
              }
              expect(
                request.url.path,
                '/panel/api/backup/native/restores/$restoreTarget',
              );
              currents++;
              return backupJson(
                followupCurrent(
                  action: action,
                  operationId: receipt.operationId,
                ),
              );
            });
            addTearDown(api.close);
            final key = await mountScriptLayout(
              tester,
              size,
              brightness,
              Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: PanelBackupOriginalView.followup(
                    manager: PanelBackupManager(api),
                    requestId: requestId,
                    initialFollowupReceipt: receipt,
                    expectedInstallation: installationId,
                    isCurrent: () => true,
                    onUnauthorized: (_) async {},
                    onOpenRestore: (_) {},
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(originals + currents, 0);
            final prefix =
                'backup-followup-$action-${brightness.name}-${size.width.toInt()}';
            await captureScriptLayout(tester, key, '$prefix-result');
            await tapScriptControl(tester, find.byTooltip('查询原后续处理结果'));
            await pumpUntil(tester, () => originals == 1);
            await waitForBackupQuery(tester);
            expect(currents, 0);
            await tapScriptControl(tester, find.byTooltip('核对当前后续处理'));
            await pumpUntilFound(
              tester,
              find.text(switch (action) {
                'reload_scheduler' => '当前调度器已加载',
                'install_dependencies' => '当前依赖安装已完成',
                _ => '当前依赖资源已清理',
              }),
            );
            await tester.pumpAndSettle();
            await captureScriptLayout(tester, key, '$prefix-current');
            expect(find.text(receipt.resultLabel), findsOneWidget);
            expect(find.text(receipt.detailLabel), findsOneWidget);
            expect(currents, 1);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets(
    'new current operation cannot overwrite accepted cleanup intent',
    (tester) async {
      await saveFollowupIdentity();
      final receipt = PanelBackupFollowupReceipt.fromJson(
        followupOriginal(
          action: 'cleanup_dependencies',
          status: 'accepted',
          code: 'dependency_cleanup_requested',
        ),
        requestId,
      );
      final api = recordedBackupApi((request) async {
        expect(request.method, 'GET');
        return backupJson(followupCurrent(action: 'cleanup_dependencies'));
      });
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PanelBackupOriginalView.followup(
              manager: PanelBackupManager(api),
              requestId: requestId,
              initialFollowupReceipt: receipt,
              isCurrent: () => true,
              onUnauthorized: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('核对当前后续处理'));
      await pumpUntilFound(tester, find.text('当前后续操作已更换'));
      expect(find.text('依赖清理请求已受理'), findsOneWidget);
      expect(find.text('本次已清理依赖资源'), findsNothing);
    },
  );

  for (final current in [false, true]) {
    for (final status in [200, 401]) {
      for (final change in ['background', 'covered', 'manager']) {
        testWidgets(
          'followup $change late $status ${current ? 'current' : 'original'} is isolated',
          (tester) async {
            await saveFollowupIdentity();
            final release = Completer<void>();
            var reads = 0;
            var unauthorized = 0;
            final api = recordedBackupApi((request) async {
              expect(request.method, 'GET');
              expect(
                request.url.path,
                '/panel/api/backup/native/${current ? 'restores/$restoreTarget' : 'followup-action-requests/$requestId'}',
              );
              reads++;
              await release.future;
              return backupJson(
                current
                    ? followupCurrent()
                    : {'ok': true, 'receipt': followupOriginal()},
                status,
              );
            });
            addTearDown(api.close);
            final nav = GlobalKey<NavigatorState>();
            Widget home(PanelBackupManager manager) => MaterialApp(
              navigatorKey: nav,
              home: Scaffold(
                body: SingleChildScrollView(
                  child: PanelBackupOriginalView.followup(
                    manager: manager,
                    requestId: requestId,
                    initialFollowupReceipt: current
                        ? PanelBackupFollowupReceipt.fromJson(
                            followupOriginal(),
                            requestId,
                          )
                        : null,
                    isCurrent: () => true,
                    onUnauthorized: (_) async {
                      unauthorized++;
                    },
                  ),
                ),
              ),
            );
            await tester.pumpWidget(home(PanelBackupManager(api)));
            await tester.pumpAndSettle();
            final query = find.byWidgetPredicate(
              (w) =>
                  w is IconButton &&
                  w.tooltip == (current ? '核对当前后续处理' : '查询原后续处理结果'),
            );
            await tester.tap(query);
            await pumpUntil(tester, () => reads == 1);
            if (change == 'background') {
              backgroundBackupView(tester);
              await tester.pump();
            } else if (change == 'covered') {
              unawaited(
                nav.currentState!.push(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(body: Text('Other view')),
                  ),
                ),
              );
              await tester.pumpAndSettle();
            } else {
              await tester.pumpWidget(home(PanelBackupManager(api)));
              await tester.pump();
            }
            release.complete();
            await waitForBackupQuery(tester);
            await tester.pumpAndSettle();
            expect(unauthorized, 0);
            if (change == 'background') {
              await resumeBackupView(tester);
            } else if (change == 'covered') {
              nav.currentState!.pop();
              await tester.pumpAndSettle();
            }
            expect(
              find.text(current ? '当前调度器已加载' : '本次调度器已重新加载'),
              findsNothing,
            );
            expect(tester.widget<IconButton>(query).onPressed, isNotNull);
            await tester.tap(query);
            await pumpUntil(tester, () => reads == 2);
            await waitForBackupQuery(tester);
            expect(unauthorized, status == 401 ? 1 : 0);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}
