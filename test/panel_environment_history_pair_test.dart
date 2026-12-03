import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_runtime_deps_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_runtime_deps_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';

import 'panel_test_http.dart';
import 'script_layout_support.dart';

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '39dbe4b7874269f421c9fda1b1f1b1196c9e4d45',
);

class _RealHttp extends HttpOverrides {}

class _HistoryPair {
  _HistoryPair(this.process);
  final Process process;
  final ready = Completer<Map<String, dynamic>>();
  final diagnostics = <String>[];
  late final StreamSubscription<String> output, errors;
  late final Map<String, dynamic> fixture;

  static Future<_HistoryPair> start(
    String backend,
    String kind,
    String operation,
    bool broken,
  ) async {
    final pair = _HistoryPair(
      await Process.start('python3', [
        'tool/panel_environment_history_fixture.py',
        '--backend',
        backend,
        '--revision',
        _revision,
        '--kind',
        kind,
        '--operation',
        operation,
        if (broken) '--broken',
      ]),
    );
    pair.output = pair.process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.startsWith('{"environment_history_ready":')) {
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
  for (final mode in [
    (kind: 'dependency', operation: 'install'),
    (kind: 'dependency', operation: 'uninstall'),
    (kind: 'runtime', operation: 'install'),
  ]) {
    for (final broken in [false, true]) {
      testWidgets(
        'exact ${mode.kind} ${mode.operation} relation HTTP broken=$broken',
        (tester) async {
          final pair = (await tester.runAsync(
            () =>
                _HistoryPair.start(backend!, mode.kind, mode.operation, broken),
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
                  'environment-history-fixture-token',
                )).authenticated,
                true,
              );
            });
            await tester.pumpWidget(
              MaterialApp(
                home: PanelRuntimeDepsView(
                  manager: PanelRuntimeDepsManager(api),
                  onUnauthorized: (_) async => fail('unexpected 401'),
                ),
              ),
            );
            await pumpUntilFound(tester, find.text('暂无已安装依赖'));
            await tapScriptControl(tester, find.text('历史'));
            await pumpUntilFound(tester, find.textContaining('history-demo'));
            if (broken) {
              expect(find.text('后续重试'), findsNothing);
              await tapScriptControl(
                tester,
                find.textContaining('history-demo'),
              );
              await pumpUntilFound(
                tester,
                find.textContaining('original-install-log'),
              );
              expect(find.text('后续重试'), findsNothing);
              expect(find.text('明确重试'), findsNothing);
              expect(find.textContaining('缺失或不匹配'), findsWidgets);
            } else {
              await tapScriptControl(tester, find.text('后续重试'));
              await pumpUntilFound(
                tester,
                find.textContaining('retry-install-log'),
              );
              await tester.pumpAndSettle();
              expect(find.byType(PanelInstallJobView), findsOneWidget);
              expect(
                tester
                    .widget<PanelInstallJobView>(
                      find.byType(PanelInstallJobView),
                    )
                    .installId,
                'history-child',
              );
              expect(find.text('原安装'), findsOneWidget);
              await tapScriptControl(tester, find.text('原安装'));
              await pumpUntilFound(
                tester,
                find.textContaining('original-install-log'),
              );
              await tester.pumpAndSettle();
              expect(find.byType(PanelInstallJobView), findsOneWidget);
              expect(
                tester
                    .widget<PanelInstallJobView>(
                      find.byType(PanelInstallJobView),
                    )
                    .installId,
                'history-parent',
              );
              expect(find.text('后续重试'), findsOneWidget);
            }
            await tester.runAsync(() async {
              final proof =
                  jsonDecode(
                        (await control.get(
                          Uri.parse(pair.fixture['evidence_url'] as String),
                        )).body,
                      )
                      as Map<String, dynamic>;
              expect(proof['unchanged'], true);
              final calls = (proof['requests'] as List)
                  .cast<Map<String, dynamic>>();
              expect(
                calls
                    .where((row) => row['method'] != 'GET')
                    .map((row) => row['path']),
                ['/api/auth/session'],
              );
              expect(
                calls
                    .where(
                      (row) => (row['path'] as String).startsWith(
                        '/api/deps/install-log/',
                      ),
                    )
                    .map((row) => row['path']),
                [
                  if (!broken) '/api/deps/install-log/history-child',
                  '/api/deps/install-log/history-parent',
                ],
              );
            });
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
}
