import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_online_script_admin_view.dart';
import 'package:fls_for_android/models/panel_online_source_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_online_scripts_manager.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_pair_backend.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart' show tapScriptControl;

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '0308d13c55259d07d21e971bd540bace7493a1fb',
);
const _legacyRevision = '17311bb4e70aa79345ae3aa209fe9b457c57396a';
const _id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _parent = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

class _RealHttp extends HttpOverrides {}

class _SourcePair {
  _SourcePair(this.process);
  final Process process;
  final ready = Completer<Map<String, dynamic>>();
  final diagnostics = <String>[];
  late final StreamSubscription<String> output, errors;
  late final Map<String, dynamic> fixture;
  final control = IOClient(_RealHttp().createHttpClient(null));
  final clients = <PanelApiClient>[];
  final transports = <IOClient>[];

  static Future<_SourcePair> start(
    String backend,
    String action,
    String mode,
  ) async {
    final revision = mode == 'legacy' ? _legacyRevision : _revision;
    final pair = _SourcePair(
      await Process.start('python3', [
        'tool/panel_online_source_fixture.py',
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
          if (line.startsWith('{"source_ready":')) {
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
              'Source fixture exited $code: ${pair.diagnostics.join('\n')}',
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

Future<Object?> _submit(PanelApiClient api, String action) async {
  final manager = PanelOnlineScriptsManager(api);
  if (action == 'source_save') {
    final source = await manager.fetchSourceCache();
    return manager.saveSourceCache(
      requestId: _id,
      jsonText:
          '[{"id":"demo","name":"private source","type":"raw","link":"https://example.invalid/private.sh"}]',
      cacheRevision: source['cache_revision'] as String,
    );
  }
  return switch (action) {
    'refresh' => manager.startRefresh(requestId: _id),
    'refresh_retry' => manager.retryRefresh(
      requestId: _parent,
      retryRequestId: _id,
    ),
    'refresh_confirm' => manager.confirmRefresh(_parent, requestId: _id),
    _ => manager.recoverRefresh(_parent, requestId: _id),
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final action in PanelOnlineSourceReceipt.actions) {
    for (final mode in ['normal', 'lost', 'legacy']) {
      final root =
          Platform.environment[mode == 'legacy'
              ? previousBaseRoot
              : 'FLS_PAIR_ONLINE_SOURCE_ROOT'];
      testWidgets(
        'production source HTTP click $action $mode and reconstruct original',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final pair = (await tester.runAsync(
            () => _SourcePair.start(root!, action, mode),
          ))!;
          try {
            final first = pair.api();
            await tester.runAsync(
              () => first.authenticate(pair.fixture['token'] as String),
            );
            final saved = first.sessionCredentials;
            final manager = PanelOnlineScriptsManager(first);
            await tester.pumpWidget(
              MaterialApp(
                home: action == 'source_save'
                    ? Scaffold(
                        body: PanelOnlineScriptSourceEditorView(
                          manager: manager,
                          onUnauthorized: (_) async =>
                              fail('Unexpected logout'),
                        ),
                      )
                    : action == 'refresh'
                    ? PanelOnlineScriptAdminView(
                        manager: manager,
                        onUnauthorized: (_) async => fail('Unexpected logout'),
                      )
                    : PanelOnlineScriptRefreshView(
                        manager: manager,
                        requestId: _parent,
                        onUnauthorized: (_) async => fail('Unexpected logout'),
                      ),
              ),
            );
            if (action == 'source_save') {
              await pumpUntil(
                tester,
                () =>
                    tester.widget<TextField>(find.byType(TextField)).enabled ==
                    true,
              );
              tester
                      .widget<TextField>(find.byType(TextField))
                      .controller!
                      .text =
                  '[{"id":"demo","name":"private source","type":"raw","link":"https://example.invalid/private.sh"}]';
            } else {
              await pumpUntil(
                tester,
                () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
              );
            }
            final label = switch (action) {
              'source_save' => '保存',
              'refresh' => '同步脚本源',
              'refresh_retry' => '重试同步',
              'refresh_confirm' => '核对结果',
              _ => '修复回执',
            };
            await tapScriptControl(tester, find.text(label));
            if (action == 'refresh_retry') {
              await pumpUntilFound(tester, find.text('明确重试'));
              await tapScriptControl(tester, find.text('明确重试'));
            }
            await pumpUntilFound(tester, find.text('源管理原操作结果'));
            await pumpUntil(
              tester,
              () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
            );
            const store = SharedPanelActionStore();
            final records = (await tester.runAsync(
              () => store.load(first.panelId),
            ))!;
            if (mode == 'legacy') {
              expect(find.text('本次操作未提交'), findsOneWidget);
              expect(find.textContaining('面板尚不支持源管理原结果'), findsOneWidget);
              expect(records, isEmpty);
              final proof = (await tester.runAsync(pair.evidence))!;
              expect(proof['effects'], isEmpty);
              expect(
                (proof['calls'] as List).where(
                  (c) =>
                      (c['method'] == 'POST' || c['method'] == 'PUT') &&
                      (c['path'] as String).startsWith('/api/online-scripts/'),
                ),
                isEmpty,
              );
            } else {
              expect(records, hasLength(1));
              final id = records.single.requestId;
              expect(id, isNot(_parent));
              if (mode == 'lost') {
                expect(find.text('原源管理操作结果仍未知'), findsOneWidget);
              }
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.runAsync(pair.harden);
              first.close();
              final rebuilt = pair.api(credentials: saved);
              final before = (await tester.runAsync(pair.evidence))!;
              await tester.pumpWidget(
                MaterialApp(
                  home: PanelActionRecoveryView(
                    manager: PanelActionRecoveryManager(rebuilt, store),
                    onUnauthorized: (_) async => fail('Unexpected logout'),
                  ),
                ),
              );
              await pumpUntilFound(tester, find.text('脚本源管理'));
              await tapScriptControl(tester, find.byTooltip('查询原请求'));
              await pumpUntilFound(tester, find.text('已读取原源管理回执'));
              final proof = (await tester.runAsync(pair.evidence))!;
              expect(
                proof['violations'],
                isEmpty,
                reason: pair.diagnostics.join('\n'),
              );
              expect(proof['unchanged'], true);
              expect(proof['effects'], hasLength(1));
              expect(
                (proof['calls'] as List)
                    .skip((before['calls'] as List).length)
                    .map((c) => '${c['method']} ${c['path']}')
                    .toList(),
                [
                  'GET /api/about/native/installation',
                  'GET /api/online-scripts/source-action-requests/$id',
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
              ? previousBaseRoot
              : 'FLS_PAIR_ONLINE_SOURCE_ROOT'];
      testWidgets(
        'exact source HTTP $action $mode rebuilds original GET without mutable state',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final pair = (await tester.runAsync(
            () => _SourcePair.start(root!, action, mode),
          ))!;
          try {
            const store = SharedPanelActionStore();
            final first = pair.api();
            late PanelSessionCredentials saved;
            await tester.runAsync(() async {
              await first.authenticate(pair.fixture['token'] as String);
              saved = first.sessionCredentials;
              if (mode == 'legacy') {
                await expectLater(
                  _submit(first, action),
                  throwsA(
                    isA<PanelApiException>().having(
                      (e) => e.statusCode,
                      'old capability',
                      404,
                    ),
                  ),
                );
                final installation = await first.fetchInstallationIdentity();
                await store.add(
                  PanelActionRecord(
                    panelId: first.panelId,
                    installationId: installation!,
                    kind: 'online_script_source',
                    requestId: _id,
                    createdAt: DateTime.utc(2026, 12, 1),
                  ),
                );
              } else {
                final capability =
                    await first.getJson(
                          '/api/online-scripts/source-action-capabilities',
                        )
                        as Map;
                expect(
                  (capability['capabilities'] as Map)['original_results'],
                  isTrue,
                );
                if (mode == 'normal') {
                  final result = await _submit(first, action) as Map;
                  expect(
                    PanelOnlineSourceReceipt.fromJson(
                      result['receipt'],
                      _id,
                    ).action,
                    action,
                  );
                } else {
                  await expectLater(
                    _submit(first, action),
                    throwsA(isA<PanelApiException>()),
                  );
                }
                expect(
                  (await store.load(first.panelId)).single.kind,
                  'online_script_source',
                );
                await pair.harden();
              }
              first.close();
            });
            final rebuilt = pair.api(credentials: saved);
            final evidenceBefore = (await tester.runAsync(pair.evidence))!;
            await tester.pumpWidget(
              MaterialApp(
                home: PanelActionRecoveryView(
                  manager: PanelActionRecoveryManager(rebuilt, store),
                  onUnauthorized: (_) async => fail('unexpected logout'),
                ),
              ),
            );
            await pumpUntilFound(tester, find.text('脚本源管理'));
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            if (const {'missing', 'legacy'}.contains(mode)) {
              await pumpUntilFound(tester, find.text('未找到原回执，操作结果仍未知，请核对面板状态'));
              expect(find.text('已读取原源管理回执'), findsNothing);
            } else if (mode == 'corrupt') {
              await pumpUntilFound(tester, find.text('无法读取原在线脚本源操作结果'));
              expect(find.text('已读取原源管理回执'), findsNothing);
            } else {
              await pumpUntilFound(tester, find.text('已读取原源管理回执'));
              if (mode == 'terminal') {
                expect(find.text('原源管理操作结果仍未知'), findsOneWidget);
              } else {
                expect(find.text('原源管理操作结果仍未知'), findsNothing);
              }
            }
            expect(
              (await tester.runAsync(
                () => store.load(rebuilt.panelId),
              ))!.single.toJson(),
              hasLength(5),
            );
            final proof = (await tester.runAsync(pair.evidence))!;
            expect(proof['unchanged'], isTrue);
            expect(
              proof['violations'],
              isEmpty,
              reason: pair.diagnostics.join('\n'),
            );
            expect((proof['effects'] as List).length, mode == 'legacy' ? 0 : 1);
            final later = (proof['calls'] as List)
                .skip((evidenceBefore['calls'] as List).length)
                .cast<Map>();
            expect(later.map((c) => '${c['method']} ${c['path']}').toList(), [
              'GET /api/about/native/installation',
              'GET /api/online-scripts/source-action-requests/$_id',
            ]);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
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
