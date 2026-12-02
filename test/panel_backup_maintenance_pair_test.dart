import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/models/panel_dependency_maintenance.dart';
import 'package:fls_for_android/models/panel_directory_maintenance.dart';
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
  for (final (legacy, failResult) in [
    (false, false),
    (false, true),
    (true, false),
  ]) {
    final backend =
        Platform.environment[legacy
            ? 'FLS_PAIR_FOLLOWUP_LEGACY_ROOT'
            : 'FLS_PAIR_ROOT'];
    final revision = legacy ? _previous : _revision;
    test(
      'maintenance exact HTTP legacy=$legacy failResult=$failResult',
      () async {
        SharedPreferences.setMockInitialValues({});
        final process = await Process.start('python3', [
          'tool/panel_backup_maintenance_fixture.py',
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
              if (line.startsWith('{"maintenance_ready":')) {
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
                  'Maintenance fixture exited $code: ${diagnostics.join('\n')}',
                ),
              );
            }
          }),
        );
        PanelApiClient? api;
        final control = http.Client();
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
          expect(await manager.maintenanceActions.prepare(), !legacy);
          Future<Map<String, dynamic>> command(
            String name,
            Map<String, Object?> body,
          ) async {
            final response = await control.post(
              Uri.parse('$origin/$name'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(body),
            );
            expect(
              response.statusCode,
              200,
              reason: '${response.body}\n${diagnostics.join('\n')}',
            );
            return jsonDecode(response.body) as Map<String, dynamic>;
          }

          final originals = <String, String>{};
          final modes = [
            'recover_directories',
            'finalize_directories',
            'cleanup_dependencies',
            'acknowledge_archive',
          ];
          for (var index = 0; index < modes.length; index++) {
            final action = modes[index];
            final id = (index + 101).toRadixString(16).padLeft(32, '0');
            final setup = await command('prepare', {
              'request_id': id,
              'mode': action,
              'fail_result': failResult,
            });
            Future<Object> submit() => manager.maintenanceActions.submit(
              requestId: id,
              action: action,
              restoreId: setup['restore_id'] as String?,
              operationId: setup['operation_id'] as String?,
              eventId: setup['event_id'] as String?,
              version: setup['version'] as String?,
            );
            if (legacy) {
              final current = setup['current'];
              if (action == 'recover_directories') {
                expect(
                  (await manager.recoverOrphanDirectory(
                    PanelDirectoryMaintenance.fromJson(current),
                  )).outcome,
                  'not_applied',
                );
              } else if (action == 'finalize_directories') {
                expect(
                  (await manager.finalizeOrphanDirectory(
                    PanelDirectoryMaintenance.fromJson(current),
                  )).state,
                  'finalized',
                );
              } else if (action == 'cleanup_dependencies') {
                await manager.cleanupOrphanDependency(
                  PanelDependencyMaintenance.fromJson(current),
                );
              } else {
                expect(
                  (await manager.acknowledgeRestoreMaintenance(
                    setup['event_id'] as String,
                  )).acknowledged,
                  true,
                );
              }
            } else {
              await expectLater(submit(), throwsA(isA<PanelApiException>()));
            }
            final capture = await command('capture', {});
            final proof = capture['proof'] as Map<String, dynamic>;
            expect(proof['lease_released'], true);
            switch (action) {
              case 'recover_directories':
                expect(proof['state'], 'rolled_back');
                expect(proof['evidence_retained'], true);
                expect(proof['write_gate'], true);
              case 'finalize_directories':
                expect(proof['state'], 'finalized');
                expect(proof['evidence_retained'], true);
                expect(proof['write_gate'], false);
              case 'cleanup_dependencies':
                expect(proof['state'], 'finalized');
                expect(proof['workspace_removed'], true);
                expect(proof['cleanup_calls'], 1);
              default:
                expect(proof['acknowledged'], true);
            }
            if (!legacy) {
              final actions = PanelBackupManager(api).maintenanceActions;
              final original = await actions.original(id);
              final code = failResult
                  ? 'interrupted'
                  : switch (action) {
                      'recover_directories' => 'directories_rolled_back',
                      'finalize_directories' => 'directory_evidence_finalized',
                      'cleanup_dependencies' =>
                        'dependency_maintenance_requested',
                      _ => 'archive_maintenance_acknowledged',
                    };
              expect(original.code, code);
              expect(
                original.status,
                failResult
                    ? 'unknown'
                    : action == 'cleanup_dependencies'
                    ? 'accepted'
                    : 'completed',
              );
              originals[id] = code;
              // A read of current evidence is explicit and never rewrites the original.
              await actions.current(original);
              expect((await actions.original(id)).code, code);
              await expectLater(submit(), throwsA(isA<PanelApiException>()));
            }
          }
          if (!legacy) await command('hide-current', {});
          final saved = await store.load(api.panelId);
          expect(saved.length, legacy ? 0 : 4);
          final recovered = PanelActionRecoveryManager(api, store);
          for (final record in saved) {
            expect(record.kind, 'backup_maintenance');
            expect(record.toJson().length, 5);
            expect(
              (await recovered.query(record)).backupMaintenance!.code,
              originals[record.requestId],
            );
          }
          final response = await control.get(Uri.parse('$origin/evidence'));
          expect(response.statusCode, 200);
          final proof = jsonDecode(response.body) as Map;
          expect(proof['unchanged'], true);
          expect(proof['originals'], legacy ? 0 : 4);
          final calls = (proof['calls'] as List).cast<Map<String, dynamic>>();
          final business = calls.where(
            (r) => (r['path'] as String).contains('/api/backup/native/'),
          );
          expect(
            business.every((r) => r['cookie'] == true && r['token'] == false),
            true,
          );
          final posts = business.where((r) => r['method'] == 'POST');
          expect(posts.length, 4);
          final currentReads = business.where(
            (r) =>
                r['method'] == 'GET' &&
                ((r['path'] as String).contains('/directory-maintenance/') ||
                    (r['path'] as String).contains(
                      '/dependency-maintenance/',
                    ) ||
                    (r['path'] as String).endsWith('/restore-maintenance')),
          );
          expect(currentReads.length, legacy ? 0 : 4);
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
