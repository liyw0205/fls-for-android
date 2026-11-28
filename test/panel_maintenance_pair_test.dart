import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_maintenance_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const _revision = '54f355602fd63410e4cfbd884301a44048f7462c';

void main() {
  final backend = Platform.environment['FLS_PAIR_ROOT'];
  test(
    'exact FLS native maintenance reads cached source without network or mutations',
    () async {
      final process = await Process.start('python3', [
        'tool/panel_maintenance_fixture.py',
        '--backend',
        backend!,
        '--revision',
        _revision,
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
              StateError('Fixture exited $code: ${diagnostics.join('\n')}'),
            );
          }
        }),
      );
      PanelApiClient? api;
      try {
        final fixture = await ready.future.timeout(const Duration(seconds: 30));
        expect(fixture['revision'], _revision);
        api = PanelApiClient(
          baseUrl: fixture['base_url'] as String,
          allowInsecureHttp: true,
        );
        final manager = PanelMaintenanceManager(api);
        await expectLater(
          manager.fetchInfo(),
          throwsA(
            isA<PanelApiException>().having(
              (error) => error.statusCode,
              'status',
              401,
            ),
          ),
        );
        expect(
          (await api.authenticate('maintenance-fixture-token')).authenticated,
          isTrue,
        );
        final info = await manager.fetchInfo();
        expect(info.sourceStatus, 'ready');
        expect(info.current!.subject, 'Local source 11');
        expect(info.commits, hasLength(10));
        expect(info.startupVersion, 'startup-fixture');
        expect(info.startupVersionCode, 17);
        final reread = await manager.fetchInfo();
        expect(reread.workerId, info.workerId);
        expect(reread.current!.sha, info.current!.sha);
        final evidence =
            jsonDecode(
                  (await http.get(
                    Uri.parse(fixture['evidence_url'] as String),
                  )).body,
                )
                as Map<String, dynamic>;
        expect(evidence['source_unchanged'], isTrue);
        expect(evidence['index_unchanged'], isTrue);
        expect(evidence['head'], info.current!.sha);
        expect((evidence['commands'] as List).toSet(), {'log', 'rev-parse'});
        expect((evidence['commands'] as List), hasLength(8));
        final requests = (evidence['requests'] as List)
            .cast<Map<String, dynamic>>();
        expect(
          requests
              .where((request) => request['method'] == 'POST')
              .map((request) => request['path']),
          ['/api/auth/session'],
        );
        expect(
          requests.where(
            (request) =>
                request['path'] == '/api/about/native/info' &&
                request['method'] == 'GET',
          ),
          hasLength(2),
        );
      } finally {
        api?.close();
        process.stdin.writeln();
        await process.stdin.flush();
        await process.stdin.close();
        try {
          expect(
            await process.exitCode.timeout(const Duration(seconds: 15)),
            0,
            reason: diagnostics.join('\n'),
          );
        } on TimeoutException {
          process.kill();
          await process.exitCode;
          rethrow;
        } finally {
          await output.cancel();
          await errors.cancel();
        }
      }
    },
    skip: backend == null
        ? 'FLS_PAIR_ROOT is required for the exact backend fixture'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
