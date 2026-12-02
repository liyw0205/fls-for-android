import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_script_files_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_script_files_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_script_download_test_support.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: 'e7b6a63c44fafeda5e937fab62534f1efd5333ee',
);
const _legacyRevision = 'ec318d8659fad6c9fd75b97e18fe6978c735e8a1';

void main() {
  for (final legacy in [false, true]) {
    final backend =
        Platform.environment[legacy
            ? 'FLS_PAIR_LEGACY_ROOT'
            : 'FLS_PAIR_DOWNLOAD_ROOT'] ??
        (legacy ? null : Platform.environment['FLS_PAIR_ROOT']);
    testWidgets(
      'exact ${legacy ? "legacy" : "new"} HTTP download from production menu',
      (tester) async {
        final revision = legacy ? _legacyRevision : _revision;
        final diagnostics = <String>[];
        final ready = Completer<Map<String, dynamic>>();
        final process = (await tester.runAsync(
          () => Process.start('python3', [
            'tool/panel_script_download_fixture.py',
            '--backend',
            backend!,
            '--revision',
            revision,
            if (legacy) '--legacy',
          ]),
        ))!;
        final output = process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              if (line.startsWith('{"download_ready":')) {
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
                  'Download fixture exited $code: ${diagnostics.join("\n")}',
                ),
              );
            }
          }),
        );
        PanelApiClient? api;
        try {
          final fixture = (await tester.runAsync(
            () => ready.future.timeout(const Duration(seconds: 30)),
          ))!;
          expect(fixture['revision'], revision);
          var saves = 0;
          await prepareDownloadCache(
            tester,
            save: (path, filename) async {
              saves++;
              expect(filename, fixture['name']);
              final bytes = await File(path).readAsBytes();
              expect(bytes, hasLength(fixture['size'] as int));
              expect(
                bytes.asMap().entries.every(
                  (entry) => entry.value == entry.key % 256,
                ),
                isTrue,
              );
              return true;
            },
          );
          final activeApi = PanelApiClient(
            baseUrl: fixture['base_url'] as String,
            allowInsecureHttp: true,
          );
          api = activeApi;
          await tester.runAsync(() async {
            expect(
              (await activeApi.authenticate(
                'download-fixture-token',
              )).authenticated,
              true,
            );
          });
          await tester.pumpWidget(
            MaterialApp(
              home: PanelScriptFilesView(
                manager: PanelScriptFilesManager(activeApi),
                onUnauthorized: (_) async => fail('Unexpected expiration'),
              ),
            ),
          );
          await pumpUntilFound(tester, find.byTooltip('文件操作'));
          await tapScriptControl(tester, find.byTooltip('文件操作'));
          await tester.pump(const Duration(milliseconds: 350));
          await tapScriptControl(tester, find.text('下载文件'));
          if (legacy) {
            await pumpUntilFound(tester, find.textContaining('升级 FLS'));
            expect(find.text('保存到设备'), findsNothing);
          } else {
            await pumpUntilFound(tester, find.text('下载完成'));
            expect(saves, 0);
            await tapScriptControl(tester, find.text('保存到设备'));
            await pumpUntilFound(tester, find.text('文件已保存'));
          }
          expect(saves, legacy ? 0 : 1);
          final evidence = (await tester.runAsync(
            () async =>
                jsonDecode(
                      (await http.get(
                        Uri.parse(fixture['evidence_url'] as String),
                      )).body,
                    )
                    as Map<String, dynamic>,
          ))!;
          expect(evidence['scripts_unchanged'], true);
          final requests = (evidence['requests'] as List).cast<Map>();
          final downloads = requests
              .where((row) => row['path'] == '/api/scripts/download')
              .toList();
          expect(downloads, hasLength(1));
          expect(downloads.single['method'], 'GET');
          expect(downloads.single['query'], {'path': fixture['name']});
          expect(downloads.single['native_session'], true);
          expect(downloads.single['token_header'], false);
          expect(downloads.single['csrf_header'], false);
          expect(
            requests.where(
              (row) => row['path'].toString().startsWith('/scripts/download'),
            ),
            isEmpty,
          );
          expect(
            requests.where(
              (row) =>
                  row['method'] != 'GET' && row['path'] != '/api/auth/session',
            ),
            isEmpty,
          );
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          api?.close();
          await tester.runAsync(() async {
            process.stdin.writeln();
            await process.stdin.close();
            expect(
              await process.exitCode.timeout(const Duration(seconds: 10)),
              0,
              reason: diagnostics.join('\n'),
            );
            await output.cancel();
            await errors.cancel();
          });
        }
      },
      skip: backend == null,
    );
  }
}
