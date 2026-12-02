import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_dashboard_manager.dart';
import 'package:fls_for_android/services/panel_tasks_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '17311bb4e70aa79345ae3aa209fe9b457c57396a',
);

void main() {
  final backend = Platform.environment['FLS_PAIR_ROOT'];
  test(
    'exact dashboard HTTP pair preserves resource semantics and business data',
    () async {
      final process = await Process.start('python3', [
        'tool/panel_dashboard_fixture.py',
        '--backend',
        backend!,
        '--revision',
        _revision,
      ]);
      final ready = Completer<Map<String, dynamic>>();
      final diagnostics = <String>[];
      void diagnostic(String line) {
        if (diagnostics.length < 100) diagnostics.add(line);
      }

      final output = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            if (line.startsWith('{"dashboard_ready":')) {
              if (!ready.isCompleted) {
                ready.complete(jsonDecode(line) as Map<String, dynamic>);
              }
            } else {
              diagnostic(line);
            }
          });
      final errors = process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(diagnostic);
      unawaited(
        process.exitCode.then((code) {
          if (!ready.isCompleted) {
            ready.completeError(
              StateError(
                'Dashboard fixture exited $code: ${diagnostics.join('\n')}',
              ),
            );
          }
        }),
      );
      PanelApiClient? api;
      try {
        final fixture = await ready.future.timeout(const Duration(seconds: 30));
        expect(fixture['revision'], _revision);
        api = PanelApiClient(
          baseUrl: fixture['base_url'] as String,
          allowInsecureHttp: true,
        );
        expect(
          (await api.authenticate('dashboard-fixture-token')).authenticated,
          isTrue,
        );
        final tasks = await PanelTasksManager(api).fetchTasks();
        expect(
          tasks.map((task) => task.id),
          unorderedEquals(['daily', 'archive']),
        );
        final manager = PanelDashboardManager(api);
        for (var read = 0; read < 2; read++) {
          final dashboard = await manager.fetch();
          expect(dashboard.resources!.ram!.totalBytes, 8192);
          expect(dashboard.resources!.ram!.remainingBytes, 0);
          expect(dashboard.resources!.ram!.fraction, 1);
          expect(dashboard.resources!.disk!.usedBytes, 4000);
          expect(dashboard.resources!.disk!.remainingBytes, 5000);
          expect(dashboard.resources!.processRssBytes, 1234);
          expect(dashboard.resources!.loadAverage, '1 / 2 / 3');
          expect(dashboard.incidents, hasLength(8));
          expect(dashboard.incidents!.map((item) => item.id), [
            'incident-15',
            'incident-13',
            'incident-12',
            'incident-11',
            'incident-10',
            'incident-8',
            'incident-7',
            'incident-6',
          ]);
          for (final item in dashboard.incidents!) {
            expect(item.taskName, isNot(contains('fixture-private-token')));
          }
        }
        final runtime =
            await api.getJson('/api/dashboard/runtime') as Map<String, dynamic>;
        for (final item in runtime['abnormal_history'] as List) {
          expect(
            (item as Map).keys,
            unorderedEquals([
              'id',
              'task_id',
              'task_name',
              'status',
              'start_at',
              'end_at',
              'duration_seconds',
              'return_code',
              'retry_attempt',
              'max_retries',
            ]),
          );
        }
        final evidence =
            jsonDecode(
                  (await http.get(
                    Uri.parse(fixture['evidence_url'] as String),
                  )).body,
                )
                as Map<String, dynamic>;
        expect(evidence['json_unchanged'], isTrue);
        final calls = (evidence['requests'] as List)
            .cast<Map<String, dynamic>>();
        expect(
          calls
              .where((call) => call['method'] == 'POST')
              .map((call) => call['path']),
          ['/api/auth/session'],
        );
        expect(
          calls.where(
            (call) =>
                call['method'] == 'GET' &&
                call['path'] == '/api/dashboard/runtime',
          ),
          hasLength(3),
        );
      } finally {
        api?.close();
        process.stdin.writeln();
        await process.stdin.flush();
        await process.stdin.close();
        try {
          expect(
            await process.exitCode.timeout(const Duration(seconds: 10)),
            0,
            reason: diagnostics.join('\n'),
          );
        } on TimeoutException {
          process.kill();
          await process.exitCode;
          rethrow;
        } finally {
          await output.cancel();
          await errors.cancel();
        }
      }
    },
    skip: backend == null
        ? 'FLS_PAIR_ROOT is required for the exact backend fixture'
        : false,
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
