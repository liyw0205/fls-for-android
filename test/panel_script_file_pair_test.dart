import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_script_files_manager.dart';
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
      'exact ${legacy ? "legacy" : "new"} file HTTP pair preserves original results with four mutations',
      () async {
        SharedPreferences.setMockInitialValues({});
        final revision = legacy ? _legacyRevision : _revision;
        final process = await Process.start('python3', [
          'tool/panel_script_file_fixture.py',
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
              if (line.startsWith('{"file_ready":')) {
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
                  'File fixture exited $code: ${diagnostics.join('\n')}',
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
          PanelApiClient client() => PanelApiClient(
            baseUrl: fixture['base_url'] as String,
            allowInsecureHttp: true,
            actionStore: store,
          );
          api = client();
          expect(
            (await api.authenticate('file-fixture-token')).authenticated,
            true,
          );
          var manager = PanelScriptFilesManager(api);
          Future<void> submit(Future<void> operation) async {
            if (legacy) {
              await operation;
            } else {
              await expectLater(operation, throwsA(isA<PanelApiException>()));
            }
          }

          await submit(
            manager.createFile(
              path: 'new.py',
              kind: 'file',
              content: 'private-content',
              requestId: 'a' * 32,
            ),
          );
          await submit(
            manager.createFile(
              path: 'new-directory',
              kind: 'directory',
              requestId: 'b' * 32,
            ),
          );
          final snapshot = await manager.fetchFile('private.py');
          await submit(
            manager
                .saveFile(
                  path: 'private.py',
                  content: 'private-content',
                  revision: snapshot.revision,
                  requestId: 'c' * 32,
                )
                .then((_) {}),
          );
          final preview = await manager.previewDelete('private.py');
          await submit(
            manager.deleteFile(
              path: 'private.py',
              revision: preview.revision,
              confirmReferences: false,
              requestId: 'd' * 32,
            ),
          );
          expect(manager.usesFileReceipts('d' * 32), !legacy);
          final credentials = api.sessionCredentials;
          api.close();
          expect(
            (await http.post(
              Uri.parse(fixture['replace_url'] as String),
            )).statusCode,
            200,
          );
          api = PanelApiClient(
            baseUrl: fixture['base_url'] as String,
            allowInsecureHttp: true,
            actionStore: store,
            credentials: credentials,
          );
          manager = PanelScriptFilesManager(api);
          if (!legacy) {
            for (final entry in {
              'a': 'create_file',
              'b': 'create_directory',
              'c': 'edit',
              'd': 'delete',
            }.entries) {
              final id = entry.key * 32;
              final receipt = await manager.queryFileAction(id);
              expect(receipt.action, entry.value);
              expect(receipt.saved, true);
              final record = (await store.load(
                api.panelId,
              )).singleWhere((r) => r.requestId == id);
              expect(
                (await PanelActionRecoveryManager(
                  api,
                  store,
                ).query(record)).scriptFile!.code,
                receipt.code,
              );
            }
            await expectLater(
              manager.createFile(
                path: 'new.py',
                kind: 'file',
                content: 'private-content',
                requestId: 'a' * 32,
              ),
              throwsA(isA<PanelApiException>()),
            );
            final raw = (await SharedPreferences.getInstance()).getString(
              SharedPanelActionStore.storageKey,
            )!;
            for (final secret in [
              'private.py',
              'private-content',
              'new.py',
              'new-directory',
              'revision',
            ]) {
              expect(raw, isNot(contains(secret)));
            }
          }
          expect(await store.load(api.panelId), hasLength(legacy ? 0 : 4));
          final evidence =
              jsonDecode(
                    (await http.get(
                      Uri.parse(fixture['evidence_url'] as String),
                    )).body,
                  )
                  as Map;
          expect(evidence['receipt_count'], legacy ? 0 : 4);
          expect(evidence['receipt_bytes_unchanged'], true);
          expect(evidence['receipts_without_drafts'], true);
          expect(evidence['replaced'], true);
          final writes = (evidence['requests'] as List).cast<Map>().where(
            (r) => r['path'] == '/api/scripts/file' && r['method'] != 'GET',
          );
          expect(writes.toList(), [
            {'method': 'POST', 'path': '/api/scripts/file'},
            {'method': 'POST', 'path': '/api/scripts/file'},
            {'method': 'PUT', 'path': '/api/scripts/file'},
            {'method': 'DELETE', 'path': '/api/scripts/file'},
          ]);
          if (legacy) {
            expect(evidence['legacy_protocol'], [
              for (final method in ['POST', 'POST', 'PUT', 'DELETE'])
                {'method': method, 'record_result': false, 'request_id': false},
            ]);
          } else {
            expect(evidence['mutations'], ['POST', 'POST', 'PUT', 'DELETE']);
          }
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
