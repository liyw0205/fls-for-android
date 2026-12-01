import 'dart:async';

import 'package:fls_for_android/features/panel_backup_maintenance_original_view.dart';
import 'package:fls_for_android/models/panel_backup_maintenance_receipt.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationId, requestId;
import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_maintenance_recovery_test.dart';
import 'panel_backup_original_view_test.dart'
    show waitForBackupQuery, backgroundBackupView, resumeBackupView;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

Map<String, Object?> maintenanceCurrent(String action) => switch (action) {
  'acknowledge_archive' => {'ok': true, 'maintenance': null},
  'cleanup_dependencies' => {
    'ok': true,
    'dependency': {
      'request_id': maintenanceTarget,
      'operation_id': maintenanceOperation,
      'version': 'e' * 64,
      'state': 'finalized',
      'resource_state': 'cleaned',
      'receipt_state': 'unavailable',
      'owner_active': false,
      'cleanup_allowed': false,
      'original_result': 'unknown',
      'evidence_retained': true,
    },
  },
  _ => {
    'ok': true,
    'directory': {
      'request_id': maintenanceTarget,
      'version': 'e' * 64,
      'state': action == 'finalize_directories' ? 'finalized' : 'rolled_back',
      'outcome': 'not_applied',
      'restore_items': ['scripts'],
      'receipt_state': 'unavailable',
      'active': false,
      'recover_allowed': false,
      'finalize_allowed': action != 'finalize_directories',
      'evidence_retained': true,
    },
  },
};

Future<void> saveMaintenanceIdentity() async {
  await const SharedPanelActionStore().add(
    PanelActionRecord(
      panelId: 'https://fls.example/panel',
      installationId: installationId,
      kind: 'backup_maintenance',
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
      for (final action in maintenanceActions) {
        testWidgets(
          'maintenance $action original/current ${brightness.name} $size',
          (tester) async {
            await saveMaintenanceIdentity();
            final row = maintenanceOriginal(action: action);
            final receipt = PanelBackupMaintenanceReceipt.fromJson(
              row,
              requestId,
            );
            var originals = 0;
            var currents = 0;
            final api = recordedBackupApi((request) async {
              expect(request.method, 'GET');
              if (request.url.path.contains('/maintenance-action-requests/')) {
                originals++;
                return backupJson({'ok': true, 'receipt': row});
              }
              expect(
                request.url.path,
                '/panel/api/backup/native/${switch (action) {
                  'cleanup_dependencies' => 'dependency-maintenance/$maintenanceTarget/$maintenanceOperation',
                  'acknowledge_archive' => 'restore-maintenance',
                  _ => 'directory-maintenance/$maintenanceTarget',
                }}',
              );
              currents++;
              return backupJson(maintenanceCurrent(action));
            });
            addTearDown(api.close);
            final key = await mountScriptLayout(
              tester,
              size,
              brightness,
              Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: PanelBackupMaintenanceOriginalView(
                    manager: PanelBackupManager(api),
                    requestId: requestId,
                    initialReceipt: receipt,
                    expectedInstallation: installationId,
                    isCurrent: () => true,
                    onUnauthorized: (_) async {},
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(originals + currents, 0);
            final prefix =
                'backup-maintenance-$action-${brightness.name}-${size.width.toInt()}';
            await captureScriptLayout(tester, key, '$prefix-result');
            await tapScriptControl(tester, find.byTooltip('查询原维护结果'));
            await pumpUntil(tester, () => originals == 1);
            await waitForBackupQuery(tester);
            expect(currents, 0);
            await tapScriptControl(tester, find.text('查询当前现场'));
            await pumpUntilFound(
              tester,
              find.text(switch (action) {
                'cleanup_dependencies' => '当前依赖维护已结束',
                'acknowledge_archive' => '当前没有待确认的归档维护提示',
                _ => '当前清单：原目录已回滚',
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

  for (final current in [false, true]) {
    for (final status in [200, 401]) {
      for (final boundary in ['background', 'covered', 'manager']) {
        testWidgets(
          'maintenance $boundary late $status ${current ? 'current' : 'original'} is ignored',
          (tester) async {
            await saveMaintenanceIdentity();
            final pending = Completer<http.Response>();
            var queries = 0;
            var unauthorized = 0;
            var accepted = 0;
            var visible = true;
            final api = recordedBackupApi((_) async {
              queries++;
              return pending.future;
            });
            addTearDown(api.close);
            final receipt = PanelBackupMaintenanceReceipt.fromJson(
              maintenanceOriginal(),
              requestId,
            );
            Widget view(PanelBackupManager manager) => MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: PanelBackupMaintenanceOriginalView(
                    manager: manager,
                    requestId: requestId,
                    initialReceipt: current ? receipt : null,
                    isCurrent: () => visible,
                    onUnauthorized: (_) async {
                      unauthorized++;
                    },
                    onCurrent: (_) => accepted++,
                  ),
                ),
              ),
            );
            final first = PanelBackupManager(api);
            await tester.pumpWidget(view(first));
            await tester.pumpAndSettle();
            await tester.tap(
              current ? find.text('查询当前现场') : find.byTooltip('查询原维护结果'),
            );
            await pumpUntil(tester, () => queries == 1);
            if (boundary == 'background') {
              backgroundBackupView(tester);
              await tester.pump();
            } else if (boundary == 'covered') {
              visible = false;
            } else {
              await tester.pumpWidget(view(PanelBackupManager(api)));
            }
            pending.complete(
              status == 401
                  ? backupJson({'ok': false}, 401)
                  : backupJson(
                      current
                          ? maintenanceCurrent('recover_directories')
                          : {'ok': true, 'receipt': maintenanceOriginal()},
                    ),
            );
            await tester.runAsync(() async {
              await pending.future;
              for (var frame = 0; frame < 10; frame++) {
                await Future<void>.delayed(Duration.zero);
              }
            });
            await tester.pumpAndSettle();
            if (boundary == 'background') await resumeBackupView(tester);
            expect(unauthorized, 0);
            expect(accepted, 0);
            expect(find.text('当前清单：原目录已回滚'), findsNothing);
            if (!current) expect(find.text(receipt.resultLabel), findsNothing);
            expect(tester.takeException(), isNull);
            if (boundary == 'covered' && status == 200) {
              visible = true;
              await tester.pump();
              final query = current
                  ? find.text('查询当前现场')
                  : find.byTooltip('查询原维护结果');
              await tester.tap(query);
              await pumpUntil(tester, () => queries == 2);
              await waitForBackupQuery(tester);
              expect(unauthorized, 0);
              if (current) {
                expect(accepted, 1);
                expect(find.text('当前清单：原目录已回滚'), findsOneWidget);
              } else {
                expect(find.text(receipt.resultLabel), findsOneWidget);
              }
              expect(tester.takeException(), isNull);
            }
          },
        );
      }
    }
  }
}
