import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_online_script_admin_view.dart';
import 'package:fls_for_android/features/panel_online_scripts_view.dart';
import 'package:fls_for_android/features/panel_online_task_operation_view.dart';
import 'package:fls_for_android/models/panel_online_task_receipt.dart';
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
  defaultValue: '6f9c86cf636802379ae0799b87fff683b20e4766',
);
const _legacyRevision = '0308d13c55259d07d21e971bd540bace7493a1fb';
const _id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

class _RealTaskHttp extends HttpOverrides {}

class _TaskPair {
  _TaskPair(this.process);
  final Process process;
  final ready = Completer<Map<String, dynamic>>();
  final diagnostics = <String>[];
  late final StreamSubscription<String> output, errors;
  late final Map<String, dynamic> fixture;
  final control = IOClient(_RealTaskHttp().createHttpClient(null));
  final clients = <PanelApiClient>[];
  final transports = <IOClient>[];

  static Future<_TaskPair> start(
    String backend,
    String action,
    String mode,
  ) async {
    final revision = mode == 'legacy' ? _legacyRevision : _revision;
    final pair = _TaskPair(
      await Process.start('python3', [
        'tool/panel_online_task_fixture.py',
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
          if (line.startsWith('{"task_ready":')) {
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
              'Task fixture exited $code: ${pair.diagnostics.join('\n')}',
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
    final transport = IOClient(_RealTaskHttp().createHttpClient(null));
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

Future<Map<String, dynamic>> _submitTask(
  PanelOnlineScriptsManager manager,
  String action,
  Map<String, dynamic> fixture,
  void Function() check,
) {
  final target = fixture['target'] as String;
  return switch (action) {
    'import_tasks' => manager.importTasks(
      scriptId: 'demo',
      requestId: _id,
      taskIndexes: [1],
      beforeDispatch: check,
    ),
    'import_confirm' => manager.confirmTaskImport(
      target,
      requestId: _id,
      beforeDispatch: check,
    ),
    'import_reload' => manager.reloadTaskImportScheduler(
      target,
      requestId: _id,
      beforeDispatch: check,
    ),
    'import_archive' => manager.archiveTaskImport(
      target,
      requestId: _id,
      beforeDispatch: check,
    ),
    'task_link' || 'refresh_task_link' => manager.linkTasks(
      scriptId: 'demo',
      requestId: _id,
      refreshRequestId: action == 'refresh_task_link'
          ? fixture['refresh'] as String
          : '',
      taskLinkRequestId: action == 'refresh_task_link' ? target : null,
      beforeDispatch: check,
    ),
    'task_link_confirm' => manager.confirmTaskLink(
      target,
      requestId: _id,
      beforeDispatch: check,
    ),
    _ => manager.archiveTaskLink(target, requestId: _id, beforeDispatch: check),
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final action in PanelOnlineTaskReceipt.actions) {
    for (final mode in ['normal', 'lost', 'unknown', 'legacy']) {
      final root =
          Platform.environment[mode == 'legacy'
              ? 'FLS_PAIR_ONLINE_TASK_LEGACY_ROOT'
              : 'FLS_PAIR_ONLINE_TASK_ROOT'];
      testWidgets(
        'real task HTTP production click $action $mode and reconstruct original',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final pair = (await tester.runAsync(
            () => _TaskPair.start(root!, action, mode),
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
            Widget page;
            if (mode == 'legacy') {
              page = PanelOnlineTaskOperationView(
                manager: manager,
                requestId: _id,
                onUnauthorized: unauthorized,
                submit: (check) =>
                    _submitTask(manager, action, pair.fixture, check),
              );
            } else if (const {'import_tasks', 'task_link'}.contains(action)) {
              page = Scaffold(
                body: PanelOnlineScriptsView(
                  manager: manager,
                  onUnauthorized: unauthorized,
                ),
              );
            } else if (action == 'refresh_task_link') {
              page = PanelOnlineScriptRefreshView(
                manager: manager,
                requestId: pair.fixture['refresh'] as String,
                onUnauthorized: unauthorized,
              );
            } else {
              page = PanelOnlineScriptTaskRecordView(
                manager: manager,
                requestId: pair.fixture['target'] as String,
                taskImport: action.startsWith('import_'),
                onUnauthorized: unauthorized,
              );
            }
            await tester.pumpWidget(MaterialApp(home: page));
            if (mode != 'legacy') {
              if (const {'import_tasks', 'task_link'}.contains(action)) {
                await pumpUntilFound(tester, find.text('Private demo'));
                await tapScriptControl(tester, find.text('Private demo'));
                final command = find.text(
                  action == 'import_tasks' ? '单独导入' : '同步外部任务源',
                );
                await pumpUntilFound(tester, command);
                await tapScriptControl(tester, command);
                if (action == 'import_tasks') {
                  await pumpUntilFound(tester, find.text('Daily'));
                  await tapScriptControl(tester, find.text('Daily'));
                  await tapScriptControl(tester, find.text('继续 · 已选 1 个任务'));
                } else {
                  await pumpUntil(
                    tester,
                    () =>
                        find.text('开始同步').evaluate().isNotEmpty ||
                        find.text('在线任务原操作结果').evaluate().isNotEmpty,
                  );
                  if (find.text('开始同步').evaluate().isNotEmpty) {
                    await tapScriptControl(tester, find.text('开始同步'));
                  }
                }
              } else if (action == 'refresh_task_link') {
                await pumpUntilFound(tester, find.byTooltip('重试此任务源'));
                await tapScriptControl(tester, find.byTooltip('重试此任务源'));
              } else {
                final label = action.endsWith('archive')
                    ? '归档记录'
                    : action == 'import_reload'
                    ? '重新加载调度器'
                    : '核对原请求';
                await pumpUntilFound(tester, find.text(label));
                await tapScriptControl(tester, find.text(label));
                if (action.endsWith('archive')) {
                  await pumpUntilFound(tester, find.text('归档此请求？'));
                  await tapScriptControl(
                    tester,
                    find.widgetWithText(FilledButton, '归档记录'),
                  );
                }
              }
            }
            await pumpUntilFound(tester, find.text('在线任务原操作结果'));
            await pumpUntil(
              tester,
              () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
            );
            const store = SharedPanelActionStore();
            final records = (await tester.runAsync(
              () => store.load(api.panelId),
            ))!;
            if (mode == 'legacy') {
              expect(find.text('本次操作未提交'), findsOneWidget);
              expect(find.textContaining('面板尚不支持在线任务原结果'), findsOneWidget);
              expect(records, isEmpty);
              final proof = (await tester.runAsync(pair.evidence))!;
              expect(proof['observations'], isEmpty);
              expect(
                (proof['calls'] as List).where(
                  (c) =>
                      c['method'] == 'POST' &&
                      (c['path'] as String).startsWith('/api/online-scripts/'),
                ),
                isEmpty,
              );
            } else {
              expect(records, hasLength(1));
              final id = records.single.requestId;
              expect(records.single.kind, 'online_script_task');
              if (mode == 'lost') {
                expect(find.text('原在线任务操作结果仍未知'), findsOneWidget);
              }
              final originalProof = (await tester.runAsync(pair.evidence))!;
              expect(originalProof['observations'], hasLength(1));
              if (action == 'import_tasks') {
                expect(originalProof['effect_state'], {
                  'tasks': 1,
                  'cache_tasks': 1,
                });
              } else if (const {
                'task_link',
                'refresh_task_link',
              }.contains(action)) {
                expect(originalProof['effect_state'], {
                  'tasks': 0,
                  'cache_tasks': 2,
                });
              }
              expect(
                originalProof['scheduler_calls'],
                hasLength(
                  const {'import_tasks', 'import_reload'}.contains(action)
                      ? 1
                      : 0,
                ),
              );
              expect(
                originalProof['source_calls'],
                hasLength(
                  const {'task_link', 'refresh_task_link'}.contains(action)
                      ? 1
                      : 0,
                ),
              );
              final post = (originalProof['calls'] as List).where(
                (c) =>
                    c['method'] == 'POST' &&
                    (c['path'] as String).startsWith('/api/online-scripts/'),
              );
              expect(post, hasLength(1));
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
              await pumpUntilFound(tester, find.text('在线任务导入与同步'));
              await tapScriptControl(tester, find.byTooltip('查询原请求'));
              await pumpUntilFound(tester, find.text('已读取原在线任务回执'));
              final receipt = (await tester.runAsync(
                () => PanelActionRecoveryManager(
                  rebuilt,
                  store,
                ).query(records.single),
              ))!.onlineTask!;
              expect(receipt.action, action);
              expect(
                receipt.status,
                mode == 'unknown'
                    ? 'unknown'
                    : ((originalProof['observations'] as List).single as List)
                          .first,
              );
              if (action == 'refresh_task_link') {
                expect(receipt.operationRequestId, pair.fixture['target']);
                expect(receipt.refreshRequestId, pair.fixture['refresh']);
                expect(id, isNot(receipt.operationRequestId));
                expect(id, isNot(receipt.refreshRequestId));
              }
              final proof = (await tester.runAsync(pair.evidence))!;
              expect(
                proof['violations'],
                isEmpty,
                reason: pair.diagnostics.join('\n'),
              );
              expect(proof['unchanged'], true);
              expect(
                (proof['calls'] as List)
                    .skip((before['calls'] as List).length)
                    .map((c) => '${c['method']} ${c['path']}')
                    .toList(),
                [
                  'GET /api/about/native/installation',
                  'GET /api/online-scripts/task-action-requests/$id',
                  'GET /api/about/native/installation',
                  'GET /api/online-scripts/task-action-requests/$id',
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
