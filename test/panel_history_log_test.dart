import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_records_view.dart';
import 'package:fls_for_android/features/panel_task_detail_view.dart';
import 'package:fls_for_android/models/panel_records.dart';
import 'package:fls_for_android/models/panel_task_detail.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_records_manager.dart';
import 'package:fls_for_android/services/panel_tasks_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_history_log_test_support.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';

void main() {
  test(
    'both history DTOs accept old servers and validate optional log names',
    () {
      for (final withLog in [false, true]) {
        final row = historyLogRow(withLog: withLog);
        expect(
          PanelHistoryItem.fromJson(row).logFilename,
          withLog ? historyLogName : null,
        );
        expect(
          PanelTaskDetail.fromJson({
            'ok': true,
            'task': {'id': 'daily'},
            'runtime': <String, dynamic>{},
            'history': [row],
          }).history.single['log_filename'],
          withLog ? historyLogName : null,
        );
      }
      for (final name in ['历史 运行.log', 'file#?%.log', '.log']) {
        expect(parseHistoryLogFilename(name), name);
      }
      for (final name in [
        7,
        true,
        [],
        {},
        '',
        '../a.log',
        '/a.log',
        r'a\b.log',
        'C:a.log',
        'a.log\n',
        'a\x00.log',
        'a\x7f.log',
        'a\u202e.log',
        ' a.log',
        'a.txt',
        '${'a' * 256}.log',
      ]) {
        final row = {...historyLogRow(), 'log_filename': name};
        expect(() => PanelHistoryItem.fromJson(row), throwsFormatException);
        expect(
          () => PanelTaskDetail.fromJson({
            'ok': true,
            'task': {'id': 'daily'},
            'runtime': <String, dynamic>{},
            'history': [row],
          }),
          throwsFormatException,
        );
      }
    },
  );

  for (final task in [false, true]) {
    testWidgets(
      '${task ? "task" : "records"} history opens exact previous log and saves bytes',
      (tester) async {
        final requests = <Uri>[];
        List<int>? saved;
        final api = PanelApiClient(
          baseUrl: 'https://panel.example',
          client: panelMockClient((request) async {
            requests.add(request.url);
            return historyLogResponse(request);
          }),
        );
        addTearDown(api.close);
        Future<bool> save({
          required List<int> bytes,
          required String filename,
        }) async {
          expect(filename, historyLogName);
          saved = bytes;
          return true;
        }

        await tester.pumpWidget(
          MaterialApp(
            home: task
                ? PanelTaskDetailView(
                    manager: PanelTasksManager(api),
                    recordsManager: PanelRecordsManager(api),
                    taskId: 'daily',
                    taskName: '每日历史任务',
                    onUnauthorized: (_) async => fail('Unexpected 401'),
                    saveLogFile: save,
                  )
                : Scaffold(
                    body: PanelRecordsView(
                      manager: PanelRecordsManager(api),
                      onUnauthorized: (_) async => fail('Unexpected 401'),
                      saveFile: save,
                    ),
                  ),
          ),
        );
        await pumpUntilFound(tester, find.text('每日历史任务'));
        if (task) {
          await tapScriptControl(tester, find.byTooltip('查看本次日志'));
        } else {
          await tester.enterText(find.byType(TextField), '每日');
          await tester.testTextInput.receiveAction(TextInputAction.search);
          await pumpUntil(
            tester,
            () =>
                requests.where((uri) => uri.path == '/api/history').length == 2,
          );
          await pumpUntilFound(tester, find.text('每日历史任务'));
          await tester.tap(find.text('每日历史任务'));
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.text('查看本次日志'));
        }
        await pumpUntilFound(tester, find.byType(PanelLogFileView));
        await pumpUntilFound(
          tester,
          find.textContaining('recorded previous run'),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('different current log'), findsNothing);
        expect(find.byTooltip('删除日志文件'), findsNothing);
        await tester.enterText(find.byType(TextField).last, 'warning');
        await tester.pump();
        expect(find.textContaining('recorded previous run'), findsNothing);
        expect(find.textContaining('WARNING previous retry'), findsOneWidget);
        await tapScriptControl(tester, find.text('保存日志文件'));
        await pumpUntilFound(tester, find.text('日志文件已保存'));
        expect(saved, utf8.encode(historyLogText));
        expect(
          requests.where((uri) => uri.pathSegments.contains(historyLogName)),
          hasLength(2),
        );
        await tester.pageBack();
        await pumpUntil(
          tester,
          () =>
              find.byType(PanelLogFileView).evaluate().isEmpty &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty,
        );
        await tester.pumpAndSettle();
        if (!task) {
          expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            '每日',
          );
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '${task ? "task" : "records"} old backend has no history log action',
      (tester) async {
        final api = PanelApiClient(
          baseUrl: 'https://panel.example',
          client: panelMockClient(
            (request) async => historyLogResponse(request, withLog: false),
          ),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: task
                ? PanelTaskDetailView(
                    manager: PanelTasksManager(api),
                    recordsManager: PanelRecordsManager(api),
                    taskId: 'daily',
                    taskName: '每日历史任务',
                    onUnauthorized: (_) async {},
                  )
                : Scaffold(
                    body: PanelRecordsView(
                      manager: PanelRecordsManager(api),
                      onUnauthorized: (_) async {},
                    ),
                  ),
          ),
        );
        await pumpUntilFound(tester, find.text('每日历史任务'));
        if (!task) {
          await tester.tap(find.text('每日历史任务'));
          await tester.pumpAndSettle();
        }
        expect(find.text('查看本次日志'), findsNothing);
        expect(find.byTooltip('查看本次日志'), findsNothing);
      },
    );
  }

  for (final status in [401, 404, 500]) {
    testWidgets(
      'history log $status reports failure and only retries explicitly',
      (tester) async {
        var reads = 0;
        var expired = 0;
        final api = PanelApiClient(
          baseUrl: 'https://panel.example',
          client: panelMockClient((request) async {
            if (request.url.pathSegments.contains(historyLogName) &&
                ++reads == 1) {
              return utf8Response(
                '{"ok":false,"msg":"recorded log unavailable"}',
                status,
              );
            }
            return historyLogResponse(request);
          }),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PanelRecordsView(
                manager: PanelRecordsManager(api),
                onUnauthorized: (_) async => expired++,
              ),
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('每日历史任务'));
        await tester.tap(find.text('每日历史任务'));
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('查看本次日志'));
        await pumpUntil(tester, () => reads == 1);
        await tester.pumpAndSettle();
        expect(reads, 1);
        if (status == 401) {
          expect(expired, 1);
          expect(find.byType(PanelLogFileView), findsNothing);
        } else {
          expect(expired, 0);
          expect(find.text('recorded log unavailable'), findsOneWidget);
          await tapScriptControl(tester, find.text('重试'));
          await pumpUntilFound(
            tester,
            find.textContaining('recorded previous run'),
          );
          expect(reads, 2);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final status in [200, 401]) {
    testWidgets(
      'late $status after panel replacement cannot save or expire new session',
      (tester) async {
        final pending = Completer<http.Response>();
        var current = true;
        var reads = 0;
        var expired = 0;
        var saves = 0;
        final api = PanelApiClient(
          baseUrl: 'https://panel.example',
          client: panelMockClient((request) {
            reads++;
            return pending.future;
          }),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelLogFileView(
              manager: PanelRecordsManager(api),
              file: const PanelLogFile(
                filename: historyLogName,
                group: '',
                sizeBytes: 0,
                modifiedAt: '',
              ),
              isCurrent: () => current,
              onUnauthorized: (_) async => expired++,
              saveFile: ({required bytes, required filename}) async {
                saves++;
                return true;
              },
            ),
          ),
        );
        await pumpUntil(tester, () => reads == 1);
        current = false;
        pending.complete(
          utf8Response(
            status == 200
                ? jsonEncode({
                    'ok': true,
                    'filename': historyLogName,
                    'lines': 1,
                    'log': 'stale log',
                  })
                : '{"ok":false,"msg":"old 401"}',
            status,
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(tester, find.text('保存日志文件'));
        expect(reads, 1);
        expect(expired, 0);
        expect(saves, 0);
        expect(find.textContaining('stale log'), findsNothing);
      },
    );
  }

  testWidgets(
    'background dismisses history detail and blocks its retained action',
    (tester) async {
      var calls = 0;
      final api = PanelApiClient(
        baseUrl: 'https://panel.example',
        client: panelMockClient((request) async {
          calls++;
          return historyLogResponse(request);
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PanelRecordsView(
              manager: PanelRecordsManager(api),
              onUnauthorized: (_) async {},
            ),
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('每日历史任务'));
      await tester.tap(find.text('每日历史任务'));
      await tester.pumpAndSettle();
      await revealScriptControl(tester, find.text('查看本次日志'));
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '查看本次日志'),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      button.onPressed!();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('查看本次日志'), findsNothing);
      expect(find.byType(PanelLogFileView), findsNothing);
      expect(calls, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
