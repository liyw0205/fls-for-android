import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/models/panel_backup.dart';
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
const _previous = '6efd7df37d06b95abdd53eca9eb8d1b6e4431511';
const _oldest = 'ec318d8659fad6c9fd75b97e18fe6978c735e8a1';

void main() {
  for (final scenario in ['recorded', 'legacy', 'unsupported']) {
    final legacy = scenario != 'recorded';
    final unsupported = scenario == 'unsupported';
    final revision = unsupported
        ? _oldest
        : legacy
        ? _previous
        : _revision;
    final backend =
        Platform.environment[unsupported
            ? 'FLS_PAIR_LEGACY_ROOT'
            : legacy
            ? 'FLS_PAIR_RESTORE_LEGACY_ROOT'
            : 'FLS_PAIR_ROOT'];
    test(
      '$scenario exact real restore effects and immutable original HTTP',
      () async {
        SharedPreferences.setMockInitialValues({});
        final process = await Process.start('python3', [
          'tool/panel_backup_restore_fixture.py',
          '--backend',
          backend!,
          '--revision',
          revision,
          if (legacy) '--legacy',
          if (unsupported) '--unsupported',
        ]);
        final ready = Completer<Map<String, dynamic>>();
        final diagnostics = <String>[];
        final output = process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              if (line.startsWith('{"restore_ready":')) {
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
                  'Restore fixture exited $code: ${diagnostics.join('\n')}',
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
          PanelApiClient client() => PanelApiClient(
            baseUrl: fixture['base_url'] as String,
            allowInsecureHttp: true,
            actionStore: store,
          );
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

          api = client();
          expect(
            (await api.authenticate(fixture['token'] as String)).authenticated,
            true,
          );
          final manager = PanelBackupManager(api);
          expect(await manager.prepareRestoreAction(), !legacy);
          expect(
            (await manager.fetchCapabilities()).restoreEnabled,
            !unsupported,
          );
          final expected = <String, String>{};
          final modes = unsupported
              ? <String>[]
              : legacy
              ? ['submit', 'resolve', 'committed', 'rolled_back', 'prepared']
              : ['submit', 'resolve', 'prepared', 'committed', 'rolled_back'];
          final cases = [
            for (final mode in modes) (mode, false),
            if (!legacy)
              for (final mode in ['submit', 'resolve', 'prepared'])
                (mode, true),
          ];
          for (var index = 0; index < cases.length; index++) {
            final (mode, fail) = cases[index];
            final target = (index + 1).toRadixString(16).padLeft(32, '0');
            final id = mode == 'submit'
                ? target
                : (index + 101).toRadixString(16).padLeft(32, '0');
            final setup = <String, Object?>{
              'mode': mode,
              'restore_id': target,
              'request_id': id,
              'fail_result': fail,
            };
            final prepared = await command('prepare', setup);
            final preflight = mode == 'submit'
                ? PanelBackupPreflight.fromJson(prepared)
                : null;
            Future<Object> submit() async {
              if (legacy) {
                return switch (mode) {
                  'submit' => manager.createRestore(
                    requestId: target,
                    preflight: preflight!,
                    items: ['scripts'],
                    restoreDependencies: false,
                    confirmDataImpact: false,
                  ),
                  'resolve' => manager.resolveRestore(
                    requestId: target,
                    restored: false,
                  ),
                  _ => manager.recoverRestoreDirectories(target),
                };
              }
              return switch (mode) {
                'submit' => manager.createRestoreRecorded(
                  requestId: id,
                  preflight: preflight!,
                  items: ['scripts'],
                  restoreDependencies: false,
                  confirmDataImpact: false,
                ),
                'resolve' => manager.resolveRestoreRecorded(
                  requestId: id,
                  restoreId: target,
                  restored: false,
                ),
                _ => manager.recoverRestoreDirectoriesRecorded(
                  requestId: id,
                  restoreId: target,
                ),
              };
            }

            if (legacy) {
              if (mode == 'prepared') {
                await expectLater(
                  submit(),
                  throwsA(
                    isA<PanelApiException>().having(
                      (e) => e.statusCode,
                      'statusCode',
                      503,
                    ),
                  ),
                );
              } else {
                await submit();
              }
            } else {
              await expectLater(submit(), throwsA(isA<PanelApiException>()));
              final operation = manager.recovery.find(id);
              expect(operation, isNotNull, reason: '$mode fail_result=$fail');
              if (operation == null) {
                throw StateError('Restore was not dispatched');
              }
              expect(operation.dispatchAttempted, true);
              final original = await manager.restoreOriginalResult(operation);
              expected[id] = fail
                  ? 'interrupted'
                  : switch (mode) {
                      'submit' => 'restore_submitted',
                      'resolve' => 'operator_confirmed_not_applied',
                      'prepared' => 'directories_rolled_back',
                      'committed' => 'directory_cleanup_restored',
                      _ => 'directory_cleanup_not_applied',
                    };
              expect(original.code, expected[id]);
              expect(
                original.status,
                fail
                    ? 'unknown'
                    : mode == 'submit'
                    ? 'accepted'
                    : 'completed',
              );
              if (!fail) manager.recovery.review(operation);
            }
            await command('capture', setup);
          }
          if (!legacy) {
            await command('harden', {});
            api.close();
            api = client();
            expect(
              (await api.authenticate(
                fixture['token'] as String,
              )).authenticated,
              true,
            );
            final recovery = PanelActionRecoveryManager(api, store);
            final rows = await recovery.load();
            expect(rows.length, 8);
            for (final row in rows) {
              expect(row.kind, 'backup_restore');
              expect(row.toJson().length, 5);
              expect(
                (await recovery.query(row)).backupRestore!.code,
                expected[row.requestId],
              );
            }
            final reconstructed = PanelBackupManager(api);
            await expectLater(
              reconstructed.resolveRestoreRecorded(
                requestId: rows
                    .firstWhere(
                      (r) =>
                          expected[r.requestId] ==
                          'operator_confirmed_not_applied',
                    )
                    .requestId,
                restoreId: '0' * 31 + '2',
                restored: false,
              ),
              throwsA(isA<PanelApiException>()),
            );
          } else {
            expect(await store.load(api.panelId), isEmpty);
          }
          final proof =
              jsonDecode(
                    (await control.get(Uri.parse('$origin/evidence'))).body,
                  )
                  as Map<String, dynamic>;
          expect(proof['unchanged'], true);
          final blocked = legacy && !unsupported ? 1 : 0;
          expect((proof['effects'] as Map).length, cases.length - blocked);
          expect(
            (proof['effects'] as Map).values.every((v) => v == true),
            true,
          );
          expect(proof['originals'], legacy ? 0 : 8);
          expect(
            proof['original_before_commit'],
            legacy ? isEmpty : ['0' * 31 + '1', '0' * 31 + '6'],
          );
          expect((proof['preserved'] as Map).length, blocked);
          expect(
            (proof['preserved'] as Map).values.every((v) => v == true),
            true,
          );
          final calls = (proof['calls'] as List).cast<Map<String, dynamic>>();
          final posts = calls.where(
            (r) =>
                r['method'] == 'POST' &&
                (r['path'] as String).contains('/restores'),
          );
          expect(posts.length, cases.length);
          expect(
            posts
                .where(
                  (r) =>
                      r['status'] == 503 && r['code'] == 'panel_storage_busy',
                )
                .length,
            blocked,
          );
          final current = calls.where(
            (r) =>
                r['method'] == 'GET' &&
                (r['path'] as String).contains('/restores/'),
          );
          expect(current, isEmpty);
        } finally {
          api?.close();
          control.close();
          process.kill();
          await process.exitCode.timeout(const Duration(seconds: 10));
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
