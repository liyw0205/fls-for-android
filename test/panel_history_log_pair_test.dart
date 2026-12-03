import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_records_view.dart';
import 'package:fls_for_android/features/panel_task_detail_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_records_manager.dart';
import 'package:fls_for_android/services/panel_tasks_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';

import 'panel_test_http.dart';
import 'script_layout_support.dart';

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: 'ad2d13803e2f5f8f9547ceb0be826214744cd5ba',
);

class _RealHttp extends HttpOverrides {}

class _HistoryPair {
  _HistoryPair(this.process);
  final Process process;
  final ready = Completer<Map<String, dynamic>>();
  final diagnostics = <String>[];
  late final StreamSubscription<String> output, errors;
  late final Map<String, dynamic> fixture;

  static Future<_HistoryPair> start(String backend) async {
    final pair = _HistoryPair(
      await Process.start('python3', [
        'tool/panel_history_log_fixture.py',
        '--backend',
        backend,
        '--revision',
        _revision,
      ]),
    );
    pair.output = pair.process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.startsWith('{"history_ready":')) {
            if (!pair.ready.isCompleted) {
              pair.ready.complete(jsonDecode(line) as Map<String, dynamic>);
            }
          } else {
            pair.diagnostics.add(line);
          }
        });
    pair.errors = pair.process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(pair.diagnostics.add);
    unawaited(
      pair.process.exitCode.then((code) {
        if (!pair.ready.isCompleted) {
          pair.ready.completeError(
            StateError(
              'History fixture exited $code: ${pair.diagnostics.join("\n")}',
            ),
          );
        }
      }),
    );
    try {
      pair.fixture = await pair.ready.future.timeout(
        const Duration(seconds: 30),
      );
      return pair;
    } catch (_) {
      await pair.close();
      rethrow;
    }
  }

  Future<void> close() async {
    process.stdin.writeln();
    await process.stdin.close();
    try {
      expect(
        await process.exitCode.timeout(const Duration(seconds: 10)),
        0,
        reason: diagnostics.join('\n'),
      );
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
      rethrow;
    } finally {
      await output.cancel();
      await errors.cancel();
    }
  }
}

void main() {
  final backend = Platform.environment['FLS_PAIR_HISTORY_ROOT'];
  for (final task in [false, true]) {
    testWidgets(
      'real HTTP ${task ? "task" : "records"} opens and downloads the recorded historical run',
      (tester) async {
        final pair = (await tester.runAsync(
          () => _HistoryPair.start(backend!),
        ))!;
        final transport = IOClient(_RealHttp().createHttpClient(null));
        final control = IOClient(_RealHttp().createHttpClient(null));
        final api = PanelApiClient(
          baseUrl: pair.fixture['base_url'] as String,
          allowInsecureHttp: true,
          client: transport,
        );
        try {
          expect(pair.fixture['revision'], _revision);
          await tester.runAsync(() async {
            expect(
              (await api.authenticate(
                'history-log-fixture-token',
              )).authenticated,
              true,
            );
          });
          List<int>? saved;
          Future<bool> save({
            required List<int> bytes,
            required String filename,
          }) async {
            expect(filename, pair.fixture['name']);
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
          if (task) {
            await pumpUntilFound(
              tester,
              find.descendant(
                of: find.byType(PanelTaskDetailView),
                matching: find.byType(ListView),
              ),
            );
            await tester.pump(const Duration(milliseconds: 350));
            final oldLog = find.descendant(
              of: find.byKey(const ValueKey('task-history-old')),
              matching: find.byTooltip('查看本次日志'),
            );
            await tapScriptControl(tester, oldLog);
          } else {
            await pumpUntilFound(tester, find.text('每日历史任务'));
            await tester.tap(find.text('每日历史任务'));
            await tester.pumpAndSettle();
            await tapScriptControl(tester, find.text('查看本次日志'));
          }
          await pumpUntilFound(
            tester,
            find.textContaining('recorded previous run'),
          );
          await tester.pumpAndSettle();
          expect(find.textContaining('different current log'), findsNothing);
          expect(find.textContaining('super-secret'), findsNothing);
          expect(find.byTooltip('删除日志文件'), findsNothing);
          await tapScriptControl(tester, find.text('保存日志文件'));
          await pumpUntilFound(tester, find.text('日志文件已保存'));
          final bytes = saved!;
          expect(utf8.decode(bytes), contains('recorded previous run'));
          expect(utf8.decode(bytes), contains('WARNING previous retry'));
          expect(utf8.decode(bytes), isNot(contains('different current log')));
          expect(utf8.decode(bytes), isNot(contains('super-secret')));
          await tester.runAsync(() async {
            final evidence =
                jsonDecode(
                      (await control.get(
                        Uri.parse(pair.fixture['evidence_url'] as String),
                      )).body,
                    )
                    as Map<String, dynamic>;
            expect(evidence['business_unchanged'], true);
            final calls = (evidence['requests'] as List)
                .cast<Map<String, dynamic>>();
            final logs = calls
                .where(
                  (call) =>
                      (call['path'] as String).startsWith('/api/logfile/'),
                )
                .toList();
            expect(logs.map((call) => call['path']), [
              '/api/logfile/previous run.log',
              '/api/logfile/previous run.log/download',
            ]);
            expect(logs.first['query'], {'lines': '1500', 'format': 'json'});
            expect(
              calls
                  .where((call) => call['method'] != 'GET')
                  .map((call) => call['path']),
              ['/api/auth/session'],
            );
            expect(
              calls
                  .where((call) => call['method'] == 'GET')
                  .every(
                    (call) =>
                        call['native_session'] == true &&
                        call['token_header'] == false,
                  ),
              true,
            );
          });
          await tester.pageBack();
          await pumpUntil(
            tester,
            () =>
                find.byType(PanelLogFileView).evaluate().isEmpty &&
                find.byType(LinearProgressIndicator).evaluate().isEmpty,
          );
          await tester.pumpAndSettle();
          expect(find.byType(PanelLogFileView), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          api.close();
          transport.close();
          control.close();
          await tester.runAsync(pair.close);
        }
      },
      skip: backend == null,
    );
  }
}
