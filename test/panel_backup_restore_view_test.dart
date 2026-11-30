import 'dart:async';

import 'package:fls_for_android/features/panel_backup_original_view.dart';
import 'package:fls_for_android/models/panel_backup_restore_receipt.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationId, requestId;
import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_original_view_test.dart'
    show waitForBackupQuery, backgroundBackupView, resumeBackupView;
import 'panel_backup_restore_recovery_test.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';

Future<void> saveRestoreIdentity() async {
  await const SharedPanelActionStore().add(
    PanelActionRecord(
      panelId: 'https://fls.example/panel',
      installationId: installationId,
      kind: 'backup_restore',
      requestId: requestId,
      createdAt: DateTime.utc(2026, 12, 1),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final brightness in Brightness.values) {
    for (final size in [const Size(320, 640), const Size(900, 360)]) {
      for (final action in restoreActions) {
        testWidgets('restore $action original/current ${brightness.name} $size', (
          tester,
        ) async {
          await saveRestoreIdentity();
          final row = restoreOriginal(action: action);
          final receipt = PanelBackupRestoreReceipt.fromJson(row, requestId);
          var originals = 0;
          var currents = 0;
          final api = recordedBackupApi((request) async {
            expect(request.method, 'GET');
            if (request.url.path.contains('/restore-action-requests/')) {
              originals++;
              return backupJson({'ok': true, 'receipt': row});
            }
            expect(
              request.url.path,
              '/panel/api/backup/native/restores/${receipt.restoreId}',
            );
            currents++;
            return backupJson(currentRestorePayload(id: receipt.restoreId));
          });
          addTearDown(api.close);
          final key = await mountScriptLayout(
            tester,
            size,
            brightness,
            Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: PanelBackupOriginalView.restore(
                  manager: PanelBackupManager(api),
                  requestId: requestId,
                  initialRestoreReceipt: receipt,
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
              'backup-restore-$action-${brightness.name}-${size.width.toInt()}';
          await captureScriptLayout(tester, key, '$prefix-result');
          await tapScriptControl(tester, find.byTooltip('查询原恢复结果'));
          await pumpUntil(tester, () => originals == 1);
          await waitForBackupQuery(tester);
          expect(currents, 0);
          await tapScriptControl(tester, find.byTooltip('核对当前恢复'));
          await pumpUntilFound(tester, find.text('当前目录已恢复'));
          await tester.pumpAndSettle();
          await captureScriptLayout(tester, key, '$prefix-current');
          expect(find.text(receipt.resultLabel), findsOneWidget);
          expect(find.text(receipt.detailLabel), findsOneWidget);
          expect(find.text('打开恢复记录'), findsOneWidget);
          expect(currents, 1);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  for (final current in [false, true]) {
    for (final status in [200, 401]) {
      for (final change in ['background', 'covered', 'manager']) {
        testWidgets(
          'restore $change ignores late $status ${current ? 'current' : 'original'} and permits fresh query',
          (tester) async {
            await saveRestoreIdentity();
            final waiting = Completer<void>();
            var reads = 0;
            var unauthorized = 0;
            final api = recordedBackupApi((request) async {
              expect(request.method, 'GET');
              expect(
                request.url.path,
                '/panel/api/backup/native/${current ? 'restores' : 'restore-action-requests'}/$requestId',
              );
              reads++;
              await waiting.future;
              return backupJson(
                current
                    ? currentRestorePayload()
                    : {'ok': true, 'receipt': restoreOriginal()},
                status,
              );
            });
            addTearDown(api.close);
            final nav = GlobalKey<NavigatorState>();
            Widget home(PanelBackupManager manager) => MaterialApp(
              navigatorKey: nav,
              home: Scaffold(
                body: SingleChildScrollView(
                  child: PanelBackupOriginalView.restore(
                    manager: manager,
                    requestId: requestId,
                    initialRestoreReceipt: current
                        ? PanelBackupRestoreReceipt.fromJson(
                            restoreOriginal(),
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
              (widget) =>
                  widget is IconButton &&
                  widget.tooltip == (current ? '核对当前恢复' : '查询原恢复结果'),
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
                    builder: (_) => const Scaffold(body: Text('覆盖页面')),
                  ),
                ),
              );
              await tester.pumpAndSettle();
            } else {
              await tester.pumpWidget(home(PanelBackupManager(api)));
              await tester.pump();
            }
            waiting.complete();
            await waitForBackupQuery(tester);
            await tester.pumpAndSettle();
            expect(unauthorized, 0);
            if (change == 'background') {
              await resumeBackupView(tester);
            } else if (change == 'covered') {
              nav.currentState!.pop();
              await tester.pumpAndSettle();
            }
            expect(find.text(current ? '当前目录已恢复' : '恢复提交已受理'), findsNothing);
            if (current) expect(find.text('恢复提交已受理'), findsOneWidget);
            expect(tester.widget<IconButton>(query).onPressed, isNotNull);
            await tester.tap(query);
            await pumpUntil(tester, () => reads == 2);
            await waitForBackupQuery(tester);
            await tester.pumpAndSettle();
            expect(unauthorized, status == 401 ? 1 : 0);
            expect(
              find.text(current ? '当前目录已恢复' : '恢复提交已受理'),
              status == 200 ? findsOneWidget : findsNothing,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}
