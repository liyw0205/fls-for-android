import 'dart:async';

import 'package:fls_for_android/features/panel_backup_original_view.dart';
import 'package:fls_for_android/models/panel_backup_preflight_receipt.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationId, requestId;
import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_original_view_test.dart'
    show waitForBackupQuery, backgroundBackupView, resumeBackupView;
import 'panel_backup_preflight_recovery_test.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';

Future<void> savePreflightIdentity() => const SharedPanelActionStore()
    .add(
      PanelActionRecord(
        panelId: 'https://fls.example/panel',
        installationId: installationId,
        kind: 'backup_preflight',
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
      for (final action in ['upload', 'cancel']) {
        testWidgets(
          'preflight $action original/current ${brightness.name} $size',
          (tester) async {
            await savePreflightIdentity();
            final row = preflightOriginal(action: action);
            var originals = 0;
            var currents = 0;
            final api = recordedBackupApi((request) async {
              expect(request.method, 'GET');
              if (request.url.path.contains('/preflight-action-requests/')) {
                originals++;
                return backupJson({'ok': true, 'receipt': row});
              }
              expect(
                request.url.path,
                '/panel/api/backup/native/preflights/${row['preflight_id']}',
              );
              currents++;
              final current = currentPreflightPayload(
                action == 'upload' ? 'ready' : 'cancelled',
              );
              (current['preflight'] as Map)['preflight_id'] =
                  row['preflight_id'];
              return backupJson(current);
            });
            addTearDown(api.close);
            final receipt = PanelBackupPreflightReceipt.fromJson(
              row,
              requestId,
            );
            final key = await mountScriptLayout(
              tester,
              size,
              brightness,
              Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: PanelBackupOriginalView.preflight(
                    manager: PanelBackupManager(api),
                    requestId: requestId,
                    initialPreflightReceipt: receipt,
                    expectedInstallation: installationId,
                    isCurrent: () => true,
                    onUnauthorized: (_) async {},
                    onOpenPreflight: action == 'upload' ? (_) {} : null,
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(originals + currents, 0);
            final prefix =
                'backup-preflight-$action-${brightness.name}-${size.width.toInt()}';
            await captureScriptLayout(tester, key, '$prefix-result');
            await tapScriptControl(tester, find.byTooltip('查询原预检查结果'));
            await pumpUntil(tester, () => originals == 1);
            await waitForBackupQuery(tester);
            expect(currents, 0);
            await tapScriptControl(tester, find.byTooltip('核对当前预检查'));
            await pumpUntilFound(
              tester,
              find.text(action == 'upload' ? '当前预检查已完成' : '当前预检查已取消'),
            );
            await tester.pumpAndSettle();
            await captureScriptLayout(tester, key, '$prefix-current');
            expect(find.text(receipt.resultLabel), findsOneWidget);
            expect(currents, 1);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final current in [false, true]) {
    for (final status in [200, 401]) {
      for (final change in ['background', 'covered', 'manager']) {
        testWidgets(
          'preflight $change drops late $status ${current ? 'current' : 'original'} then permits fresh read',
          (tester) async {
            await savePreflightIdentity();
            final waiting = Completer<void>();
            var reads = 0;
            var unauthorized = 0;
            final api = recordedBackupApi((request) async {
              expect(request.method, 'GET');
              expect(
                request.url.path,
                '/panel/api/backup/native/${current ? 'preflights' : 'preflight-action-requests'}/$requestId',
              );
              reads++;
              await waiting.future;
              return backupJson(
                current
                    ? currentPreflightPayload()
                    : {'ok': true, 'receipt': preflightOriginal()},
                status,
              );
            });
            addTearDown(api.close);
            final nav = GlobalKey<NavigatorState>();
            Widget home(PanelBackupManager manager) => MaterialApp(
              navigatorKey: nav,
              home: Scaffold(
                body: PanelBackupOriginalView.preflight(
                  manager: manager,
                  requestId: requestId,
                  initialPreflightReceipt: current
                      ? PanelBackupPreflightReceipt.fromJson(
                          preflightOriginal(),
                          requestId,
                        )
                      : null,
                  isCurrent: () => true,
                  onUnauthorized: (_) async {
                    unauthorized++;
                  },
                ),
              ),
            );
            await tester.pumpWidget(home(PanelBackupManager(api)));
            await tester.pumpAndSettle();
            final query = find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton &&
                  widget.tooltip == (current ? '核对当前预检查' : '查询原预检查结果'),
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
            expect(find.text(current ? '当前预检查已完成' : '预检查上传已受理'), findsNothing);
            if (current) expect(find.text('预检查上传已受理'), findsOneWidget);
            expect(tester.widget<IconButton>(query).onPressed, isNotNull);
            await tester.tap(query);
            await pumpUntil(tester, () => reads == 2);
            await waitForBackupQuery(tester);
            await tester.pumpAndSettle();
            expect(unauthorized, status == 401 ? 1 : 0);
            expect(
              find.text(current ? '当前预检查已完成' : '预检查上传已受理'),
              status == 200 ? findsOneWidget : findsNothing,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('current preflight 404 cannot erase upload admission', (
    tester,
  ) async {
    await savePreflightIdentity();
    var reads = 0;
    final api = recordedBackupApi((request) async {
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/panel/api/backup/native/preflights/$requestId',
      );
      reads++;
      return backupJson({'ok': false}, 404);
    });
    addTearDown(api.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PanelBackupOriginalView.preflight(
            manager: PanelBackupManager(api),
            requestId: requestId,
            initialPreflightReceipt: PanelBackupPreflightReceipt.fromJson(
              preflightOriginal(),
              requestId,
            ),
            isCurrent: () => true,
            onUnauthorized: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('核对当前预检查'));
    await pumpUntil(tester, () => reads == 1);
    await waitForBackupQuery(tester);
    expect(find.text('预检查上传已受理'), findsOneWidget);
    expect(find.text('尚未核对'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
