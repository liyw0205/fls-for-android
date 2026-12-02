import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_script_debug_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_pair_backend.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart' show tapScriptControl;

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '6d8a6bcec60bf349bf7185ef352f4b45374e5118',
);
const _legacyRevision = '17311bb4e70aa79345ae3aa209fe9b457c57396a';

class _RealHttp extends HttpOverrides {}

class _DebugPair {
  _DebugPair(this.process);
  final Process process;
  final ready = Completer<Map<String, dynamic>>();
  final diagnostics = <String>[];
  late final StreamSubscription<String> output, errors;
  late final Map<String, dynamic> fixture;
  final control = IOClient(_RealHttp().createHttpClient(null));
  final clients = <PanelApiClient>[];
  final transports = <IOClient>[];

  static Future<_DebugPair> start(
    String backend,
    String action,
    String mode,
  ) async {
    final revision = mode == 'legacy' ? _legacyRevision : _revision;
    final pair = _DebugPair(
      await Process.start('python3', [
        'tool/panel_script_debug_fixture.py',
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
          if (line.startsWith('{"debug_ready":')) {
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
              'Debug fixture exited $code: ${pair.diagnostics.join('\n')}',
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final action in ['start', 'stop']) {
    for (final mode in [
      'normal',
      'lost',
      'terminal',
      'missing',
      'corrupt',
      'history',
      'legacy',
    ]) {
      final root =
          Platform.environment[mode == 'legacy'
              ? previousBaseRoot
              : 'FLS_PAIR_DEBUG_ROOT'];
      testWidgets(
        'exact debug HTTP $action $mode rebuilds only original GET without processes',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final pair = (await tester.runAsync(
            () => _DebugPair.start(root!, action, mode),
          ))!;
          try {
            const store = SharedPanelActionStore();
            final first = pair.api();
            const id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
            late PanelSessionCredentials saved;
            await tester.runAsync(() async {
              await first.authenticate(pair.fixture['token'] as String);
              saved = first.sessionCredentials;
              final manager = PanelScriptDebugManager(first);
              final pending = action == 'start'
                  ? manager.start(path: 'fixture.py', requestId: id)
                  : manager.stop(
                      pair.fixture['target'] as String,
                      requestId: id,
                    );
              if (mode == 'normal' || mode == 'history') {
                await pending;
              } else {
                await expectLater(pending, throwsA(isA<PanelApiException>()));
              }
            });
            if (mode == 'legacy') {
              expect(await store.load(first.panelId), isEmpty);
              final proof = (await tester.runAsync(pair.evidence))!;
              expect(proof['launches'], 0);
              expect(proof['stops'], 0);
              expect(proof['signals'], 0);
              expect(proof['effects'], isEmpty);
              expect(proof['violations'], isEmpty);
              final calls = (proof['calls'] as List)
                  .cast<Map<String, dynamic>>();
              expect(
                calls.where(
                  (row) =>
                      row['path'] == '/api/scripts/debug-action-capabilities',
                ),
                hasLength(1),
              );
              expect(
                calls.where(
                  (row) =>
                      row['method'] == 'POST' &&
                      (row['path'] as String).startsWith('/api/scripts/'),
                ),
                isEmpty,
              );
              return;
            }
            final records = await store.load(first.panelId);
            expect(records.single.kind, 'script_debug');
            expect(records.single.requestId, id);
            expect(records.single.toJson(), hasLength(5));
            expect(
              jsonEncode(records.single.toJson()),
              isNot(contains('fixture.py')),
            );
            await tester.runAsync(pair.harden);
            first.close();
            final before = (await tester.runAsync(pair.evidence))!;
            expect(before['hardened'], isTrue);
            expect(
              before['effects'],
              mode == 'history' ? 'started\nstarted\n' : 'started\n',
            );
            expect(before['launches'], mode == 'history' ? 2 : 1);
            expect(before['stops'], action == 'stop' ? 1 : 0);
            final rebuilt = pair.api(credentials: saved);
            await tester.pumpWidget(
              MaterialApp(
                home: PanelActionRecoveryView(
                  manager: PanelActionRecoveryManager(rebuilt, store),
                  onUnauthorized: (_) async => fail('unexpected debug logout'),
                ),
              ),
            );
            await pumpUntilFound(tester, find.byTooltip('查询原请求'));
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            if (mode == 'missing' || mode == 'corrupt') {
              await pumpUntilFound(
                tester,
                find.textContaining(
                  mode == 'missing' ? '未找到原回执' : '无法读取原调试操作结果',
                ),
              );
            } else {
              await pumpUntilFound(
                tester,
                find.text(
                  mode == 'terminal'
                      ? '原调试操作结果仍未知'
                      : action == 'start'
                      ? '原启动请求已受理'
                      : '原停止意图已保存',
                ),
              );
              expect(find.text('打开当前调试作业'), findsOneWidget);
            }
            final after = (await tester.runAsync(pair.evidence))!;
            expect(after['unchanged'], isTrue);
            expect(after['violations'], isEmpty);
            for (final field in ['effects', 'launches', 'stops', 'signals']) {
              expect(after[field], before[field], reason: field);
            }
            final calls = after['calls'] as List;
            expect(
              calls
                  .skip((before['calls'] as List).length)
                  .map((row) => '${row['method']} ${row['path']}'),
              [
                'GET /api/about/native/installation',
                'GET /api/scripts/debug-action-requests/$id',
              ],
            );
            expect((await store.load(rebuilt.panelId)).single.requestId, id);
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
