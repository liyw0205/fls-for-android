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
const _legacyRevision = 'ec318d8659fad6c9fd75b97e18fe6978c735e8a1';

void main() {
  for (final legacy in [false, true]) {
    final backend =
        Platform.environment[legacy ? 'FLS_PAIR_LEGACY_ROOT' : 'FLS_PAIR_ROOT'];
    test(
      'exact ${legacy ? 'old' : 'new'} preflight HTTP original/current boundaries',
      () async {
        SharedPreferences.setMockInitialValues({});
        final process = await Process.start('python3', [
          'tool/panel_backup_preflight_fixture.py',
          '--backend',
          backend!,
          '--revision',
          legacy ? _legacyRevision : _revision,
          if (legacy) '--legacy',
        ]);
        final ready = Completer<Map<String, dynamic>>();
        final diagnostics = <String>[];
        final output = process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              if (line.startsWith('{"preflight_ready":')) {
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
                  'Preflight fixture exited $code: ${diagnostics.join('\n')}',
                ),
              );
            }
          }),
        );
        final control = http.Client();
        PanelApiClient? api;
        final directory = await Directory.systemTemp.createTemp(
          'fls-preflight-pair-',
        );
        try {
          final fixture = await ready.future.timeout(
            const Duration(seconds: 30),
          );
          expect(fixture['revision'], legacy ? _legacyRevision : _revision);
          final origin = fixture['origin'] as String;
          final file = File('${directory.path}/fixture.zip');
          await file.writeAsBytes((fixture['archive'] as List).cast<int>());
          const store = SharedPanelActionStore();
          PanelApiClient client() => PanelApiClient(
            baseUrl: fixture['base_url'] as String,
            allowInsecureHttp: true,
            actionStore: store,
          );
          api = client();
          expect(
            (await api.authenticate('preflight-fixture-token')).authenticated,
            true,
          );
          final manager = PanelBackupManager(api);
          expect(await manager.preparePreflightAction(), !legacy);
          Future<Object> upload(String id) => legacy
              ? manager.createPreflight(
                  filePath: file.path,
                  filename: 'fixture.zip',
                  requestId: id,
                  maxBytes: 10000,
                  onProgress: (_, _) {},
                )
              : manager.createPreflightRecorded(
                  filePath: file.path,
                  filename: 'fixture.zip',
                  requestId: id,
                  maxBytes: 10000,
                  onProgress: (_, _) {},
                );
          for (final digit in ['1', '2']) {
            final id = digit * 32;
            if (legacy) {
              await upload(id);
            } else {
              await expectLater(upload(id), throwsA(isA<PanelApiException>()));
              expect(manager.recovery.find(id)!.dispatchAttempted, true);
              expect(
                (await manager.preflightOriginalResult(
                  manager.recovery.find(id)!,
                )).status,
                'accepted',
              );
            }
            if (digit == '1') {
              expect(
                (await control.post(
                  Uri.parse('$origin/release'),
                  headers: {'Content-Type': 'application/json'},
                  body: '{"reset":true}',
                )).statusCode,
                200,
              );
              if (legacy) {
                expect((await manager.fetchPreflight(id)).status, 'ready');
              } else {
                final saved = (await store.load(api.panelId)).single;
                expect(
                  (await manager.currentPreflight(
                    id,
                    expectedInstallation: saved.installationId,
                  )).status,
                  'ready',
                );
                expect(
                  manager.recovery.find(id)!.preflightOriginal!.status,
                  'accepted',
                );
              }
              manager.recovery.review(manager.recovery.find(id)!);
            } else {
              expect(
                (await control.get(Uri.parse('$origin/checking'))).statusCode,
                200,
              );
              if (legacy) {
                await manager.cancelPreflight(id);
              } else {
                await expectLater(
                  manager.cancelPreflightRecorded(
                    requestId: '3' * 32,
                    preflightId: id,
                  ),
                  throwsA(isA<PanelApiException>()),
                );
                expect(
                  (await manager.preflightOriginalResult(
                    manager.recovery.find('3' * 32)!,
                  )).status,
                  'accepted',
                );
              }
              expect(
                (await control.post(Uri.parse('$origin/release'))).statusCode,
                200,
              );
            }
          }
          if (!legacy) {
            manager.recovery.review(manager.recovery.find('2' * 32)!);
            await expectLater(
              upload('4' * 32),
              throwsA(isA<PanelApiException>()),
            );
            expect(
              (await manager.preflightOriginalResult(
                manager.recovery.find('4' * 32)!,
              )).status,
              'unknown',
            );
            expect(
              (await control.post(Uri.parse('$origin/harden'))).statusCode,
              200,
            );
            api.close();
            api = client();
            expect(
              (await api.authenticate('preflight-fixture-token')).authenticated,
              true,
            );
            final recovery = PanelActionRecoveryManager(api, store);
            final rows = await recovery.load();
            expect(rows.length, 4);
            for (final row in rows) {
              expect(row.kind, 'backup_preflight');
              expect(row.toJson().length, 5);
              final result = await recovery.query(row);
              expect(
                result.backupPreflight!.status,
                row.requestId == '4' * 32 ? 'unknown' : 'accepted',
              );
            }
            final reconstructed = PanelBackupManager(api);
            await expectLater(
              reconstructed.createPreflightRecorded(
                filePath: file.path,
                filename: 'fixture.zip',
                requestId: '1' * 32,
                maxBytes: 10000,
                onProgress: (_, _) {},
              ),
              throwsA(isA<PanelApiException>()),
            );
            await expectLater(
              reconstructed.cancelPreflightRecorded(
                requestId: '3' * 32,
                preflightId: '2' * 32,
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
          expect(proof['archives_verified'], true);
          expect(proof['cancel_signalled'], true);
          expect(proof['signals'], 1);
          expect(proof['inspections'], legacy ? 2 : 3);
          final posts = (proof['calls'] as List)
              .cast<Map<String, dynamic>>()
              .where(
                (call) =>
                    call['method'] == 'POST' &&
                    (call['path'] as String).contains('/preflights'),
              )
              .toList();
          expect(posts.length, legacy ? 3 : 4);
          expect(proof['originals'], legacy ? 0 : 4);
        } finally {
          api?.close();
          control.close();
          process.kill();
          await process.exitCode.timeout(const Duration(seconds: 10));
          await output.cancel();
          await errors.cancel();
          await directory.delete(recursive: true);
        }
      },
      skip: backend == null
          ? 'Exact FLS checkout is provided by Android CI'
          : false,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
