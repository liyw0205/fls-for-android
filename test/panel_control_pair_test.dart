import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_control_manager.dart';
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
  for (final action in ['restart', 'stop']) {
    test(
      'exact FLS $action hands off a real HTTP owner and never replays control',
      () async {
        final process = await Process.start('python3', [
          'tool/panel_control_fixture.py',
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
              if (line.startsWith('{"control_ready":')) {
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
                  'Control fixture exited $code: ${diagnostics.join('\n')}',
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
          expect(fixture['revision'], _revision);
          api = PanelApiClient(
            baseUrl: fixture['base_url'] as String,
            allowInsecureHttp: true,
            requestTimeout: const Duration(seconds: 3),
            actionStore: const SharedPanelActionStore(),
          );
          expect(
            (await api.authenticate('control-fixture-token')).authenticated,
            isTrue,
          );
          final manager = PanelControlManager(api);
          final info = await manager.fetchInfo();
          expect(info.instance.managed, isTrue);
          expect(info.canControlPanel, isTrue);
          final operation = manager.prepare(action);
          await manager.submit(operation);
          expect(operation.submitted, isTrue);
          final saved = (await const SharedPanelActionStore().load(
            api.panelId,
          )).single;
          expect(saved.kind, 'panel_control');
          expect(saved.requestId, operation.requestId);
          await expectLater(manager.submit(operation), throwsStateError);
          final deadline = DateTime.now().add(const Duration(seconds: 25));
          Map<String, dynamic>? finalEvidence;
          while (DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            try {
              await manager.query(operation.requestId);
            } on PanelApiException {
              // A lost connection is deliberately kept unknown. Only query the
              // original request again once the replacement serves HTTP.
            }
            final evidence =
                jsonDecode(
                      (await http.get(
                        Uri.parse(fixture['evidence_url'] as String),
                      )).body,
                    )
                    as Map<String, dynamic>;
            final records = evidence['operations'] as List;
            final hasRecord = records.length == 1;
            final released =
                hasRecord &&
                (records.single as Map)['dispatcher_active'] == false;
            if (released &&
                evidence['original_exit'] == 0 &&
                (action == 'restart'
                    ? operation.result?.status == 'restart_observed'
                    : (records.single as Map)['phase'] == 'owner_released')) {
              finalEvidence = evidence;
              break;
            }
          }
          expect(
            finalEvidence,
            isNotNull,
            reason:
                'No final original request evidence: ${operation.result?.status}',
          );
          final evidence = finalEvidence!;
          expect(evidence['failures'], isEmpty);
          expect(evidence['starts'], action == 'restart' ? 1 : 0);
          final calls = (evidence['requests'] as List)
              .cast<Map<String, dynamic>>();
          expect(
            calls
                .where((call) => call['method'] == 'POST')
                .map((call) => call['path']),
            ['/api/auth/session', '/api/about/native/control-requests'],
          );
          expect(
            calls.where(
              (call) =>
                  (call['path'] as String).contains('/control-requests/') &&
                  call['method'] != 'GET',
            ),
            isEmpty,
          );
          expect(
            (evidence['operations'] as List).single['request_id'],
            operation.requestId,
          );
          if (action == 'restart') {
            final restarted = await manager.fetchInfo();
            expect(restarted.instance.instanceId, info.instance.instanceId);
            expect(restarted.instance.bootId, isNot(info.instance.bootId));
            expect(operation.result!.observedBootId, restarted.instance.bootId);
            expect(
              (await manager.query(operation.requestId)).status,
              'restart_observed',
            );
          } else {
            expect(operation.result?.status, isNot('restart_observed'));
            expect(
              (evidence['operations'] as List).single['status'],
              'dispatched',
            );
          }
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
}
