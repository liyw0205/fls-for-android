import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/models/panel_task_draft.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_tasks_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '17311bb4e70aa79345ae3aa209fe9b457c57396a',
);
const _legacyRevision = 'ec318d8659fad6c9fd75b97e18fe6978c735e8a1';

void main() {
  final backend = Platform.environment['FLS_PAIR_ROOT'];
  final legacy = Platform.environment['FLS_PAIR_LEGACY_ROOT'];
  test(
    'exact task save HTTP pair queries original save and reload after task removal with zero replay',
    () async {
      SharedPreferences.setMockInitialValues({});
      final process = await Process.start('python3', [
        'tool/panel_task_save_fixture.py',
        '--backend',
        backend!,
        '--revision',
        _revision,
      ]);
      final ready = Completer<Map<String, dynamic>>();
      final diagnostics = <String>[];
      final output = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            if (line.startsWith('{"task_save_ready":')) {
              if (!ready.isCompleted) {
                ready.complete(jsonDecode(line) as Map<String, dynamic>);
              }
            } else {
              diagnostics.add(line);
            }
          });
      final errors = process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(diagnostics.add);
      unawaited(
        process.exitCode.then((code) {
          if (!ready.isCompleted) {
            ready.completeError(
              StateError(
                'Task save fixture exited $code: ${diagnostics.join('\n')}',
              ),
            );
          }
        }),
      );
      PanelApiClient? api;
      try {
        final fixture = await ready.future.timeout(const Duration(seconds: 30));
        expect(fixture['revision'], _revision);
        const store = SharedPanelActionStore();
        api = PanelApiClient(
          baseUrl: fixture['base_url'] as String,
          allowInsecureHttp: true,
          actionStore: store,
        );
        expect(
          (await api.authenticate('task-save-fixture-token')).authenticated,
          true,
        );
        var manager = PanelTasksManager(api);
        final draft = PanelTaskDraft.fromTask({
          'name': 'private-name',
          'command': 'python private.py',
          'enabled': true,
          'env': {'SECRET': 'private-value'},
          'notify': {'mode': 'none', 'ids': []},
        });
        await expectLater(
          manager.createTask(draft, requestId: 'a' * 32),
          throwsA(isA<PanelApiException>()),
        );
        expect(
          (await manager.queryTaskSave('a' * 32)).reloadStatus,
          'succeeded',
        );
        final detail = await manager.fetchTaskDetail('a' * 32);
        final later = PanelTaskDraft.fromTask({
          ...detail.task,
          'command': 'python later.py',
        });
        await expectLater(
          manager.updateTask(
            'a' * 32,
            later,
            expectedUpdatedAt: detail.task['updated_at'] as String,
            requestId: 'b' * 32,
          ),
          throwsA(isA<PanelApiException>()),
        );
        expect((await manager.queryTaskSave('b' * 32)).reloadStatus, 'failed');
        final credentials = api.sessionCredentials;
        api.close();
        expect(
          (await http.post(
            Uri.parse(fixture['remove_url'] as String),
          )).statusCode,
          200,
        );
        api = PanelApiClient(
          baseUrl: fixture['base_url'] as String,
          allowInsecureHttp: true,
          actionStore: store,
          credentials: credentials,
        );
        manager = PanelTasksManager(api);
        for (final id in ['a' * 32, 'b' * 32]) {
          final result = await manager.queryTaskSave(id);
          expect(result.taskId, 'a' * 32);
          expect(result.saved, true);
          expect(result.action, id.startsWith('a') ? 'create' : 'edit');
          expect(
            result.reloadStatus,
            id.startsWith('a') ? 'succeeded' : 'failed',
          );
          final recovery = PanelActionRecoveryManager(api, store);
          final row = (await recovery.load()).singleWhere(
            (r) => r.requestId == id,
          );
          expect(
            (await recovery.query(row)).taskSave!.code,
            id.startsWith('a') ? 'saved' : 'reload_failed',
          );
        }
        await expectLater(
          manager.createTask(draft, requestId: 'a' * 32),
          throwsA(isA<PanelApiException>()),
        );
        await expectLater(
          manager.updateTask(
            'a' * 32,
            later,
            expectedUpdatedAt: detail.task['updated_at'] as String,
            requestId: 'b' * 32,
          ),
          throwsA(isA<PanelApiException>()),
        );
        final local = (await SharedPreferences.getInstance()).getString(
          SharedPanelActionStore.storageKey,
        )!;
        for (final secret in [
          'private-name',
          'private.py',
          'later.py',
          'SECRET',
          'private-value',
          'updated_at',
        ]) {
          expect(local, isNot(contains(secret)));
        }
        final evidence =
            jsonDecode(
                  (await http.get(
                    Uri.parse(fixture['evidence_url'] as String),
                  )).body,
                )
                as Map;
        expect(evidence['reloads'], [1, 2]);
        expect(evidence['tasks_removed'], true);
        expect(evidence['receipt_count'], 2);
        expect(evidence['receipt_bytes_unchanged'], true);
        expect(evidence['receipts_without_drafts'], true);
        final mutations = (evidence['requests'] as List)
            .cast<Map>()
            .where(
              (r) => r['method'] != 'GET' && r['path'] != '/api/auth/session',
            )
            .toList();
        expect(mutations, [
          {'method': 'POST', 'path': '/api/tasks'},
          {'method': 'PUT', 'path': '/api/tasks/${'a' * 32}'},
        ]);
      } finally {
        api?.close();
        process.stdin.writeln();
        await process.stdin.close();
        final code = await process.exitCode.timeout(
          const Duration(seconds: 15),
          onTimeout: () {
            process.kill();
            return -1;
          },
        );
        await output.cancel();
        await errors.cancel();
        expect(code, 0, reason: diagnostics.join('\n'));
      }
    },
    skip: backend == null
        ? 'FLS_PAIR_ROOT is required for the exact backend pair'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'exact older FLS capability 404 allows native create and edit without receipt fields',
    () async {
      SharedPreferences.setMockInitialValues({});
      final process = await Process.start('python3', [
        'tool/panel_task_save_fixture.py',
        '--backend',
        legacy!,
        '--revision',
        _legacyRevision,
        '--legacy',
      ]);
      final ready = Completer<Map<String, dynamic>>();
      final diagnostics = <String>[];
      final output = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            if (line.startsWith('{"task_save_ready":')) {
              if (!ready.isCompleted) {
                ready.complete(jsonDecode(line) as Map<String, dynamic>);
              }
            } else {
              diagnostics.add(line);
            }
          });
      final errors = process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(diagnostics.add);
      unawaited(
        process.exitCode.then((code) {
          if (!ready.isCompleted) {
            ready.completeError(
              StateError(
                'Legacy task fixture exited $code: ${diagnostics.join('\n')}',
              ),
            );
          }
        }),
      );
      PanelApiClient? api;
      try {
        final fixture = await ready.future.timeout(const Duration(seconds: 30));
        expect(fixture['revision'], _legacyRevision);
        const store = SharedPanelActionStore();
        api = PanelApiClient(
          baseUrl: fixture['base_url'] as String,
          allowInsecureHttp: true,
          actionStore: store,
        );
        expect(
          (await api.authenticate('task-save-fixture-token')).authenticated,
          true,
        );
        await expectLater(
          api.getJson('/api/task-save/capabilities'),
          throwsA(
            isA<PanelApiException>().having(
              (error) => error.statusCode,
              'HTTP',
              404,
            ),
          ),
        );
        final manager = PanelTasksManager(api);
        final draft = PanelTaskDraft.fromTask({
          'name': 'Legacy task',
          'command': 'python private.py',
          'notify': {'mode': 'none', 'ids': []},
        });
        expect(
          (await manager.createTask(draft, requestId: 'c' * 32))['created'],
          true,
        );
        final detail = await manager.fetchTaskDetail('c' * 32);
        final edited = PanelTaskDraft.fromTask({
          ...detail.task,
          'command': 'python later.py',
        });
        await manager.updateTask(
          'c' * 32,
          edited,
          expectedUpdatedAt: detail.task['updated_at'] as String,
          requestId: 'd' * 32,
        );
        expect(manager.usesTaskSaveReceipts('d' * 32), false);
        expect(await store.load(api.panelId), isEmpty);
        final evidence =
            jsonDecode(
                  (await http.get(
                    Uri.parse(fixture['evidence_url'] as String),
                  )).body,
                )
                as Map;
        expect(evidence['legacy_commands'], ['python later.py']);
        expect(evidence['reloads'], [1, 2]);
        expect(evidence['legacy_protocol'], [
          {'method': 'POST', 'record_result': false, 'request_id': true},
          {'method': 'PUT', 'record_result': false, 'request_id': false},
        ]);
        expect(
          (evidence['requests'] as List).cast<Map>().where(
            (row) => row['path'] == '/api/task-save/capabilities',
          ),
          hasLength(3), // Explicit 404 probe, then one probe per create/edit.
        );
        expect(evidence['receipt_count'], 0);
      } finally {
        api?.close();
        process.stdin.writeln();
        await process.stdin.close();
        final code = await process.exitCode.timeout(
          const Duration(seconds: 15),
          onTimeout: () {
            process.kill();
            return -1;
          },
        );
        await output.cancel();
        await errors.cancel();
        expect(code, 0, reason: diagnostics.join('\n'));
      }
    },
    skip: legacy == null
        ? 'FLS_PAIR_LEGACY_ROOT is required for the actual older backend'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
