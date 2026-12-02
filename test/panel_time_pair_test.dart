import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_time_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '17311bb4e70aa79345ae3aa209fe9b457c57396a',
);

void main() {
  final backend = Platform.environment['FLS_PAIR_ROOT'];
  test(
    'exact time HTTP pair preserves lost submission and applies saved time only once',
    () async {
      SharedPreferences.setMockInitialValues({});
      final process = await Process.start('python3', [
        'tool/panel_time_fixture.py',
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
            if (line.startsWith('{"time_ready":')) {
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
                'Time fixture exited $code: ${diagnostics.join('\n')}',
              ),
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
        expect(
          (await api.authenticate('time-fixture-token')).authenticated,
          isTrue,
        );
        final manager = PanelTimeManager(api);
        expect((await manager.fetchCurrent())!.timezoneOffsetHours, 0);
        expect((await manager.history()).total, 0);
        final original = manager.prepare('utc_offset', offset: 0);
        await expectLater(
          manager.submit(original),
          throwsA(isA<PanelApiException>()),
        );
        expect(original.submitted, isTrue);
        await expectLater(manager.submit(original), throwsStateError);
        for (var attempt = 0; attempt < 60; attempt++) {
          final job = await manager.query(original.requestId);
          if (!job.active) break;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(original.result!.saved, isTrue);
        expect(original.result!.applyStatus, 'failed');
        final current = (await manager.fetchCurrent())!;
        expect(current.revision, original.result!.savedRevision);
        final apply = manager.prepare('apply');
        await manager.submit(apply);
        for (var attempt = 0; attempt < 60; attempt++) {
          final job = await manager.query(apply.requestId);
          if (!job.active) break;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(apply.result!.applyStatus, 'succeeded');
        expect((await manager.history()).total, 2);
        final evidence =
            jsonDecode(
                  (await http.get(
                    Uri.parse(fixture['evidence_url'] as String),
                  )).body,
                )
                as Map<String, dynamic>;
        expect(evidence['counts'], {'samples': 1, 'saves': 1, 'applies': 2});
        expect(evidence['extension_preserved'], isTrue);
        expect(evidence['timezone_offset_hours'], 0);
        final calls = (evidence['requests'] as List)
            .cast<Map<String, dynamic>>();
        expect(
          calls
              .where((call) => call['method'] == 'POST')
              .map((call) => call['path']),
          [
            '/api/auth/session',
            '/api/about/native/time-requests',
            '/api/about/native/time-requests',
          ],
        );
        expect(
          (evidence['jobs'] as List).map((job) => job['request_id']),
          unorderedEquals([original.requestId, apply.requestId]),
        );
      } finally {
        api?.close();
        process.stdin.writeln();
        await process.stdin.flush();
        await process.stdin.close();
        try {
          expect(
            await process.exitCode.timeout(const Duration(seconds: 35)),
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
