import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_directory_delete_manager.dart';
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
      'exact ${legacy ? 'legacy' : 'new'} directory HTTP lost replies and immutable originals',
      () async {
        SharedPreferences.setMockInitialValues({});
        final revision = legacy ? _legacyRevision : _revision;
        final process = await Process.start('python3', [
          'tool/panel_directory_delete_fixture.py',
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
              if (line.startsWith('{"directory_ready":')) {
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
                  'Directory fixture exited $code: ${diagnostics.join('\n')}',
                ),
              );
            }
          }),
        );
        PanelApiClient? api;
        try {
          final fixture = await ready.future.timeout(
            const Duration(seconds: 30),
          );
          expect(fixture['revision'], revision);
          const store = SharedPanelActionStore();
          api = PanelApiClient(
            baseUrl: fixture['base_url'] as String,
            allowInsecureHttp: true,
            actionStore: store,
          );
          expect(
            (await api.authenticate('directory-fixture-token')).authenticated,
            true,
          );
          var manager = PanelDirectoryDeleteManager(api);
          if (legacy) {
            await expectLater(
              manager.installation(),
              throwsA(isA<PanelApiException>()),
            );
            expect(await store.load(api.panelId), isEmpty);
          } else {
            final installation = await manager.installation();
            final preview = await manager.preview('partial', installation);
            expect(preview.total, 3);
            expect(preview.references.single.taskId, 'linked');
            await expectLater(
              manager.submit(
                preview,
                requestId: 'a' * 32,
                installationId: installation,
                confirmReferences: true,
              ),
              throwsA(isA<PanelApiException>()),
            );

            // Reconstruct the API using only persisted indices and the saved session.
            final credentials = api.sessionCredentials;
            api.close();
            api = PanelApiClient(
              baseUrl: fixture['base_url'] as String,
              allowInsecureHttp: true,
              actionStore: store,
              credentials: credentials,
            );
            manager = PanelDirectoryDeleteManager(api);
            Future<void> settle(String id) async {
              for (var attempt = 0; attempt < 100; attempt++) {
                if (!(await manager.current(id, installation)).active) return;
                await Future<void>.delayed(const Duration(milliseconds: 20));
              }
              fail('Directory worker did not finish');
            }

            await settle('a' * 32);
            final original = await manager.original('a' * 32, installation);
            expect(original.status, 'partial');
            expect(original.deleted, 1);
            final remaining = await manager.preview(
              'partial',
              installation,
              jobId: 'a' * 32,
            );
            expect(remaining.deleted, 1);
            expect(remaining.total, 3);
            await expectLater(
              manager.submit(
                remaining,
                requestId: 'b' * 32,
                installationId: installation,
                confirmReferences: true,
              ),
              throwsA(isA<PanelApiException>()),
            );
            await settle('a' * 32);
            expect(
              (await manager.original('b' * 32, installation)).status,
              'completed',
            );
            expect(
              (await manager.original('a' * 32, installation)).status,
              'partial',
            );

            final complete = await manager.preview('completed', installation);
            await expectLater(
              manager.submit(
                complete,
                requestId: 'c' * 32,
                installationId: installation,
                confirmReferences: false,
              ),
              throwsA(isA<PanelApiException>()),
            );
            await settle('c' * 32);
            expect(
              (await manager.original('c' * 32, installation)).status,
              'completed',
            );
            expect(
              (await http.post(
                Uri.parse(fixture['recreate_url'] as String),
              )).statusCode,
              200,
            );
            for (final row in await store.load(api.panelId)) {
              final result = await PanelActionRecoveryManager(
                api,
                store,
              ).query(row);
              expect(
                result.directoryDelete!.status,
                row.requestId == 'a' * 32 ? 'partial' : 'completed',
              );
            }
            final raw = (await SharedPreferences.getInstance()).getString(
              SharedPanelActionStore.storageKey,
            )!;
            for (final private in [
              'partial',
              'completed',
              'nested',
              'one.py',
              'revision',
            ]) {
              expect(raw, isNot(contains(private)));
            }
            expect(await store.load(api.panelId), hasLength(3));
          }
          final evidence =
              jsonDecode(
                    (await http.get(
                      Uri.parse(fixture['evidence_url'] as String),
                    )).body,
                  )
                  as Map;
          for (final key in [
            'originals_unchanged',
            'task_bytes_unchanged',
            'unrelated_unchanged',
            'replacement_preserved',
            'receipts_without_drafts',
          ]) {
            expect(evidence[key], true, reason: key);
          }
          expect(evidence['receipt_count'], legacy ? 0 : 3);
          expect(evidence['deleted'], hasLength(legacy ? 0 : 5));
          final posts = (evidence['requests'] as List)
              .cast<Map>()
              .where(
                (row) =>
                    row['method'] == 'POST' &&
                    (row['path'] as String).startsWith(
                      '/api/scripts/directory-delete',
                    ),
              )
              .toList();
          expect(posts, hasLength(legacy ? 0 : 3));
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
          ? 'FLS_PAIR_ROOT / FLS_PAIR_LEGACY_ROOT required'
          : false,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
