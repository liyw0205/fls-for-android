import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
      'exact ${legacy ? 'legacy' : 'new'} rename HTTP preserves seven original outcomes independently',
      () async {
        SharedPreferences.setMockInitialValues({});
        final revision = legacy ? _legacyRevision : _revision;
        final process = await Process.start('python3', [
          'tool/panel_script_rename_fixture.py',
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
              if (line.startsWith('{"rename_ready":')) {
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
                  'Rename fixture exited $code: ${diagnostics.join('\n')}',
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
            (await api.authenticate('rename-fixture-token')).authenticated,
            true,
          );
          var manager = PanelScriptFilesManager(api);
          final names = [
            'resume.py',
            'rollback-dir',
            'reload.py',
            'complete.py',
          ];
          for (var index = 0; index < names.length; index++) {
            final name = names[index];
            final preview = await manager.previewRename(
              path: name,
              newName: 'renamed-$name',
            );
            final future = manager.renameFile(
              path: name,
              newName: 'renamed-$name',
              revision: preview.revision,
              operationId: (index + 10).toRadixString(16) * 32,
              references: preview.references
                  .map(
                    (row) => PanelScriptRenameReferenceUpdate(
                      taskId: row.id,
                      command: row.afterCommand,
                      configPath: row.afterConfigPath,
                    ),
                  )
                  .toList(),
            );
            if (legacy && index == 3) {
              expect((await future).finished, true);
            } else {
              await expectLater(future, throwsA(isA<PanelApiException>()));
            }
          }
          // Rebuild the API and manager with persisted indices and the same session.
          final credentials = api.sessionCredentials;
          api.close();
          api = PanelApiClient(
            baseUrl: fixture['base_url'] as String,
            allowInsecureHttp: true,
            actionStore: store,
            credentials: credentials,
          );
          manager = PanelScriptFilesManager(api);
          if (!legacy) {
            for (var index = 0; index < 4; index++) {
              final receipt = await manager.queryRenameAction(
                (index + 10).toRadixString(16) * 32,
              );
              expect(receipt.action, 'rename');
              expect(receipt.saved, index < 2 ? null : true);
              expect(
                receipt.reloadStatus,
                index < 2
                    ? 'unknown'
                    : index == 2
                    ? 'failed'
                    : 'succeeded',
              );
            }
          }
          for (var index = 0; index < 3; index++) {
            final operationId = (index + 10).toRadixString(16) * 32;
            final operation = await manager.fetchRenameOperation(operationId);
            expect(operation.finished, false);
            final future = manager.recoverRename(
              operationId: operationId,
              action: index == 0
                  ? 'resume'
                  : index == 1
                  ? 'rollback'
                  : legacy
                  ? 'resume'
                  : 'reload',
              requestId: '${index + 1}' * 32,
            );
            if (legacy) {
              expect((await future).finished, true);
            } else {
              await expectLater(future, throwsA(isA<PanelApiException>()));
            }
          }
          expect(
            (await http.post(
              Uri.parse(fixture['replace_url'] as String),
            )).statusCode,
            200,
          );
          if (!legacy) {
            for (var index = 0; index < 4; index++) {
              final receipt = await manager.queryRenameAction(
                (index + 10).toRadixString(16) * 32,
              );
              expect(receipt.action, 'rename');
              expect(receipt.saved, index < 2 ? null : true);
              expect(
                receipt.reloadStatus,
                index < 2
                    ? 'unknown'
                    : index == 2
                    ? 'failed'
                    : 'succeeded',
              );
            }
            for (var index = 0; index < 3; index++) {
              final receipt = await manager.queryRenameAction(
                '${index + 1}' * 32,
              );
              expect(receipt.action, ['resume', 'rollback', 'reload'][index]);
              expect(receipt.saved, true);
              expect(receipt.reloadStatus, 'succeeded');
            }
            // A second attempt with a persisted ID must stop before any POST.
            await expectLater(
              manager.recoverRename(
                operationId: 'a' * 32,
                action: 'resume',
                requestId: '1' * 32,
              ),
              throwsA(isA<PanelApiException>()),
            );
            final raw = (await SharedPreferences.getInstance()).getString(
              SharedPanelActionStore.storageKey,
            )!;
            for (final secret in [
              ...names,
              'private fixture',
              'revision',
              'renamed-',
            ]) {
              expect(raw, isNot(contains(secret)));
            }
          }
          expect(await store.load(api.panelId), hasLength(legacy ? 0 : 7));
          final evidence =
              jsonDecode(
                    (await http.get(
                      Uri.parse(fixture['evidence_url'] as String),
                    )).body,
                  )
                  as Map;
          expect(evidence['receipt_count'], legacy ? 0 : 7);
          expect(evidence['receipt_bytes_unchanged'], true);
          expect(evidence['receipts_without_drafts'], true);
          expect(evidence['replaced'], true);
          expect(evidence['counters'], {
            'moves': 5,
            'task_writes': legacy ? 5 : 4,
            'reloads': 5,
          });
          expect(evidence['bodies'], [
            for (final action in [
              'rename',
              'rename',
              'rename',
              'rename',
              'resume',
              'rollback',
              legacy ? 'resume' : 'reload',
            ])
              {
                'action': action,
                'record_result': !legacy,
                'request_id': !legacy,
              },
          ]);
          final posts = (evidence['requests'] as List).cast<Map>().where(
            (r) => r['method'] == 'POST',
          );
          expect(
            posts.where((r) => r['path'] == '/api/auth/session'),
            hasLength(1),
          );
          expect(
            posts.where((r) => r['path'] != '/api/auth/session').toList(),
            [
              for (var index = 0; index < 4; index++)
                {'method': 'POST', 'path': '/api/scripts/rename'},
              for (final digit in ['a', 'b', 'c'])
                {
                  'method': 'POST',
                  'path': '/api/scripts/rename/${digit * 32}/recovery',
                },
            ],
          );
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
      skip: backend == null,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
