import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/models/panel_records.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_log_cleanup_actions.dart';
import 'package:fls_for_android/services/panel_log_cleanup_manager.dart';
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
      'exact ${legacy ? 'old' : 'new'} log HTTP recovery retains original evidence',
      () async {
        SharedPreferences.setMockInitialValues({});
        final process = await Process.start('python3', [
          'tool/panel_log_cleanup_fixture.py',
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
              if (line.startsWith('{"log_ready":')) {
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
                  'Log fixture exited $code: ${diagnostics.join('\n')}',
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
            (await api.authenticate('log-fixture-token')).authenticated,
            true,
          );
          final manager = PanelLogCleanupManager(
            api,
            panelId: api.panelId,
            panelLabel: '隔离日志测试',
            recovery: PanelLogCleanupRecovery(api.panelId),
          );
          if (legacy) {
            expect((await manager.capabilities()).supported, false);
            expect(await manager.actions.prepare('1' * 32), false);
            expect(await store.load(api.panelId), isEmpty);
          } else {
            final rows = (fixture['selection'] as List)
                .cast<Map<String, dynamic>>();
            final ids = <String>[];
            for (final group in ['One', 'Many', 'Unknown']) {
              final preview = group == 'One'
                  ? await manager.preview(
                      files: [PanelLogFile.fromJson(rows.first)],
                    )
                  : await manager.preview(groups: [group]);
              final operation = manager.prepare(preview);
              ids.add(operation.requestId);
              await expectLater(
                manager.submit(operation),
                throwsA(isA<PanelApiException>()),
              );
              expect(operation.usesReceipts, true);
              expect(manager.releaseUnsent(operation), false);
              final receipt = await PanelLogCleanupActions(
                api,
              ).original(operation.requestId);
              expect(
                receipt.status,
                group == 'Unknown' ? 'unknown' : 'completed',
              );
              expect(receipt.counts!['deleted'], group == 'Many' ? 2 : 1);
              expect(operation.result, isNull);
            }
            expect(
              (await control.post(Uri.parse('$origin/mutate'))).statusCode,
              200,
            );
            final saved = (await store.load(
              api.panelId,
            )).firstWhere((r) => r.requestId == ids.last);
            final actions = PanelLogCleanupActions(api);
            expect(
              (await actions.current(
                ids.last,
                expectedInstallation: saved.installationId,
              )).status,
              'unknown',
            );
            final observationId = 'f' * 32;
            await expectLater(
              actions.reconcile(
                ids.last,
                observationId,
                expectedInstallation: saved.installationId,
              ),
              throwsA(isA<PanelApiException>()),
            );
            ids.add(observationId);
            final observation = await PanelLogCleanupActions(
              api,
            ).original(observationId);
            expect(observation.counts, {
              'missing': 1,
              'conflict': 1,
              'unknown': 0,
              'skipped': 0,
            });
            expect((await actions.original(saved.requestId)).status, 'unknown');
            expect(
              (await control.post(Uri.parse('$origin/harden'))).statusCode,
              200,
            );
            final records = await const SharedPanelActionStore().load(
              api.panelId,
            );
            expect(records.length, 4);
            for (final record in records) {
              expect(record.toJson().length, 5);
              final restored = await PanelActionRecoveryManager(
                api,
                store,
              ).query(record);
              expect(restored.logCleanup, isNotNull);
            }
          }
          final proof =
              jsonDecode(
                    (await control.get(Uri.parse('$origin/evidence'))).body,
                  )
                  as Map<String, dynamic>;
          expect(proof['deletions'], legacy ? 0 : 4);
          expect(proof['originals'], legacy ? 0 : 4);
          expect(proof['unchanged'], true);
          if (!legacy) expect(proof['replacement_exists'], true);
          final posts = (proof['calls'] as List).cast<Map>().where(
            (r) =>
                r['method'] == 'POST' &&
                (r['path'] == '/api/logs/cleanup' ||
                    (r['path'] as String).endsWith('/reconcile')),
          );
          expect(posts.length, legacy ? 0 : 4);
          if (!legacy) {
            final prefs = await SharedPreferences.getInstance();
            final raw = prefs.getString(SharedPanelActionStore.storageKey)!;
            for (final secret in [
              'one0.log',
              'unknown',
              'fixture-token',
              'digest',
              'preview_id',
            ]) {
              expect(raw, isNot(contains(secret)));
            }
          }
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
          ? 'Set exact FLS_PAIR_ROOT and FLS_PAIR_LEGACY_ROOT'
          : false,
    );
  }
}
