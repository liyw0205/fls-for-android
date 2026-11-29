import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_tasks_manager.dart';
import 'package:fls_for_android/services/panel_global_env_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const _revision = '081ac8d3332a0b850127550c0c12d1110599575e';

void main() {
  final backend = Platform.environment['FLS_PAIR_ROOT'];
  test(
    'exact action HTTP pair recovers lost results after reconstruction without repeating mutations',
    () async {
      SharedPreferences.setMockInitialValues({});
      final process = await Process.start('python3', [
        'tool/panel_action_fixture.py',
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
            if (line.startsWith('{"action_ready":')) {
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
                'Action fixture exited $code: ${diagnostics.join('\n')}',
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
          (await api.authenticate('recovery-fixture-token')).authenticated,
          isTrue,
        );
        final tasks = PanelTasksManager(api);
        await expectLater(
          tasks.performAction(
            'pin',
            'task-a',
            pinned: true,
            requestId: 'a' * 32,
          ),
          throwsA(isA<PanelApiException>()),
        );
        final collection = await tasks.saveCollection(
          requestId: 'b' * 32,
          name: 'private-name',
          remark: 'private-draft',
        );
        final details = await tasks.fetchCollectionTasks(
          collection['collection_id'] as String,
        );
        await expectLater(
          tasks.deleteCollection(
            collectionId: details.collection.id,
            expectedMembers: details.memberIds,
            collectionVersion: details.collectionVersion,
            requestId: 'c' * 32,
          ),
          throwsA(isA<PanelApiException>()),
        );
        final config = await tasks.fetchTaskConfig('task-a');
        await expectLater(
          tasks.saveTaskConfig(
            config,
            content: 'private=config-saved\n',
            requestId: 'd' * 32,
          ),
          throwsA(isA<PanelApiException>()),
        );
        final variables = PanelGlobalEnvManager(api);
        final originalEnv = await variables.fetchContent(key: 'PRIVATE_KEY');
        await expectLater(
          variables.mutate({
            'action': 'edit',
            'request_id': 'e' * 32,
            'version': originalEnv.version,
            'original_key': 'PRIVATE_KEY',
            'key': 'PRIVATE_KEY',
            'value': 'private-first',
          }),
          throwsA(isA<PanelApiException>()),
        );
        final laterEnv = await variables.fetchContent(key: 'PRIVATE_KEY');
        await variables.mutate({
          'action': 'edit',
          'request_id': 'f' * 32,
          'version': laterEnv.version,
          'original_key': 'PRIVATE_KEY',
          'key': 'PRIVATE_KEY',
          'value': 'private-later',
        });
        final beforeRecovery = await http.get(
          Uri.parse(fixture['evidence_url'] as String),
        );
        expect(beforeRecovery.statusCode, 200);
        final credentials = api.sessionCredentials;
        api.close();
        api = PanelApiClient(
          baseUrl: fixture['base_url'] as String,
          credentials: credentials,
          allowInsecureHttp: true,
          actionStore: const SharedPanelActionStore(),
        );
        final manager = PanelActionRecoveryManager(
          api,
          const SharedPanelActionStore(),
        );
        final records = await manager.load();
        expect(records, hasLength(6));
        for (final record in records) {
          final result = await manager.query(record);
          expect(result.saved, isTrue);
          expect(result.state, 'recorded');
          if (record.kind == 'global_env') {
            expect(result.action, 'edit');
            expect(result.changedCount, 1);
            expect(result.results, isEmpty);
          } else {
            expect(result.results.single.status, 'succeeded');
          }
        }
        final prefs = await SharedPreferences.getInstance();
        final local = prefs.getString(SharedPanelActionStore.storageKey)!;
        expect(local, isNot(contains('private-')));
        expect(local, isNot(contains('must-not-return')));
        expect(local, isNot(contains('config-saved')));
        expect(local, isNot(contains('recovery.yml')));
        expect(local, isNot(contains('PRIVATE_KEY')));
        expect(local, isNot(contains(originalEnv.version)));
        final evidence =
            jsonDecode(
                  (await http.get(
                    Uri.parse(fixture['evidence_url'] as String),
                  )).body,
                )
                as Map<String, dynamic>;
        expect(evidence['pinned'], isTrue);
        expect(evidence['config_saved'], isTrue);
        expect(evidence['env_saved'], isTrue);
        expect(evidence['env_files_unchanged'], isTrue);
        expect(evidence['receipt_bytes_unchanged'], isTrue);
        final mutations = (evidence['requests'] as List)
            .cast<Map>()
            .where(
              (call) =>
                  call['method'] == 'POST' &&
                  call['path'] != '/api/auth/session',
            )
            .toList();
        expect(mutations.map((call) => call['path']), [
          '/api/task/action/pin/task-a',
          '/api/collection/save',
          '/api/collection/delete/${details.collection.id}',
          '/api/tasks/task-a/config-file',
          '/api/env/mutate',
          '/api/env/mutate',
        ]);
        expect(
          (await manager.load()).map((record) => record.requestId),
          unorderedEquals([
            'a' * 32,
            'b' * 32,
            'c' * 32,
            'd' * 32,
            'e' * 32,
            'f' * 32,
          ]),
        );
      } finally {
        api?.close();
        process.stdin.writeln();
        await process.stdin.flush();
        await process.stdin.close();
        try {
          expect(
            await process.exitCode.timeout(const Duration(seconds: 20)),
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
        ? 'FLS_PAIR_ROOT is required for the exact HTTP pair'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
