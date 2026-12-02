import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/models/panel_script_transfer_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_script_import_manager.dart';
import 'package:fls_for_android/services/panel_script_pull_manager.dart';
import 'package:fls_for_android/services/panel_script_transfer_manager.dart';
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
      'exact ${legacy ? 'legacy' : 'new'} six transfer paths recover originals without replay',
      () async {
        SharedPreferences.setMockInitialValues({});
        final process = await Process.start('python3', [
          'tool/panel_script_transfer_fixture.py',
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
              if (line.startsWith('{"transfer_ready":')) {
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
                  'Transfer fixture exited $code: ${diagnostics.join('\n')}',
                ),
              );
            }
          }),
        );
        final temporary = await Directory.systemTemp.createTemp(
          'transfer-pair-',
        );
        final file = File('${temporary.path}/fixture.py');
        await file.writeAsString('fixture');
        PanelApiClient? api;
        final control = http.Client();
        try {
          final fixture = await ready.future.timeout(
            const Duration(seconds: 30),
          );
          expect(fixture['revision'], legacy ? _legacyRevision : _revision);
          final baseUrl = fixture['base_url'] as String;
          final origin = fixture['origin'] as String;
          Future<void> change(String path) async {
            expect(
              (await control.post(Uri.parse('$origin/$path'))).statusCode,
              200,
            );
          }

          Future<Map<String, dynamic>> evidence() async =>
              jsonDecode(
                    (await control.get(Uri.parse('$origin/evidence'))).body,
                  )
                  as Map<String, dynamic>;
          const store = SharedPanelActionStore();
          api = PanelApiClient(
            baseUrl: baseUrl,
            allowInsecureHttp: true,
            actionStore: store,
          );
          expect(
            (await api.authenticate('transfer-fixture-token')).authenticated,
            true,
          );
          final pull = PanelScriptPullManager(api),
              imports = PanelScriptImportManager(api);
          final originals = <String, PanelScriptTransferReceipt>{};
          Future<PanelScriptTransferReceipt> original(
            String id, {
            bool terminal = false,
          }) async {
            for (var attempt = 0; attempt < 150; attempt++) {
              final result = await PanelScriptTransferManager(
                api!,
              ).original(id);
              if (!terminal || result.state == 'recorded') return result;
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }
            throw StateError('Transfer original did not become terminal');
          }

          for (var index = 0; index < 3; index++) {
            final transport = ['file', 'repo', 'import'][index];
            for (final cancel in [false, true]) {
              final id = '${index * 2 + (cancel ? 2 : 1)}' * 32;
              final prefix = cancel ? 'cancel' : 'complete';
              if (cancel) await change('pause');
              Future<Object?> start() => switch (transport) {
                'file' => pull.submitFile(
                  url: 'https://example.invalid/$prefix.py',
                  path: '$prefix-pull',
                  requestId: id,
                ),
                'repo' => pull.submitRepository(
                  url: 'https://example.invalid/$prefix.git',
                  path: '$prefix-repo-pull',
                  requestId: id,
                ),
                _ => imports.submit(
                  filePath: file.path,
                  filename: 'fixture.py',
                  path: '$prefix-import',
                  requestId: id,
                  onProgress: (_, _) {},
                ),
              };
              await expectLater(
                start(),
                throwsA(
                  isA<PanelApiException>().having(
                    (e) => e.statusCode,
                    'lost reply',
                    503,
                  ),
                ),
              );
              final jobId =
                  ((await evidence())['submitted'] as Map)[id] as String;
              if (!legacy) {
                final currentOriginal = await original(id);
                expect(currentOriginal.jobId, jobId);
                expect(currentOriginal.transport, transport);
                if (cancel) expect(currentOriginal.status, 'unknown');
              }
              if (cancel) {
                final cancelId = String.fromCharCode(97 + index) * 32;
                await expectLater(
                  transport == 'import'
                      ? imports.cancel(jobId, requestId: cancelId)
                      : pull.cancel(
                          jobId,
                          kind: transport,
                          requestId: cancelId,
                        ),
                  throwsA(
                    isA<PanelApiException>().having(
                      (e) => e.statusCode,
                      'lost cancel reply',
                      503,
                    ),
                  ),
                );
                if (!legacy) {
                  final receipt = await original(cancelId);
                  expect(receipt.status, 'accepted');
                  expect((await original(id)).status, 'unknown');
                  originals[cancelId] = receipt;
                }
                await change('release');
              }
              if (legacy) {
                for (var attempt = 0; attempt < 150; attempt++) {
                  final status = transport == 'import'
                      ? (await imports.fetchJob(jobId)).status
                      : (await pull.fetchJob(jobId, kind: transport)).status;
                  if (status == (cancel ? 'cancelled' : 'complete')) break;
                  if (attempt == 149) {
                    fail('Legacy transfer did not finish: $status');
                  }
                  await Future<void>.delayed(const Duration(milliseconds: 50));
                }
                expect(await store.load(api.panelId), isEmpty);
              } else {
                final receipt = await original(id, terminal: true);
                expect(receipt.status, cancel ? 'cancelled' : 'completed');
                originals[id] = receipt;
                await expectLater(start(), throwsA(isA<PanelApiException>()));
              }
            }
          }
          final credentials = api.sessionCredentials;
          api.close();
          api = PanelApiClient(
            baseUrl: baseUrl,
            allowInsecureHttp: true,
            credentials: credentials,
            actionStore: store,
          );
          if (!legacy) {
            expect(
              (await PanelActionRecoveryManager(api, store).load()),
              hasLength(9),
            );
            await change('harden');
            for (final entry in originals.entries) {
              final recovered = await original(entry.key);
              expect(recovered.status, entry.value.status);
              expect(recovered.jobId, entry.value.jobId);
              expect(recovered.code, entry.value.code);
            }
          }
          final result = await evidence();
          expect(result['originals_unchanged'], true);
          expect(result['private_inputs_absent'], true);
          expect(result['unrelated_unchanged'], true);
          expect(result['receipt_count'], legacy ? 0 : 9);
          final requests = result['requests'] as List;
          expect(
            requests.where(
              (r) =>
                  (r as Map)['method'] == 'POST' &&
                  (r['path'] as String).startsWith('/api/scripts/'),
            ),
            hasLength(9),
          );
          expect(
            requests.where(
              (r) => ((r as Map)['path'] as String).endsWith('-history'),
            ),
            isEmpty,
          );
        } finally {
          api?.close();
          control.close();
          process.stdin.writeln('stop');
          await process.stdin.close();
          final code = await process.exitCode.timeout(
            const Duration(seconds: 30),
          );
          await output.cancel();
          await errors.cancel();
          await temporary.delete(recursive: true);
          expect(code, 0, reason: diagnostics.join('\n'));
        }
      },
      skip: backend == null
          ? 'FLS_PAIR_ROOT / FLS_PAIR_LEGACY_ROOT required'
          : false,
    );
  }
}
