import 'dart:convert';

import 'package:fls_for_android/features/panel_records_view.dart';
import 'package:fls_for_android/features/panel_task_detail_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_records_manager.dart';
import 'package:fls_for_android/services/panel_tasks_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'panel_history_log_test_support.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(360, 640),
      const Size(900, 360),
      const Size(1280, 720),
    ]) {
      final prefix = 'history-log-${brightness.name}-${size.width.toInt()}';
      testWidgets(
        '$prefix records and task history open recorded log and return',
        (tester) async {
          var saves = 0;
          final reads = <String>[];
          final api = PanelApiClient(
            baseUrl: 'https://panel.example',
            client: panelMockClient((request) async {
              reads.add(request.url.path);
              return historyLogResponse(request);
            }),
          );
          addTearDown(api.close);
          Future<bool> save({
            required List<int> bytes,
            required String filename,
          }) async {
            expect(filename, historyLogName);
            expect(bytes, utf8.encode(historyLogText));
            saves++;
            return true;
          }

          final key = await mountScriptLayout(
            tester,
            size,
            brightness,
            Scaffold(
              body: PanelRecordsView(
                manager: PanelRecordsManager(api),
                onUnauthorized: (_) async => fail('Unexpected expiration'),
                saveFile: save,
              ),
            ),
          );
          await pumpUntilFound(tester, find.text('每日历史任务'));
          await tapScriptControl(tester, find.text('每日历史任务'));
          await revealScriptControl(tester, find.text('查看本次日志'));
          await captureScriptLayout(tester, key, '$prefix-records-detail');
          await tapScriptControl(tester, find.text('查看本次日志'));
          await pumpUntilFound(
            tester,
            find.textContaining('recorded previous run'),
          );
          await revealScriptControl(tester, find.text('保存日志文件'));
          await captureScriptLayout(tester, key, '$prefix-records-log');
          expect(find.byTooltip('删除日志文件'), findsNothing);
          await tapScriptControl(tester, find.text('保存日志文件'));
          await pumpUntilFound(tester, find.text('日志文件已保存'));
          await tester.pageBack();
          await pumpUntil(
            tester,
            () =>
                find.byType(PanelLogFileView).evaluate().isEmpty &&
                find.byType(LinearProgressIndicator).evaluate().isEmpty,
          );
          await tester.pumpAndSettle();
          expect(find.text('每日历史任务'), findsOneWidget);
          final navigator = tester.state<NavigatorState>(
            find.byType(Navigator),
          );
          navigator.push<void>(
            MaterialPageRoute(
              builder: (_) => PanelTaskDetailView(
                manager: PanelTasksManager(api),
                recordsManager: PanelRecordsManager(api),
                taskId: 'daily',
                taskName: '每日历史任务',
                onUnauthorized: (_) async => fail('Unexpected expiration'),
                saveLogFile: save,
              ),
            ),
          );
          await pumpUntilFound(
            tester,
            find.descendant(
              of: find.byType(PanelTaskDetailView),
              matching: find.byType(ListView),
            ),
          );
          await tester.pumpAndSettle();
          await revealScriptControl(tester, find.byTooltip('查看本次日志'));
          await captureScriptLayout(tester, key, '$prefix-task-history');
          await tapScriptControl(tester, find.byTooltip('查看本次日志'));
          await pumpUntilFound(
            tester,
            find.textContaining('recorded previous run'),
          );
          await revealScriptControl(tester, find.text('保存日志文件'));
          await captureScriptLayout(tester, key, '$prefix-task-log');
          expect(find.textContaining('different current log'), findsNothing);
          await tapScriptControl(tester, find.text('保存日志文件'));
          await pumpUntilFound(tester, find.text('日志文件已保存'));
          expect(saves, 2);
          expect(
            reads.where((path) => path.endsWith('/download')),
            hasLength(2),
          );
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(find.byType(PanelTaskDetailView), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
