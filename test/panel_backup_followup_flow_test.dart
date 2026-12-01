import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_backup_view.dart';
import 'package:fls_for_android/models/panel_backup.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_followup_recovery_test.dart';
import 'panel_backup_followup_view_test.dart' show followupCurrent;
import 'panel_backup_original_view_test.dart'
    show waitForBackupQuery, backgroundBackupView, resumeBackupView;
import 'panel_backup_restore_flow_test.dart' show RestoreFlowFixture;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

String followupControl(String action) => switch (action) {
  'reload_scheduler' => '仅重新加载调度器',
  'install_dependencies' => '单独安装恢复依赖',
  _ => '清理原依赖作业',
};

class FollowupFlowFixture extends RestoreFlowFixture {
  FollowupFlowFixture(this.followup) : super('submit');
  final String followup;
  Completer<void>? gate;
  String boundary = 'response';
  int status = 503;
  String? sentId;

  PanelBackupRestore get initial => PanelBackupRestore.fromJson(
    followupCurrent(
      action: followup,
      operationId: followup == 'cleanup_dependencies' ? dependencyTarget : '',
      state: followup == 'cleanup_dependencies' ? 'unknown' : 'pending',
      cleanup: followup == 'cleanup_dependencies',
    ),
  );

  @override
  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (path.endsWith('/followup-action-capabilities')) {
      calls.add(request);
      if (boundary == 'capability') await gate?.future;
      return backupJson(
        followupCapabilities(),
        boundary == 'capability' ? status : 200,
      );
    }
    if (request.method == 'POST') {
      calls.add(request);
      final body = jsonDecode(request.body) as Map;
      sentId = body['request_id'] as String;
      expect(body['record_result'], true);
      expect(
        body['operation_id'],
        followup == 'cleanup_dependencies' ? dependencyTarget : sentId,
      );
      if (boundary == 'response') await gate?.future;
      return backupJson({
        'ok': true,
        'receipt': followupOriginal(id: sentId!, action: followup),
      }, status);
    }
    if (path.contains('/followup-action-requests/')) {
      calls.add(request);
      return backupJson({
        'ok': true,
        'receipt': followupOriginal(id: sentId!, action: followup),
      });
    }
    if (path.contains('/restores/')) {
      calls.add(request);
      return backupJson(
        followupCurrent(
          action: followup,
          operationId: followup == 'cleanup_dependencies'
              ? dependencyTarget
              : sentId!,
        ),
      );
    }
    return super.handle(request);
  }
}

Future<void> confirmFollowup(WidgetTester tester, String action) async {
  final control = find.text(followupControl(action));
  await pumpUntilFound(tester, control);
  await tester.pumpAndSettle();
  await tapScriptControl(tester, control);
  await tapScriptControl(
    tester,
    find.text(action == 'cleanup_dependencies' ? '确认清理' : '确认执行'),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in followupActions) {
    testWidgets(
      '$action lost reply displays original and current separately with one POST',
      (tester) async {
        final fixture = FollowupFlowFixture(action);
        final api = recordedBackupApi(fixture.handle);
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelBackupView(
              manager: PanelBackupManager(api),
              initialRestore: fixture.initial,
              onUnauthorized: (_) async {},
            ),
          ),
        );
        await confirmFollowup(tester, action);
        await pumpUntilFound(tester, find.byTooltip('查询原后续处理结果'));
        await pumpUntil(
          tester,
          () =>
              tester
                  .widget<IconButton>(
                    find.byWidgetPredicate(
                      (w) => w is IconButton && w.tooltip == '查询原后续处理结果',
                    ),
                  )
                  .onPressed !=
              null,
        );
        expect(fixture.calls.where((r) => r.method == 'POST').length, 1);
        expect(
          fixture.calls.where(
            (r) => r.url.path.contains('/followup-action-requests/'),
          ),
          isEmpty,
        );
        expect(
          fixture.calls.where(
            (r) => r.method == 'GET' && r.url.path.contains('/restores/'),
          ),
          isEmpty,
        );
        await tapScriptControl(tester, find.byTooltip('查询原后续处理结果'));
        await pumpUntilFound(
          tester,
          find.text(switch (action) {
            'reload_scheduler' => '本次调度器已重新加载',
            'install_dependencies' => '依赖安装请求已受理',
            _ => '本次已清理依赖资源',
          }),
        );
        await waitForBackupQuery(tester);
        expect(
          fixture.calls.where(
            (r) => r.method == 'GET' && r.url.path.contains('/restores/'),
          ),
          isEmpty,
        );
        await tapScriptControl(tester, find.byTooltip('核对当前后续处理'));
        await pumpUntilFound(
          tester,
          find.text(switch (action) {
            'reload_scheduler' => '当前调度器已加载',
            'install_dependencies' => '当前依赖安装已完成',
            _ => '当前依赖资源已清理',
          }),
        );
        expect(fixture.calls.where((r) => r.method == 'POST').length, 1);
        expect(tester.takeException(), isNull);
      },
    );

    for (final boundary in ['capability', 'response']) {
      for (final status in [200, 401]) {
        for (final change in ['background', 'covered', 'replacement']) {
          testWidgets(
            '$action $boundary late $status after $change refuses stale updates',
            (tester) async {
              final release = Completer<void>();
              final fixture = FollowupFlowFixture(action)
                ..gate = release
                ..boundary = boundary
                ..status = status;
              final api = recordedBackupApi(fixture.handle);
              addTearDown(api.close);
              var unauthorized = 0;
              final original = PanelBackupManager(api);
              var manager = original;
              late StateSetter rebuild;
              final nav = GlobalKey<NavigatorState>();
              await tester.pumpWidget(
                MaterialApp(
                  navigatorKey: nav,
                  home: StatefulBuilder(
                    builder: (_, update) {
                      rebuild = update;
                      return PanelBackupView(
                        manager: manager,
                        initialRestore: fixture.initial,
                        onUnauthorized: (_) async {
                          unauthorized++;
                        },
                      );
                    },
                  ),
                ),
              );
              await confirmFollowup(tester, action);
              await pumpUntil(
                tester,
                () => fixture.calls.any(
                  (r) => boundary == 'capability'
                      ? r.url.path.endsWith('/followup-action-capabilities')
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
              if (change == 'replacement') {
                await pumpUntilFound(
                  tester,
                  find.text(followupControl(action)),
                );
              }
              await tester.pumpAndSettle();
              if (change == 'background') {
                await resumeBackupView(tester);
              } else if (change == 'covered') {
                nav.currentState!.pop();
                await tester.pumpAndSettle();
              }
              await tester.pumpAndSettle();
              expect(unauthorized, 0);
              if (change == 'replacement') {
                expect(find.byTooltip('查询原后续处理结果'), findsNothing);
              }
              final posts = fixture.calls
                  .where((r) => r.method == 'POST')
                  .length;
              expect(posts, boundary == 'capability' ? 0 : 1);
              if (boundary == 'response') {
                expect(
                  original.recovery.find(fixture.sentId!)!.followupOriginal,
                  isNull,
                );
              }
              expect(
                fixture.calls.where(
                  (r) => r.url.path.contains('/followup-action-requests/'),
                ),
                isEmpty,
              );
              expect(
                fixture.calls.where(
                  (r) => r.method == 'GET' && r.url.path.contains('/restores/'),
                ),
                isEmpty,
              );
              expect(tester.takeException(), isNull);
            },
          );
        }
      }
    }

    testWidgets(
      '$action background invalidates open confirmation with zero POST',
      (tester) async {
        final fixture = FollowupFlowFixture(action);
        final api = recordedBackupApi(fixture.handle);
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelBackupView(
              manager: PanelBackupManager(api),
              initialRestore: fixture.initial,
              onUnauthorized: (_) async {},
            ),
          ),
        );
        final control = find.text(followupControl(action));
        await pumpUntilFound(tester, control);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, control);
        backgroundBackupView(tester);
        await tester.pumpAndSettle();
        await resumeBackupView(tester);
        expect(fixture.calls.where((r) => r.method == 'POST'), isEmpty);
        expect(
          find.text(action == 'cleanup_dependencies' ? '确认清理' : '确认执行'),
          findsNothing,
        );
      },
    );
  }
}
