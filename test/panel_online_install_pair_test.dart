import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_online_scripts_view.dart';
import 'package:fls_for_android/models/panel_online_install_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_online_scripts_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_test_http.dart';
import 'script_layout_support.dart' show tapScriptControl;

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: 'e983b051a0a99e2439b7c1158c5fe10a8ff0549c',
);
const _legacyRevision = '6f9c86cf636802379ae0799b87fff683b20e4766';

class _RealInstallHttp extends HttpOverrides {}

class _InstallPair {
  _InstallPair(this.process);
  final Process process;
  final ready = Completer<Map<String, dynamic>>();
  final diagnostics = <String>[];
  late final StreamSubscription<String> output, errors;
  late final Map<String, dynamic> fixture;
  final control = IOClient(_RealInstallHttp().createHttpClient(null));
  final clients = <PanelApiClient>[];
  final transports = <IOClient>[];

  static Future<_InstallPair> start(
    String backend,
    String action,
    String mode,
  ) async {
    final revision = mode == 'legacy' ? _legacyRevision : _revision;
    final pair = _InstallPair(
      await Process.start('python3', [
        'tool/panel_online_install_fixture.py',
        '--backend',
        backend,
        '--revision',
        revision,
        '--action',
        action,
        '--case',
        mode,
      ]),
    );
    pair.output = pair.process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.startsWith('{"install_ready":')) {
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
              'Installation fixture exited $code: ${pair.diagnostics.join('\n')}',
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
    final transport = IOClient(_RealInstallHttp().createHttpClient(null));
    transports.add(transport);
    final api = PanelApiClient(
      baseUrl: fixture['base_url'] as String,
      credentials: credentials,
      allowInsecureHttp: true,
      client: transport,
      actionStore: const SharedPanelActionStore(),
    );
    clients.add(api);
    return api;
  }

  Future<void> harden() async {
    final response = await control.post(
      Uri.parse('${fixture['origin']}/harden'),
    );
    expect(response.statusCode, 200, reason: diagnostics.join('\n'));
  }

  Future<Map<String, dynamic>> evidence() async {
    final response = await control.get(
      Uri.parse('${fixture['origin']}/evidence'),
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
        await process.exitCode.timeout(const Duration(seconds: 15)),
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
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final action in PanelOnlineInstallReceipt.actions) {
    for (final mode in ['normal', 'lost', 'unknown', 'legacy']) {
      final root =
          Platform.environment[mode == 'legacy'
              ? 'FLS_PAIR_ONLINE_INSTALL_LEGACY_ROOT'
              : 'FLS_PAIR_ONLINE_INSTALL_ROOT'];
      testWidgets(
        'real installation HTTP production click $action $mode and reconstruct original',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final pair = (await tester.runAsync(
            () => _InstallPair.start(root!, action, mode),
          ))!;
          try {
            final api = pair.api();
            await tester.runAsync(
              () => api.authenticate(pair.fixture['token'] as String),
            );
            final saved = api.sessionCredentials;
            final manager = PanelOnlineScriptsManager(api);
            Future<void> unauthorized(Object _) async =>
                fail('Unexpected logout');
            final target = pair.fixture['target'] as String;
            await tester.pumpWidget(
              MaterialApp(
                home: action == 'install'
                    ? Scaffold(
                        body: PanelOnlineScriptsView(
                          manager: manager,
                          onUnauthorized: unauthorized,
                        ),
                      )
                    : PanelOnlineInstallRecordView(
                        manager: manager,
                        installId: target,
                        onUnauthorized: unauthorized,
                      ),
              ),
            );
            if (action == 'install') {
              await pumpUntilFound(tester, find.text('Private script'));
              await tapScriptControl(tester, find.text('Private script'));
              await pumpUntilFound(tester, find.text('安装 / 更新'));
              await tapScriptControl(tester, find.text('安装 / 更新'));
              final continueInstall = find.widgetWithText(FilledButton, '继续安装');
              await pumpUntil(
                tester,
                () =>
                    continueInstall.evaluate().length == 1 &&
                    tester.widget<FilledButton>(continueInstall).onPressed !=
                        null,
              );
              await tapScriptControl(tester, continueInstall);
            } else {
              final label = switch (action) {
                'install_stop' => '停止',
                'install_retry' => '重试安装',
                'install_start_retry' => '恢复启动',
                'install_task_confirm' => '确认任务导入',
                'install_task_retry' => '恢复任务导入',
                _ => '重新加载调度器',
              };
              await pumpUntilFound(tester, find.text(label));
              await tapScriptControl(tester, find.text(label));
              if (action == 'install_retry') {
                await pumpUntilFound(tester, find.text('继续重试'));
                await tapScriptControl(tester, find.text('继续重试'));
              }
            }
            await pumpUntilFound(tester, find.text('安装原操作结果'));
            await pumpUntil(
              tester,
              () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
            );
            const store = SharedPanelActionStore();
            final records = (await tester.runAsync(
              () => store.load(api.panelId),
            ))!;
            final original = (await tester.runAsync(pair.evidence))!;
            final posts = (original['calls'] as List)
                .where(
                  (c) =>
                      c['method'] == 'POST' &&
                      (c['path'] as String).startsWith('/api/online-scripts/'),
                )
                .toList();
            if (mode == 'legacy') {
              expect(find.text('本次操作未提交'), findsOneWidget);
              expect(find.textContaining('面板尚不支持安装原结果'), findsOneWidget);
              expect(records, isEmpty);
              expect(posts, isEmpty);
              expect(original['observations'], isEmpty);
              expect(original['starts'], isEmpty);
              expect(original['source_calls'], isEmpty);
              expect(original['scheduler_calls'], isEmpty);
            } else {
              expect(records, hasLength(1));
              final id = records.single.requestId;
              expect(records.single.kind, 'online_script_install');
              expect(records.single.toJson(), hasLength(5));
              expect(posts, hasLength(1));
              final observations = original['observations'] as List;
              expect(
                observations,
                hasLength(action == 'install_task_retry' ? 2 : 1),
              );
              if (action == 'install_task_retry') {
                expect((observations.first as List).sublist(2, 4), [
                  'published',
                  'unknown',
                ]);
                expect((observations.last as List).sublist(2, 4), [
                  'published',
                  'applied',
                ]);
              }
              final starts = const {
                'install',
                'install_retry',
                'install_start_retry',
              }.contains(action);
              expect(original['starts'], hasLength(starts ? 1 : 0));
              expect(original['source_calls'], hasLength(starts ? 1 : 0));
              expect(
                original['scheduler_calls'],
                hasLength(
                  const {
                        'install_task_retry',
                        'install_reload',
                      }.contains(action)
                      ? 1
                      : 0,
                ),
              );
              final effects = original['effects'] as Map;
              if (starts) expect(effects['target_downloaded'], true);
              if (action == 'install_stop') {
                expect(effects['stop_requested'], true);
                expect(effects['still_running'], true);
              }
              if (const {
                'install_task_confirm',
                'install_task_retry',
                'install_reload',
              }.contains(action)) {
                expect(effects['tasks'], 1);
              }
              if (mode == 'lost') {
                expect(find.text('原安装操作结果仍未知'), findsOneWidget);
              }
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.runAsync(pair.harden);
              api.close();
              final rebuilt = pair.api(credentials: saved);
              final before = (await tester.runAsync(pair.evidence))!;
              await tester.pumpWidget(
                MaterialApp(
                  home: PanelActionRecoveryView(
                    manager: PanelActionRecoveryManager(rebuilt, store),
                    onUnauthorized: unauthorized,
                  ),
                ),
              );
              await pumpUntilFound(tester, find.text('在线脚本安装'));
              await tapScriptControl(tester, find.byTooltip('查询原请求'));
              await pumpUntilFound(tester, find.text('已读取原安装回执'));
              final receipt = (await tester.runAsync(
                () => PanelActionRecoveryManager(
                  rebuilt,
                  store,
                ).query(records.single),
              ))!.onlineInstall!;
              expect(receipt.action, action);
              expect(
                receipt.status,
                mode == 'unknown'
                    ? 'unknown'
                    : (observations.last as List).first,
              );
              expect(receipt.installId, action == 'install' ? id : target);
              if (action == 'install_retry' && mode != 'unknown') {
                expect(
                  receipt.childInstallId,
                  (original['starts'] as List).single,
                );
                expect(receipt.childInstallId, isNot(id));
                expect(receipt.childInstallId, isNot(target));
              } else {
                expect(receipt.childInstallId, isNull);
              }
              final proof = (await tester.runAsync(pair.evidence))!;
              expect(
                proof['violations'],
                isEmpty,
                reason: pair.diagnostics.join('\n'),
              );
              expect(proof['unchanged'], true);
              expect(proof['starts'], original['starts']);
              expect(proof['scheduler_calls'], original['scheduler_calls']);
              expect(proof['source_calls'], original['source_calls']);
              expect(
                (proof['calls'] as List)
                    .skip((before['calls'] as List).length)
                    .map((c) => '${c['method']} ${c['path']}')
                    .toList(),
                [
                  'GET /api/about/native/installation',
                  'GET /api/online-scripts/install-action-requests/$id',
                  'GET /api/about/native/installation',
                  'GET /api/online-scripts/install-action-requests/$id',
                ],
              );
            }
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
