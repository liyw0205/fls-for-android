import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_management_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_control_manager.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_test_http.dart';
import 'script_layout_support.dart' show tapScriptControl;

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '17311bb4e70aa79345ae3aa209fe9b457c57396a',
);
const _legacy = 'ec318d8659fad6c9fd75b97e18fe6978c735e8a1';

class _RealHttp extends HttpOverrides {}

class _ControlPair {
  _ControlPair(this.process);
  final Process process;
  final ready = Completer<Map<String, dynamic>>();
  final diagnostics = <String>[];
  late final StreamSubscription<String> output, errors;
  late final Map<String, dynamic> fixture;
  final control = IOClient(_RealHttp().createHttpClient(null));
  final clients = <PanelApiClient>[];
  final transports = <IOClient>[];

  static Future<_ControlPair> start(String backend, String mode) async {
    final revision = mode == 'legacy' ? _legacy : _revision;
    final pair = _ControlPair(
      await Process.start('python3', [
        'tool/panel_control_fixture.py',
        '--backend',
        backend,
        '--revision',
        revision,
        '--recovery-case',
        mode,
      ]),
    );
    pair.output = pair.process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.startsWith('{"control_ready":')) {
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
              'Control fixture exited $code: ${pair.diagnostics.join('\n')}',
            ),
          );
        }
      }),
    );
    try {
      pair.fixture = await pair.ready.future.timeout(
        const Duration(seconds: 30),
      );
      expect(pair.fixture['revision'], revision);
      return pair;
    } catch (_) {
      await pair.close();
      rethrow;
    }
  }

  PanelApiClient api({PanelSessionCredentials? credentials}) {
    final transport = IOClient(_RealHttp().createHttpClient(null));
    transports.add(transport);
    final api = PanelApiClient(
      baseUrl: fixture['base_url'] as String,
      allowInsecureHttp: true,
      credentials: credentials,
      client: transport,
      actionStore: const SharedPanelActionStore(),
    );
    clients.add(api);
    return api;
  }

  Future<Map<String, dynamic>> evidence() async {
    final response = await control.get(
      Uri.parse(fixture['evidence_url'] as String),
    );
    expect(response.statusCode, 200, reason: diagnostics.join('\n'));
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<void> close() async {
    for (final api in clients) {
      api.close();
    }
    for (final transport in transports) {
      transport.close();
    }
    control.close();
    process.stdin.writeln();
    await process.stdin.flush();
    await process.stdin.close();
    try {
      expect(
        await process.exitCode.timeout(const Duration(seconds: 35)),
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
  for (final action in ['restart', 'stop']) {
    for (final mode in [
      'normal',
      'lost',
      'terminal',
      'missing',
      'corrupt',
      'legacy',
    ]) {
      final root =
          Platform.environment[mode == 'legacy'
              ? 'FLS_PAIR_LEGACY_ROOT'
              : 'FLS_PAIR_ROOT'];
      testWidgets(
        'exact control HTTP $action $mode rebuilds original navigation without replay',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final pair = (await tester.runAsync(
            () => _ControlPair.start(root!, mode),
          ))!;
          try {
            const store = SharedPanelActionStore();
            final first = pair.api();
            late PanelSessionCredentials session;
            late String id;
            await tester.runAsync(() async {
              await first.authenticate('control-fixture-token');
              session = first.sessionCredentials;
              if (mode == 'legacy') {
                id = 'a' * 32;
                await store.add(
                  PanelActionRecord(
                    panelId: first.panelId,
                    installationId: 'b' * 32,
                    kind: 'panel_control',
                    requestId: id,
                    createdAt: DateTime.utc(2026, 12, 1),
                  ),
                );
                return;
              }
              final manager = PanelControlManager(first);
              await manager.fetchInfo();
              final operation = manager.prepare(action);
              id = operation.requestId;
              if (mode == 'normal') {
                await manager.submit(operation);
              } else {
                await expectLater(
                  manager.submit(operation),
                  throwsA(isA<PanelApiException>()),
                );
              }
              expect(operation.submitted, isTrue);
              await expectLater(manager.submit(operation), throwsStateError);
              final deadline = DateTime.now().add(const Duration(seconds: 25));
              Map<String, dynamic>? last;
              while (DateTime.now().isBefore(deadline)) {
                last = await pair.evidence();
                if (last['recovery_ready'] == true) return;
                await Future<void>.delayed(const Duration(milliseconds: 50));
              }
              fail('Control recovery was not ready: $last ${pair.diagnostics}');
            });
            final records = await store.load(first.panelId);
            expect(records.single.kind, 'panel_control');
            expect(records.single.requestId, id);
            expect(records.single.toJson(), hasLength(5));
            first.close();
            final before = (await tester.runAsync(pair.evidence))!;
            final rebuilt = pair.api(credentials: session);
            await tester.pumpWidget(
              MaterialApp(
                home: Builder(
                  builder: (context) => Scaffold(
                    body: PanelManagementView(
                      onSelected: (selected) {
                        expect(selected, PanelManagementAction.recovery);
                        Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => PanelActionRecoveryView(
                              manager: PanelActionRecoveryManager(
                                rebuilt,
                                store,
                              ),
                              onUnauthorized: (_) async =>
                                  fail('original session must survive control'),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            );
            await tapScriptControl(tester, find.text('原操作记录'));
            await pumpUntilFound(tester, find.byTooltip('查询原请求'));
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            if (mode == 'legacy' || mode == 'missing' || mode == 'corrupt') {
              await pumpUntilFound(
                tester,
                find.textContaining(
                  mode == 'legacy'
                      ? '当前面板尚不支持原操作查询'
                      : mode == 'missing'
                      ? '未找到原回执'
                      : '控制记录无法核对',
                ),
              );
            } else {
              await pumpUntilFound(tester, find.text('已读取原控制记录'));
              expect(
                find.text(
                  mode == 'terminal'
                      ? (action == 'restart' ? '已保存阶段：已请求启动' : '已保存阶段：控制已授权')
                      : (action == 'restart'
                            ? '已保存阶段：启动命令已返回'
                            : '已保存阶段：原进程已释放'),
                ),
                findsOneWidget,
              );
            }
            final after = (await tester.runAsync(pair.evidence))!;
            final all = (after['requests'] as List)
                .cast<Map<String, dynamic>>();
            final queries = all
                .skip((before['requests'] as List).length)
                .toList();
            expect(queries.map((row) => '${row['method']} ${row['path']}'), [
              'GET /api/about/native/installation',
              if (mode != 'legacy')
                'GET /api/about/native/control-requests/$id',
            ]);
            expect(
              all.where(
                (row) =>
                    row['method'] == 'POST' &&
                    row['path'] == '/api/about/native/control-requests',
              ),
              hasLength(mode == 'legacy' ? 0 : 1),
            );
            if (mode != 'legacy') {
              expect(after['saved_bytes'], after['current_bytes']);
              expect(after['saved_bytes'], before['saved_bytes']);
              expect(after['starts'], action == 'restart' ? 1 : 0);
              expect(after['starts'], before['starts']);
              expect(after['original_exit'], 0);
              expect(after['forbidden_executions'], false);
              expect(after['failures'], isEmpty);
            }
            expect((await store.load(rebuilt.panelId)).single.requestId, id);
            expect(find.text('已读取最终回执'), findsNothing);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.runAsync(pair.close);
          }
        },
        skip: root == null,
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
  }
}
