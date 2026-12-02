import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/models/panel_environment_receipt.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_runtime_deps_manager.dart';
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
      'exact ${legacy ? 'legacy' : 'new'} environment HTTP six actions and original evidence',
      () async {
        SharedPreferences.setMockInitialValues({});
        final process = await Process.start('python3', [
          'tool/panel_environment_fixture.py',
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
              if (line.startsWith('{"environment_ready":')) {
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
                  'Environment fixture exited $code: ${diagnostics.join('\n')}',
                ),
              );
            }
          }),
        );
        final control = http.Client();
        PanelApiClient? api;
        try {
          final fixture = await ready.future.timeout(
            const Duration(seconds: 30),
          );
          expect(fixture['revision'], legacy ? _legacyRevision : _revision);
          final origin = fixture['origin'] as String;
          const store = SharedPanelActionStore();
          api = PanelApiClient(
            baseUrl: fixture['base_url'] as String,
            allowInsecureHttp: true,
            actionStore: store,
          );
          expect(
            (await api.authenticate('environment-fixture-token')).authenticated,
            true,
          );
          final manager = PanelRuntimeDepsManager(api);
          final submissions =
              <({String id, String action, Future<void> Function() submit})>[
                (
                  id: '1' * 32,
                  action: 'install',
                  submit: () async {
                    await manager.installDependency(
                      'install-fixture',
                      requestId: '1' * 32,
                    );
                  },
                ),
                (
                  id: '2' * 32,
                  action: 'uninstall',
                  submit: () async {
                    await manager.uninstallDependency(
                      'uninstall-fixture',
                      requestId: '2' * 32,
                    );
                  },
                ),
                (
                  id: '3' * 32,
                  action: 'runtime',
                  submit: () async {
                    await manager.installRuntime('node', requestId: '3' * 32);
                  },
                ),
                (
                  id: '4' * 32,
                  action: 'confirm_stopped',
                  submit: () async {
                    await manager.confirmRetrySafety(
                      'b' * 32,
                      requestId: '4' * 32,
                    );
                  },
                ),
                (
                  id: '5' * 32,
                  action: 'retry',
                  submit: () async {
                    await manager.retry('b' * 32, '5' * 32);
                  },
                ),
                (
                  id: 'd' * 32,
                  action: 'install',
                  submit: () async {
                    await manager.installDependency(
                      'waiting-fixture',
                      requestId: 'd' * 32,
                    );
                  },
                ),
                (
                  id: 'e' * 32,
                  action: 'cancel',
                  submit: () async {
                    await manager.cancel('d' * 32, 'e' * 32);
                  },
                ),
              ];
          for (final submission in submissions) {
            await expectLater(
              submission.submit(),
              throwsA(isA<PanelApiException>()),
            );
            expect(manager.actions.usesReceipts(submission.id), !legacy);
          }
          Future<PanelEnvironmentReceipt> original(String id) async {
            for (var attempt = 0; attempt < 150; attempt++) {
              final receipt = await PanelRuntimeDepsManager(
                api!,
              ).actions.original(id);
              if (receipt.state == 'recorded') return receipt;
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }
            throw StateError('Environment original did not become recorded');
          }

          final records = await const SharedPanelActionStore().load(
            api.panelId,
          );
          if (legacy) {
            expect(records, isEmpty);
            await expectLater(
              manager.actions.original('1' * 32),
              throwsA(isA<PanelApiException>()),
            );
          } else {
            expect(records, hasLength(7));
            for (final submission in submissions) {
              final receipt = await original(submission.id);
              expect(receipt.action, submission.action);
              expect(receipt.status, switch (submission.id[0]) {
                '2' => 'failed',
                '4' => 'confirmed',
                'e' => 'accepted',
                _ => 'succeeded',
              });
              expect(
                receipt.installId,
                submission.id.startsWith('4')
                    ? 'b' * 32
                    : submission.id.startsWith('e')
                    ? 'd' * 32
                    : submission.id,
              );
            }
            expect(
              (await control.post(Uri.parse('$origin/harden'))).statusCode,
              200,
            );
            for (final submission in submissions) {
              expect((await original(submission.id)).action, submission.action);
            }
          }
          final proof =
              jsonDecode(
                    (await control.get(Uri.parse('$origin/evidence'))).body,
                  )
                  as Map<String, dynamic>;
          expect(proof['launches'], hasLength(5));
          expect(proof['signals'], 1);
          expect(proof['originals'], legacy ? 0 : 7);
          expect(proof['unchanged'], true);
          final calls = (proof['calls'] as List).cast<Map<String, dynamic>>();
          expect(
            calls
                .where(
                  (call) =>
                      call['method'] == 'POST' &&
                      (call['path'] as String).startsWith('/api/deps/'),
                )
                .length,
            6,
          );
          expect(
            calls.where(
              (call) =>
                  (call['path'] as String).contains('install-log') ||
                  (call['path'] as String).contains('install-history') ||
                  (call['path'] as String).endsWith('/packages'),
            ),
            isEmpty,
          );
        } finally {
          api?.close();
          control.close();
          process.kill();
          await process.exitCode.timeout(const Duration(seconds: 10));
          await output.cancel();
          await errors.cancel();
        }
      },
      skip: backend == null
          ? 'requires exact isolated backend checkout'
          : false,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
