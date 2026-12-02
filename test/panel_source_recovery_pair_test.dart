import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_maintenance_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_pair_backend.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart' show tapScriptControl;

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '0fb046fadffa7974871d7438fb224980df20c490',
);
const _legacyRevision = '17311bb4e70aa79345ae3aa209fe9b457c57396a';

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

  static Future<_SourcePair> start(String backend, String mode) async {
    final revision = mode == 'legacy' ? _legacyRevision : _revision;
    final pair = _SourcePair(
      await Process.start('python3', [
        'tool/panel_maintenance_fixture.py',
        '--backend',
        backend,
        '--revision',
        revision,
        '--source-jobs',
        '--recovery-case',
        mode == 'legacy' ? 'normal' : mode,
      ]),
    );
    pair.output = pair.process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.startsWith('{"maintenance_ready":')) {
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
  final backend = Platform.environment['FLS_PAIR_SOURCE_ROOT'];
  for (final action in ['refresh', 'update']) {
    for (final mode in [
      'normal',
      'lost',
      'terminal',
      'missing',
      'corrupt',
      'legacy',
    ]) {
      final root = mode == 'legacy'
          ? Platform.environment[previousBaseRoot]
          : backend;
      testWidgets(
        'exact source HTTP $action $mode rebuilds five-field navigation without Git or replay',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final pair = (await tester.runAsync(
            () => _SourcePair.start(root!, mode),
          ))!;
          try {
            const store = SharedPanelActionStore();
            final first = pair.api();
            late PanelSessionCredentials saved;
            late String id;
            await tester.runAsync(() async {
              await first.authenticate('maintenance-fixture-token');
              saved = first.sessionCredentials;
              final manager = PanelMaintenanceManager(first);
              await manager.fetchInfo();
              final operation = manager.prepare(
                target: action == 'update'
                    ? pair.fixture['target'] as String
                    : null,
              );
              id = operation.requestId;
              if (mode == 'normal' || mode == 'legacy') {
                await manager.submit(operation);
              } else {
                await expectLater(
                  manager.submit(operation),
                  throwsA(isA<PanelApiException>()),
                );
              }
            });
            final records = await store.load(first.panelId);
            expect(records.single.kind, 'source_job');
            expect(records.single.requestId, id);
            expect(records.single.toJson(), hasLength(5));
            first.close();
            final before = (await tester.runAsync(pair.evidence))!;
            expect(
              before['executed_head'],
              action == 'update'
                  ? pair.fixture['target']
                  : pair.fixture['head'],
            );
            final rebuilt = pair.api(credentials: saved);
            await tester.pumpWidget(
              MaterialApp(
                home: PanelActionRecoveryView(
                  manager: PanelActionRecoveryManager(rebuilt, store),
                  onUnauthorized: (_) async =>
                      fail('saved session must survive source maintenance'),
                ),
              ),
            );
            await pumpUntilFound(tester, find.byTooltip('查询原请求'));
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            if (mode == 'missing' || mode == 'corrupt') {
              await pumpUntilFound(
                tester,
                find.textContaining(
                  mode == 'missing' ? '未找到原回执' : '源码维护记录无法核对',
                ),
              );
            } else {
              await pumpUntilFound(tester, find.text('已读取原作业记录'));
              expect(
                find.text(
                  mode == 'legacy'
                      ? '旧版面板未提供独立持久阶段'
                      : mode == 'terminal'
                      ? '已保存阶段：执行中'
                      : '已保存阶段：操作已完成',
                ),
                findsOneWidget,
              );
            }
            final after = (await tester.runAsync(pair.evidence))!;
            expect(after['checkpoint_files_unchanged'], true);
            expect(after['head'], pair.fixture['head']);
            expect(after['violations'], isEmpty);
            expect(after['commands'], before['commands']);
            expect(after['source_commands'], before['source_commands']);
            final all = after['requests'] as List;
            final queryCalls = all
                .skip((before['requests'] as List).length)
                .cast<Map<String, dynamic>>()
                .toList();
            expect(queryCalls.map((row) => '${row['method']} ${row['path']}'), [
              'GET /api/about/native/installation',
              'GET /api/about/native/source-jobs/$id',
            ]);
            expect(
              all.where(
                (row) =>
                    row['method'] == 'POST' &&
                    row['path'] == '/api/about/native/source-jobs',
              ),
              hasLength(1),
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
