import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/models/panel_backup.dart';
import 'package:fls_for_android/services/native_data_sync.dart';
import 'package:fls_for_android/services/operation_cancellation.dart';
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
  for (final (legacy, sync) in [(false, false), (true, false), (false, true)]) {
    final backend =
        Platform.environment[legacy ? 'FLS_PAIR_LEGACY_ROOT' : 'FLS_PAIR_ROOT'];
    test(
      sync
          ? 'exact native data sync capability and lost create acknowledgement'
          : 'exact ${legacy ? 'old' : 'new'} backup original HTTP recovery',
      () async {
        SharedPreferences.setMockInitialValues({});
        final process = await Process.start('python3', [
          'tool/panel_backup_actions_fixture.py',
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
              if (line.startsWith('{"backup_actions_ready":')) {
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
                  'Backup fixture exited $code: ${diagnostics.join('\n')}',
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
          expect(fixture['revision'], legacy ? _legacyRevision : _revision);
          final origin = fixture['origin'] as String;
          const store = SharedPanelActionStore();
          PanelApiClient client() => PanelApiClient(
            baseUrl: fixture['base_url'] as String,
            allowInsecureHttp: true,
            actionStore: store,
          );
          api = client();
          expect(
            (await api.authenticate(
              'backup-action-fixture-token',
            )).authenticated,
            true,
          );
          final manager = PanelBackupManager(api);
          if (sync) {
            final folder = await Directory.systemTemp.createTemp(
              'fls-sync-test-',
            );
            try {
              final operation = NativeDataSync();
              final received = <int>[];
              Future<File> download() => operation.download(
                manager: PanelBackupManager(api!),
                destination: folder,
                cancellation: OperationCancellation(),
                onStatus: (_) {},
                onProgress: (bytes, _) => received.add(bytes),
              );
              final supported =
                  (await manager.fetchCapabilities()).jobFileVersionEnabled;
              if (const bool.hasEnvironment('FLS_PAIR_CANDIDATE_SHA')) {
                expect(supported, true);
              }
              if (supported) {
                await expectLater(
                  download(),
                  throwsA(isA<PanelApiException>()),
                );
                expect(operation.submitted, true);
                final file = await download();
                final unpacked = await Process.run('tar', [
                  '-xOzf',
                  file.path,
                  'data/native-sync.txt',
                ]);
                expect(unpacked.exitCode, 0);
                expect(unpacked.stdout, 'native sync marker');
                expect(received.last, await file.length());
              } else {
                await expectLater(
                  download(),
                  throwsA(isA<NativeDataSyncUnsupported>()),
                );
              }
              final proof =
                  jsonDecode(
                        (await control.get(Uri.parse('$origin/evidence'))).body,
                      )
                      as Map;
              expect(proof['creations'], supported ? 1 : 0);
              final calls = (proof['calls'] as List).cast<Map>();
              expect(
                calls.where(
                  (row) =>
                      row['method'] == 'POST' &&
                      row['path'] == '/api/backup/native/jobs',
                ),
                hasLength(supported ? 1 : 0),
              );
              if (supported) {
                final download = calls.singleWhere(
                  (row) => row['path'].toString().endsWith('/download'),
                );
                expect(download['version'], matches(RegExp(r'^[a-f0-9]{64}$')));
                expect(
                  download['installation'],
                  (await store.load(api.panelId)).single.installationId,
                );
              }
              expect(
                calls.where(
                  (row) =>
                      row['path'] == '/backup' ||
                      row['path'] == '/api/backup/create',
                ),
                isEmpty,
              );
            } finally {
              await folder.delete(recursive: true);
            }
            return;
          }
          if (legacy) {
            expect(await manager.prepareAction('1' * 32), false);
            expect(await store.load(api.panelId), isEmpty);
          } else {
            final selection = (fixture['selection'] as List)
                .map(PanelBackupFile.fromJson)
                .toList();
            for (var index = 1; index <= 4; index++) {
              final id = '$index' * 32;
              await expectLater(switch (index) {
                1 => manager.createRecorded(requestId: id, items: ['scripts']),
                2 => manager.deleteRecorded(requestId: id, file: selection[0]),
                3 => manager.cancelRecorded(
                  requestId: id,
                  jobId: 'legacy-job_1',
                ),
                _ => manager.deleteRecorded(requestId: id, file: selection[1]),
              }, throwsA(isA<PanelApiException>()));
              final operation = manager.recovery.find(id)!;
              expect(operation.dispatchAttempted, true);
              expect(operation.original, isNull);
              final original = await manager.originalResult(operation);
              expect(
                original.status,
                index == 4
                    ? 'unknown'
                    : index == 2
                    ? 'completed'
                    : 'accepted',
              );
            }
            final first = (await store.load(
              api.panelId,
            )).firstWhere((r) => r.requestId == '1' * 32);
            expect(
              (await manager.currentJob(
                '1' * 32,
                expectedInstallation: first.installationId,
              )).status,
              'succeeded',
            );
            expect(
              manager.recovery.find('1' * 32)!.original!.status,
              'accepted',
            );
            api.close();
            api = client();
            expect(
              (await api.authenticate(
                'backup-action-fixture-token',
              )).authenticated,
              true,
            );
            final reconstructed = PanelBackupManager(api);
            expect(reconstructed.recovery.operations, isEmpty);
            expect(
              (await control.post(Uri.parse('$origin/mutate'))).statusCode,
              200,
            );
            expect(
              (await control.post(Uri.parse('$origin/harden'))).statusCode,
              200,
            );
            final recovery = PanelActionRecoveryManager(api, store);
            final rows = await recovery.load();
            expect(rows.length, 4);
            for (final row in rows) {
              expect(row.toJson().length, 5);
              final result = await recovery.query(row);
              expect(
                result.backup!.status,
                row.requestId == '4' * 32
                    ? 'unknown'
                    : row.requestId == '2' * 32
                    ? 'completed'
                    : 'accepted',
              );
            }
            final beforeRepeat = await control.get(
              Uri.parse('$origin/evidence'),
            );
            final proofBefore =
                jsonDecode(beforeRepeat.body) as Map<String, dynamic>;
            final attemptsBefore = (proofBefore['calls'] as List)
                .where(
                  (row) =>
                      row['method'] == 'POST' &&
                      row['path'].toString().contains('/api/backup/'),
                )
                .length;
            await expectLater(
              reconstructed.createRecorded(
                requestId: '1' * 32,
                items: ['scripts'],
              ),
              throwsA(isA<PanelApiException>()),
            );
            final afterRepeat =
                jsonDecode(
                      (await control.get(Uri.parse('$origin/evidence'))).body,
                    )
                    as Map<String, dynamic>;
            expect(
              (afterRepeat['calls'] as List)
                  .where(
                    (row) =>
                        row['method'] == 'POST' &&
                        row['path'].toString().contains('/api/backup/'),
                  )
                  .length,
              attemptsBefore,
            );
          }
          final proof =
              jsonDecode(
                    (await control.get(Uri.parse('$origin/evidence'))).body,
                  )
                  as Map<String, dynamic>;
          expect(proof['unchanged'], true);
          expect(proof['replacements'], true);
          expect(proof['creations'], legacy ? 0 : 1);
          expect(proof['deletions'], legacy ? 0 : 2);
          expect(proof['originals'], legacy ? 0 : 4);
          expect(proof['archive_verified'], !legacy);
          expect(proof['cancellation_signalled'], !legacy);
          expect(
            (proof['calls'] as List)
                .where(
                  (row) =>
                      row['method'] == 'POST' &&
                      row['path'].toString().contains('/api/backup/'),
                )
                .length,
            legacy ? 0 : 4,
          );
        } finally {
          api?.close();
          control.close();
          process.kill();
          await process.exitCode.timeout(const Duration(seconds: 10));
          await output.cancel();
          await errors.cancel();
        }
      },
      skip: backend == null ? 'Exact backend checkout not supplied' : false,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
