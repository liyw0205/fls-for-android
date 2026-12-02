import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '17311bb4e70aa79345ae3aa209fe9b457c57396a',
);
const _previous = 'a33aa1c971cbec128661f11f662c5d262260bc5b';

void main() {
  for (final legacy in [false, true]) {
    final backend =
        Platform.environment[legacy
            ? 'FLS_PAIR_FOLLOWUP_LEGACY_ROOT'
            : 'FLS_PAIR_ROOT'];
    final revision = legacy ? _previous : _revision;
    test(
      '${legacy ? 'legacy' : 'recorded'} followup exact HTTP preserves direct evidence and actual effects',
      () async {
        SharedPreferences.setMockInitialValues({});
        final process = await Process.start('python3', [
          'tool/panel_backup_followup_fixture.py',
          '--backend',
          backend!,
          '--revision',
          revision,
          if (legacy) '--legacy',
        ]);
        final ready = Completer<Map<String, dynamic>>();
        final diagnostics = <String>[];
        final output = process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              if (line.startsWith('{"followup_ready":')) {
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
                  'Followup fixture exited $code: ${diagnostics.join('\n')}',
                ),
              );
            }
          }),
        );
        final control = http.Client();
        PanelApiClient? api;
        try {
          final fixture = await ready.future.timeout(
            const Duration(seconds: 30),
          );
          expect(fixture['revision'], revision);
          final origin = fixture['origin'] as String;
          const store = SharedPanelActionStore();
          api = PanelApiClient(
            baseUrl: fixture['base_url'] as String,
            allowInsecureHttp: true,
            actionStore: store,
          );
          expect(
            (await api.authenticate(fixture['token'] as String)).authenticated,
            true,
          );
          final manager = PanelBackupManager(api);
          expect(await manager.prepareFollowupAction(), !legacy);

          Future<Map<String, dynamic>> command(
            String path,
            Map<String, Object?> body,
          ) async {
            final response = await control.post(
              Uri.parse('$origin/$path'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(body),
            );
            expect(response.statusCode, 200, reason: response.body);
            return jsonDecode(response.body) as Map<String, dynamic>;
          }

          final modes = [
            'reload_scheduler',
            'install_dependencies',
            'install_dependencies',
            'cleanup_dependencies',
          ];
          final cases = [
            for (var i = 0; i < modes.length; i++)
              (modes[i], i == 2, false, false),
            if (!legacy)
              for (final action in [
                'reload_scheduler',
                'install_dependencies',
                'cleanup_dependencies',
              ])
                (action, false, true, false),
            if (!legacy) ('cleanup_dependencies', false, false, true),
          ];
          final expected = <String, String>{};
          for (var index = 0; index < cases.length; index++) {
            final (action, failedCommand, failResult, peerCleanup) =
                cases[index];
            final id = (index + 101).toRadixString(16).padLeft(32, '0');
            final restoreId = (index + 201).toRadixString(16).padLeft(32, '0');
            final operationId = action == 'cleanup_dependencies'
                ? (index + 301).toRadixString(16).padLeft(32, '0')
                : id;
            await command('prepare', {
              'mode': action,
              'request_id': id,
              'restore_id': restoreId,
              'operation_id': operationId,
              'exit_code': failedCommand ? 7 : 0,
              'fail_result': failResult,
              'peer_cleanup': peerCleanup,
            });
            if (legacy) {
              final current = await switch (action) {
                'reload_scheduler' => manager.reloadScheduler(
                  requestId: restoreId,
                  operationId: operationId,
                ),
                'install_dependencies' => manager.installRestoreDependencies(
                  requestId: restoreId,
                  operationId: operationId,
                ),
                _ => manager.cleanupRestoreDependencies(
                  requestId: restoreId,
                  operationId: operationId,
                ),
              };
              expect(current.requestId, restoreId);
            } else {
              await expectLater(
                manager.restoreFollowupRecorded(
                  requestId: id,
                  restoreId: restoreId,
                  action: action,
                  operationId: operationId,
                ),
                throwsA(isA<PanelApiException>()),
              );
            }
            if (peerCleanup) {
              final accepted = await manager.followupOriginalResult(
                manager.recovery.find(id)!,
              );
              expect(accepted.status, 'accepted');
              expect(accepted.code, 'dependency_cleanup_requested');
            }
            final captured = await command('capture', {});
            final proof = captured['proof'] as Map<String, dynamic>;
            expect(proof['lease_released'], true);
            if (action == 'install_dependencies') {
              expect(proof['state'], failedCommand ? 'failed' : 'succeeded');
              expect(proof['processes'], 1);
              expect(proof['readers_closed'], true);
              expect(proof['workspace_removed'], true);
            } else if (action == 'cleanup_dependencies') {
              expect(proof['state'], peerCleanup ? 'succeeded' : 'unknown');
              expect(proof['workspace_removed'], true);
              expect(proof['cleanup_pending'], false);
              if (peerCleanup) {
                expect(proof['peer_cleanup'], true);
                expect(proof['processes'], 1);
                expect(proof['intent_target'], operationId);
              }
            } else {
              expect(proof['calls'], 1);
            }
            if (!legacy) {
              final operation = manager.recovery.find(id)!;
              final original = await manager.followupOriginalResult(operation);
              expect(original.restoreId, restoreId);
              expect(original.operationId, operationId);
              final code = peerCleanup
                  ? 'dependency_cleanup_requested'
                  : failResult
                  ? 'interrupted'
                  : switch (action) {
                      'reload_scheduler' => 'scheduler_reloaded',
                      'install_dependencies' => 'dependency_submitted',
                      _ => 'dependency_resources_cleaned',
                    };
              expect(original.code, code);
              expected[id] = code;
              if (action == 'install_dependencies' && !failResult) {
                expect(original.status, 'accepted');
              }
              await expectLater(
                manager.restoreFollowupRecorded(
                  requestId: id,
                  restoreId: restoreId,
                  action: action,
                  operationId: operationId,
                ),
                throwsStateError,
              );
            }
          }
          final records = await store.load(api.panelId);
          expect(records.length, legacy ? 0 : cases.length);
          final reconstructed = PanelActionRecoveryManager(api, store);
          for (final record in records) {
            expect(record.kind, 'backup_followup');
            expect(record.toJson().length, 5);
            final result = await reconstructed.query(record);
            expect(result.backupFollowup!.code, expected[record.requestId]);
          }
          final response = await control.get(Uri.parse('$origin/evidence'));
          expect(response.statusCode, 200);
          final proof = jsonDecode(response.body) as Map;
          expect(proof['unchanged'], true);
          expect(proof['originals'], records.length);
          final calls = (proof['calls'] as List).cast<Map<String, dynamic>>();
          final posts = calls.where(
            (r) =>
                r['method'] == 'POST' &&
                (r['path'] as String).contains('/restores/'),
          );
          expect(posts.length, cases.length);
          expect(
            calls.where(
              (r) =>
                  r['method'] == 'GET' &&
                  (r['path'] as String).contains('/restores/'),
            ),
            isEmpty,
          );
        } finally {
          api?.close();
          control.close();
          process.kill();
          await process.exitCode.timeout(const Duration(seconds: 30));
          await output.cancel();
          await errors.cancel();
        }
      },
      skip: backend == null
          ? 'Exact FLS checkouts supplied by Android CI'
          : false,
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}
