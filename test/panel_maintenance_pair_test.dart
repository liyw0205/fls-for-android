import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_maintenance_manager.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '17311bb4e70aa79345ae3aa209fe9b457c57396a',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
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
          actionStore: const SharedPanelActionStore(),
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
        expect(info.instance.managed, isTrue);
        final reread = await manager.fetchInfo();
        expect(reread.workerId, info.workerId);
        expect(reread.instance.instanceId, info.instance.instanceId);
        expect(reread.instance.bootId, info.instance.bootId);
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
        expect(evidence['instance_marker_unchanged'], isTrue);
        expect(evidence['instance']['boot_id'], info.instance.bootId);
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

  test(
    'exact FLS source jobs switch a disposable repository once and only observe the original ID',
    () async {
      final process = await Process.start('python3', [
        'tool/panel_maintenance_fixture.py',
        '--backend',
        backend!,
        '--revision',
        _revision,
        '--source-jobs',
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
        api = PanelApiClient(
          baseUrl: fixture['base_url'] as String,
          allowInsecureHttp: true,
          actionStore: const SharedPanelActionStore(),
        );
        await api.authenticate('maintenance-fixture-token');
        final manager = PanelMaintenanceManager(api);
        final info = await manager.fetchInfo();
        expect(info.canRefreshSource, isTrue);
        expect(info.canUpdateSource, isTrue);
        expect(info.instance.managed, isTrue);
        final operation = manager.prepare(target: fixture['target'] as String);
        var job = await manager.submit(operation);
        final deadline = DateTime.now().add(const Duration(seconds: 30));
        while (job.active && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          job = await manager.query(operation.requestId);
        }
        expect(job.active, isFalse);
        expect(job.status, 'succeeded');
        expect(job.expectedHead, fixture['head']);
        expect(job.after, fixture['target']);
        final updated = await manager.fetchInfo();
        expect(updated.current!.sha, fixture['target']);
        expect(updated.instance.instanceId, info.instance.instanceId);
        expect(updated.instance.bootId, info.instance.bootId);
        expect(
          (await manager.history()).items.single.requestId,
          operation.requestId,
        );
        expect(
          (await manager.log(operation.requestId)).map((event) => event.stage),
          [
            'accepted',
            'checking',
            'fetching',
            'checking',
            'switching',
            'verified',
            'succeeded',
          ],
        );
        Future<Map<String, dynamic>> evidence() async =>
            jsonDecode(
                  (await http.get(
                    Uri.parse(fixture['evidence_url'] as String),
                  )).body,
                )
                as Map<String, dynamic>;
        final before = await evidence();
        await expectLater(manager.submit(operation), throwsStateError);
        for (var index = 0; index < 3; index++) {
          expect(
            (await manager.query(operation.requestId)).status,
            'succeeded',
          );
        }
        final after = await evidence();
        expect(after['instance_marker_unchanged'], isTrue);
        expect(after['source_commands'], before['source_commands']);
        expect(
          (after['source_commands'] as List).where(
            (value) => value == 'checkout',
          ),
          hasLength(1),
        );
        expect(after['source_value'], '10');
        final requests = (after['requests'] as List)
            .cast<Map<String, dynamic>>();
        expect(
          requests.where(
            (row) =>
                row['method'] == 'POST' &&
                row['path'] == '/api/about/native/source-jobs',
          ),
          hasLength(1),
        );
        expect(
          requests.any((row) => (row['path'] as String).startsWith('/about/')),
          isFalse,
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
    skip: backend == null ? 'FLS_PAIR_ROOT is required' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
