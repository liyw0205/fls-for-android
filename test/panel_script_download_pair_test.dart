import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_script_files_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_script_files_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';

import 'panel_script_download_test_support.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: 'e7b6a63c44fafeda5e937fab62534f1efd5333ee',
);
const _legacyRevision = 'ec318d8659fad6c9fd75b97e18fe6978c735e8a1';

class _RealHttp extends HttpOverrides {}

class _DownloadPair {
  _DownloadPair(this.process);
  final Process process;
  final diagnostics = <String>[];
  final control = IOClient(_RealHttp().createHttpClient(null));
  final ready = Completer<Map<String, dynamic>>();
  late final StreamSubscription<String> output, errors;
  late final Map<String, dynamic> fixture;

  static Future<_DownloadPair> start(
    String backend,
    String revision,
    bool legacy,
  ) async {
    final pair = _DownloadPair(
      await Process.start('python3', [
        'tool/panel_script_download_fixture.py',
        '--backend',
        backend,
        '--revision',
        revision,
        if (legacy) '--legacy',
      ]),
    );
    pair.output = pair.process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.startsWith('{"download_ready":')) {
            if (!pair.ready.isCompleted) {
              pair.ready.complete(jsonDecode(line) as Map<String, dynamic>);
            }
          } else {
            pair.diagnostics.add(line);
          }
        });
    pair.errors = pair.process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(pair.diagnostics.add);
    unawaited(
      pair.process.exitCode.then((code) {
        if (!pair.ready.isCompleted) {
          pair.ready.completeError(
            StateError(
              'Download fixture exited $code: ${pair.diagnostics.join("\n")}',
            ),
          );
        }
      }),
    );
    try {
      pair.fixture = await pair.ready.future.timeout(
        const Duration(seconds: 30),
      );
      return pair;
    } catch (_) {
      await pair.close();
      rethrow;
    }
  }

  Future<void> close() async {
    control.close();
    process.stdin.writeln();
    await process.stdin.close();
    try {
      expect(
        await process.exitCode.timeout(const Duration(seconds: 10)),
        0,
        reason: diagnostics.join('\n'),
      );
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
      rethrow;
    } finally {
      await output.cancel();
      await errors.cancel();
    }
  }
}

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
        final pair = (await tester.runAsync(
          () => _DownloadPair.start(backend!, revision, legacy),
        ))!;
        final fixture = pair.fixture;
        final transport = IOClient(_RealHttp().createHttpClient(null));
        PanelApiClient? api;
        try {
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
            client: transport,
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
                      (await pair.control.get(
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
          transport.close();
          await tester.runAsync(pair.close);
        }
      },
      skip: backend == null,
    );
  }
}
