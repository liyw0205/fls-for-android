import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_backup_view.dart';
import 'package:fls_for_android/features/panel_dependency_maintenance_view.dart';
import 'package:fls_for_android/features/panel_directory_maintenance_view.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_maintenance_recovery_test.dart';
import 'panel_backup_maintenance_view_test.dart' show maintenanceCurrent;
import 'panel_backup_original_view_test.dart'
    show backgroundBackupView, resumeBackupView, waitForBackupQuery;
import 'panel_backup_restore_flow_test.dart' show RestoreFlowFixture;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

String maintenanceControl(String action) => switch (action) {
  'recover_directories' => '恢复目录现场',
  'finalize_directories' => '结束现场维护',
  'cleanup_dependencies' => '清理依赖资源',
  _ => '确认维护已核对',
};

String maintenanceConfirm(String action) => switch (action) {
  'recover_directories' => '确认恢复现场',
  'finalize_directories' => '确认结束维护',
  'cleanup_dependencies' => '确认清理资源',
  _ => '确认已核对',
};

class MaintenanceFlowFixture extends RestoreFlowFixture {
  MaintenanceFlowFixture(this.maintenance) : super('submit');
  final String maintenance;
  String boundary = 'response';
  int status = 503;
  Completer<void>? gate;
  String? sentId;
  bool malformed = false;

  Map<String, Object?> get row {
    final payload = maintenanceCurrent(maintenance);
    if (maintenance == 'cleanup_dependencies') {
      return {
        ...payload['dependency'] as Map<String, Object?>,
        'state': 'pending',
        'resource_state': 'pending',
        'cleanup_allowed': true,
      };
    }
    return {
      ...payload['directory'] as Map<String, Object?>,
      'state': maintenance == 'recover_directories'
          ? 'prepared'
          : 'rolled_back',
      'outcome': maintenance == 'recover_directories'
          ? 'pending'
          : 'not_applied',
      'recover_allowed': true,
      'finalize_allowed': maintenance == 'finalize_directories',
    };
  }

  @override
  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (path.endsWith('/maintenance-action-capabilities')) {
      calls.add(request);
      if (boundary == 'capability') await gate?.future;
      return backupJson(
        malformed
            ? {'ok': true, 'capabilities': null}
            : maintenanceCapabilities(),
        boundary == 'capability' ? status : 200,
      );
    }
    if (request.method == 'POST') {
      calls.add(request);
      final body = jsonDecode(request.body) as Map;
      sentId = body['request_id'] as String;
      expect(body['record_result'], true);
      expect(body.length, maintenance == 'acknowledge_archive' ? 2 : 4);
      if (maintenance != 'acknowledge_archive') {
        expect(body['confirm'], true);
        expect(body['version'], 'e' * 64);
      }
      if (boundary == 'response') await gate?.future;
      return backupJson({
        'ok': status == 200,
        'receipt': maintenanceOriginal(id: sentId!, action: maintenance),
      }, status);
    }
    if (path.contains('/maintenance-action-requests/')) {
      calls.add(request);
      return backupJson({
        'ok': true,
        'receipt': maintenanceOriginal(id: sentId!, action: maintenance),
      });
    }
    if (path.endsWith('/capabilities')) {
      calls.add(request);
      return backupJson({
        'ok': true,
        'items': ['data', 'scripts'],
        'formats': ['zip'],
        'upload_limit_bytes': 1000,
        'extracted_limit_bytes': 2000,
        'entry_limit': 30,
        'preflight_enabled': true,
        'preflight_limit': 2,
        'preflight_ttl_seconds': 1800,
        'restore_enabled': true,
        'directory_maintenance_enabled': true,
        'directory_finalization_enabled': true,
        'dependency_maintenance_enabled': true,
      });
    }
    if (path.endsWith('/directory-maintenance') ||
        path.endsWith('/dependency-maintenance')) {
      calls.add(request);
      return backupJson({
        'ok': true,
        'items': [row],
        'total': 1,
        'limit': 25,
        'offset': 0,
        'has_more': false,
      });
    }
    if (path.endsWith('/restore-maintenance')) {
      calls.add(request);
      return backupJson({
        'ok': true,
        'maintenance': sentId != null
            ? null
            : {
                'event_id': maintenanceTarget,
                'required': false,
                'acknowledged': false,
                'kind': 'repair',
                'notice': '归档维护记录待核对',
              },
      });
    }
    if (path.endsWith('/restores')) {
      calls.add(request);
      return backupJson({
        'ok': true,
        'items': [],
        'total': 0,
        'limit': 25,
        'offset': 0,
        'has_more': false,
      });
    }
    if (path.contains('/directory-maintenance/') ||
        path.contains('/dependency-maintenance/')) {
      calls.add(request);
      return backupJson(maintenanceCurrent(maintenance));
    }
    return super.handle(request);
  }

  Widget view(
    PanelBackupManager manager,
    Future<void> Function(Object) expired,
  ) => switch (maintenance) {
    'acknowledge_archive' => PanelBackupView(
      manager: manager,
      onUnauthorized: expired,
    ),
    'cleanup_dependencies' => Scaffold(
      body: PanelDependencyMaintenanceView(
        manager: manager,
        onUnauthorized: expired,
      ),
    ),
    _ => Scaffold(
      body: PanelDirectoryMaintenanceView(
        manager: manager,
        onUnauthorized: expired,
      ),
    ),
  };

  Iterable<http.Request> get currentReads => calls.where(
    (r) =>
        r.method == 'GET' &&
        (r.url.path.contains('/directory-maintenance/') ||
            r.url.path.contains('/dependency-maintenance/')),
  );
}

Future<void> confirmMaintenance(
  WidgetTester tester,
  String action, {
  bool submit = true,
}) async {
  final control = find.text(maintenanceControl(action));
  if (action == 'acknowledge_archive') {
    await pumpUntilFound(tester, find.text('恢复'));
    await tapScriptControl(tester, find.text('恢复'));
  }
  await pumpUntilFound(tester, control);
  await tapScriptControl(tester, control);
  if (submit) {
    await tapScriptControl(tester, find.text(maintenanceConfirm(action)));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in maintenanceActions) {
    testWidgets('$action background closes confirmation without POST', (
      tester,
    ) async {
      final fixture = MaintenanceFlowFixture(action);
      final api = recordedBackupApi(fixture.handle);
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(home: fixture.view(PanelBackupManager(api), (_) async {})),
      );
      await confirmMaintenance(tester, action, submit: false);
      backgroundBackupView(tester);
      await tester.pumpAndSettle();
      await resumeBackupView(tester);
      expect(find.text(maintenanceConfirm(action)), findsNothing);
      expect(fixture.calls.where((r) => r.method == 'POST'), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$action failed phone persistence prevents POST', (
      tester,
    ) async {
      final fixture = MaintenanceFlowFixture(action);
      final api = recordedBackupApi(
        fixture.handle,
        store: DeferredBackupStore(fail: true),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(home: fixture.view(PanelBackupManager(api), (_) async {})),
      );
      await confirmMaintenance(tester, action);
      await waitForBackupQuery(tester);
      expect(fixture.calls.where((r) => r.method == 'POST'), isEmpty);
      expect(fixture.currentReads, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$action lost response keeps original separate from current', (
      tester,
    ) async {
      final fixture = MaintenanceFlowFixture(action);
      final api = recordedBackupApi(fixture.handle);
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(home: fixture.view(PanelBackupManager(api), (_) async {})),
      );
      await confirmMaintenance(tester, action);
      await pumpUntilFound(tester, find.byTooltip('查询原维护结果'));
      await waitForBackupQuery(tester);
      expect(fixture.calls.where((r) => r.method == 'POST').length, 1);
      expect(fixture.currentReads, isEmpty);
      expect(
        fixture.calls.where(
          (r) => r.url.path.contains('/maintenance-action-requests/'),
        ),
        isEmpty,
      );
      await tapScriptControl(tester, find.byTooltip('查询原维护结果'));
      await pumpUntilFound(tester, find.text('查询当前现场'));
      await waitForBackupQuery(tester);
      final current = find.widgetWithText(TextButton, '查询当前现场');
      expect(tester.widget<TextButton>(current).onPressed, isNotNull);
      expect(fixture.currentReads, isEmpty);
      await tapScriptControl(tester, current);
      await waitForBackupQuery(tester);
      expect(fixture.calls.where((r) => r.method == 'POST').length, 1);
      expect(
        fixture.currentReads.length,
        action == 'acknowledge_archive' ? 0 : 1,
      );
      expect(tester.takeException(), isNull);
    });

    for (final boundary in ['capability', 'store', 'response']) {
      for (final change in ['background', 'covered', 'replacement']) {
        for (final status in boundary == 'store' ? [200] : [200, 401]) {
          testWidgets(
            '$action $boundary late $status after $change is isolated',
            (tester) async {
              final release = Completer<void>();
              final fixture = MaintenanceFlowFixture(action)
                ..boundary = boundary
                ..status = status
                ..gate = release;
              final store = DeferredBackupStore(fail: false);
              final api = boundary == 'store'
                  ? recordedBackupApi(fixture.handle, store: store)
                  : recordedBackupApi(fixture.handle);
              addTearDown(api.close);
              var unauthorized = 0;
              var manager = PanelBackupManager(api);
              late StateSetter rebuild;
              final nav = GlobalKey<NavigatorState>();
              await tester.pumpWidget(
                MaterialApp(
                  navigatorKey: nav,
                  home: StatefulBuilder(
                    builder: (_, update) {
                      rebuild = update;
                      return fixture.view(manager, (_) async {
                        unauthorized++;
                      });
                    },
                  ),
                ),
              );
              await confirmMaintenance(tester, action);
              await pumpUntil(
                tester,
                () => boundary == 'store'
                    ? store.started.isCompleted
                    : fixture.calls.any(
                        (r) => boundary == 'capability'
                            ? r.url.path.endsWith(
                                '/maintenance-action-capabilities',
                              )
                            : r.method == 'POST',
                      ),
              );
              if (change == 'background') {
                backgroundBackupView(tester);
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
                rebuild(() => manager = PanelBackupManager(api));
              }
              await tester.pump();
              release.complete();
              if (boundary == 'store') store.release.complete();
              if (change == 'replacement' && action == 'acknowledge_archive') {
                await pumpUntilFound(tester, find.text('暂无备份文件'));
              }
              await waitForBackupQuery(tester);
              if (change == 'background') {
                await resumeBackupView(tester);
              } else if (change == 'covered') {
                nav.currentState!.pop();
              }
              await tester.pumpAndSettle();
              expect(unauthorized, 0);
              expect(
                fixture.calls.where((r) => r.method == 'POST').length,
                boundary == 'response' ? 1 : 0,
              );
              expect(fixture.currentReads, isEmpty);
              expect(find.text('本次已回滚目录替换'), findsNothing);
              expect(find.text('本次已确认归档维护'), findsNothing);
              expect(find.text('依赖清理请求已受理'), findsNothing);
              expect(find.text('本次已完成目录证据归档'), findsNothing);
              expect(tester.takeException(), isNull);
            },
          );
        }
      }
    }

    for (final status in [200, 401, 403, 503]) {
      testWidgets(
        '$action invalid capability $status never falls back to POST',
        (tester) async {
          final fixture = MaintenanceFlowFixture(action)
            ..boundary = 'capability'
            ..status = status
            ..malformed = status == 200;
          final api = recordedBackupApi(fixture.handle);
          addTearDown(api.close);
          await tester.pumpWidget(
            MaterialApp(
              home: fixture.view(PanelBackupManager(api), (_) async {}),
            ),
          );
          await confirmMaintenance(tester, action);
          await waitForBackupQuery(tester);
          expect(fixture.calls.where((r) => r.method == 'POST'), isEmpty);
          expect(
            await const SharedPanelActionStore().load(api.panelId),
            isEmpty,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
