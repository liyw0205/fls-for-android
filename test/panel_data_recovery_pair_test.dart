import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_tasks_view.dart';
import 'package:fls_for_android/models/panel_server.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_backup_original_view_test.dart' show waitForBackupQuery;
import 'panel_pair_backend.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart' show tapScriptControl;

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '6987647f07f02d6894399d9ef29e19294d7f2e38',
);
const _previous = '17311bb4e70aa79345ae3aa209fe9b457c57396a';

class _RealHttp extends HttpOverrides {}

class _SavedSession implements PanelCredentialStore {
  _SavedSession(this.panelId, this.credentials);
  final String panelId;
  final PanelSessionCredentials credentials;

  @override
  Future<PanelSessionCredentials?> read(String panelUrl) async {
    expect(panelUrl, panelId);
    return credentials;
  }

  @override
  Future<void> write(String panelUrl, PanelSessionCredentials value) async {
    fail('Recovery must keep the original saved session');
  }

  @override
  Future<void> delete(String panelUrl) async {
    fail('Storage busy must not discard the original saved session');
  }
}

class _DataPair {
  _DataPair(this.process);
  final Process process;
  final ready = Completer<Map<String, dynamic>>();
  final diagnostics = <String>[];
  late final StreamSubscription<String> output;
  late final StreamSubscription<String> errors;
  late final Map<String, dynamic> fixture;
  final control = IOClient(_RealHttp().createHttpClient(null));
  final clients = <PanelApiClient>[];
  final transports = <IOClient>[];

  static Future<_DataPair> start(
    String backend,
    String revision,
    String mode,
  ) async {
    final pair = _DataPair(
      await Process.start('python3', [
        'tool/panel_data_recovery_fixture.py',
        '--backend',
        backend,
        '--revision',
        revision,
        '--mode',
        mode,
      ]),
    );
    pair.output = pair.process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.startsWith('{"data_ready":')) {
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
              'Data fixture exited $code: ${pair.diagnostics.join('\n')}',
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

  IOClient newTransport() {
    final transport = IOClient(_RealHttp().createHttpClient(null));
    transports.add(transport);
    return transport;
  }

  PanelSessionCredentials get credentials => PanelSessionCredentials(
    cookie: fixture['cookie'] as String,
    csrfToken: fixture['csrf'] as String,
  );

  PanelApiClient api() {
    final api = PanelApiClient(
      baseUrl: fixture['base_url'] as String,
      allowInsecureHttp: true,
      actionStore: const SharedPanelActionStore(),
      credentials: credentials,
      client: newTransport(),
    );
    clients.add(api);
    return api;
  }

  Future<Map<String, dynamic>> proof() async {
    final response = await control.get(Uri.parse('${fixture['origin']}/proof'));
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
    process.kill(ProcessSignal.sigterm);
    try {
      await process.exitCode.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
    }
    await output.cancel();
    await errors.cancel();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in [
    'normal',
    'lost',
    'fail-result',
    'orphan',
    'missing',
    'expired',
    'legacy',
  ]) {
    final backend =
        Platform.environment[mode == 'legacy'
            ? previousBaseRoot
            : 'FLS_PAIR_DATA_ROOT'];
    final revision = mode == 'legacy' ? _previous : _revision;
    testWidgets(
      'exact data HTTP rebuilt app clicks $mode with original Cookie and CSRF',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final pair = (await tester.runAsync(
          () => _DataPair.start(backend!, revision, mode),
        ))!;
        try {
          const store = SharedPanelActionStore();
          final target = pair.fixture['target'] as String;
          final original = PanelActionRecord(
            panelId: pair.fixture['base_url'] as String,
            installationId: pair.fixture['installation'] as String,
            kind: 'backup_restore',
            requestId: target,
            createdAt: DateTime.utc(2026, 12, 1),
          );
          await store.add(original);
          final firstApi = pair.api();
          firstApi.close();
          // The rebuilt client gets only the saved session and five-field index.
          var api = pair.api();
          Future<void> mount() => tester.pumpWidget(
            MaterialApp(
              home: PanelTasksView(
                server: PanelServer(name: 'Interrupted FLS', url: api.panelId),
                credentialStore: _SavedSession(api.panelId, pair.credentials),
                allowInsecureHttp: true,
                client: pair.newTransport(),
                actionStore: store,
              ),
            ),
          );
          await mount();
          await pumpUntilFound(tester, find.textContaining('面板正在恢复目录或仍有待处理现场'));
          await tapScriptControl(tester, find.text('任务'));
          await waitForBackupQuery(tester);
          final entryProof = (await tester.runAsync(pair.proof))!;
          final entryCalls = entryProof['calls'] as List;
          expect(entryCalls.map((call) => call['path']), [
            '/api/status',
            '/api/tasks',
          ]);
          expect(entryCalls.every((call) => call['status'] == 503), true);
          expect(entryCalls.every((call) => call['method'] == 'GET'), true);
          await tapScriptControl(tester, find.text('管理'));
          await tapScriptControl(tester, find.text('原操作记录'));
          await pumpUntilFound(tester, find.byTooltip('查询原请求'));
          await tapScriptControl(tester, find.byTooltip('查询原请求'));
          if (mode == 'expired' || mode == 'legacy') {
            await waitForBackupQuery(tester);
            final proof = (await tester.runAsync(pair.proof))!;
            expect(proof['data_present'], false);
            expect(proof['journal_state'], 'prepared');
            expect(proof['action_records'], 1);
            expect(
              (proof['calls'] as List).every((call) => call['method'] == 'GET'),
              true,
            );
            expect(find.text('打开恢复与目录现场'), findsNothing);
            expect(await store.load(api.panelId), hasLength(1));
            return;
          }
          await pumpUntilFound(tester, find.text('打开恢复与目录现场'));
          var proof = (await tester.runAsync(pair.proof))!;
          expect(proof['data_present'], false);
          expect(proof['previous_present'], true);
          expect(proof['journal_state'], 'prepared');
          expect(proof['action_records'], 1);
          expect(proof['original_unchanged'], true);
          expect(
            (proof['calls'] as List).where(
              (call) => (call['path'] as String).contains('/restores/'),
            ),
            isEmpty,
          );
          await tapScriptControl(tester, find.text('打开恢复与目录现场'));
          await pumpUntilFound(tester, find.text('查询当前恢复与目录现场'));
          await tapScriptControl(tester, find.text('查询当前恢复与目录现场'));
          await pumpUntilFound(tester, find.text('恢复目录现场'));
          await waitForBackupQuery(tester);
          proof = (await tester.runAsync(pair.proof))!;
          final readsBefore = (proof['calls'] as List)
              .where((call) => call['method'] == 'GET')
              .length;
          await tapScriptControl(tester, find.text('恢复目录现场'));
          await pumpUntilFound(tester, find.text('确认恢复现场'));
          await tapScriptControl(tester, find.text('确认恢复现场'));
          await pumpUntilFound(
            tester,
            find.byTooltip(
              mode == 'orphan' || mode == 'missing' ? '查询原维护结果' : '查询原恢复结果',
            ),
          );
          await waitForBackupQuery(tester);
          proof = (await tester.runAsync(pair.proof))!;
          final calls = proof['calls'] as List;
          final posts = calls
              .where((call) => call['method'] == 'POST')
              .toList();
          expect(posts, hasLength(1));
          expect(posts.single['cookie'], true);
          expect(posts.single['csrf'], true);
          expect(posts.single['scope'], target);
          expect(posts.single['installation'], original.installationId);
          expect(
            calls.every(
              (call) => call['cookie'] == true && call['token'] == false,
            ),
            true,
          );
          expect(
            calls
                .skip(entryCalls.length)
                .any(
                  (call) => const [
                    '/api/backup/native/files',
                    '/api/backup/native/jobs',
                    '/api/tasks',
                  ].contains(call['path']),
                ),
            false,
          );
          // Only action capability and installation were read before the POST.
          expect(
            calls.where((call) => call['method'] == 'GET').length,
            readsBefore + 2,
          );
          expect(proof['original_config_restored'], true);
          expect(proof['original_unchanged'], true);
          expect(proof['queried_results_unchanged'], true);
          expect(proof['action_records'], 2);

          // Rebuild once more after response loss; independently query both records.
          await tester.pumpWidget(const SizedBox.shrink());
          api.close();
          api = pair.api();
          final recovery = PanelActionRecoveryManager(api, store);
          final records = await store.load(api.panelId);
          expect(records, hasLength(2));
          final action = records.singleWhere(
            (record) => record.requestId != target,
          );
          final receipt = (await tester.runAsync(
            () => recovery.query(action),
          ))!;
          expect(
            receipt.backupRestore?.code ?? receipt.backupMaintenance?.code,
            mode == 'fail-result' ? 'interrupted' : 'directories_rolled_back',
          );
          final first = (await tester.runAsync(
            () => recovery.query(original),
          ))!;
          expect(first.backupRestore!.code, 'restore_submitted');
          proof = (await tester.runAsync(pair.proof))!;
          expect(
            (proof['calls'] as List).where((call) => call['method'] == 'POST'),
            hasLength(1),
          );
          expect(proof['queried_results_unchanged'], true);
          final raw = (await SharedPreferences.getInstance()).getString(
            SharedPanelActionStore.storageKey,
          )!;
          expect(raw, isNot(contains(pair.fixture['cookie'] as String)));
          expect(raw, isNot(contains('full.tar.gz')));
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(pair.close);
        }
      },
      skip: backend == null,
    );
  }
}
