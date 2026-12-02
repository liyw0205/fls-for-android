import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_notify_manager.dart';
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
    'exact delivery HTTP pair preserves both attempts after history removal without resending',
    () async {
      SharedPreferences.setMockInitialValues({});
      final process = await Process.start('python3', [
        'tool/panel_notify_delivery_fixture.py',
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
            if (line.startsWith('{"delivery_ready":')) {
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
                'Delivery fixture exited $code: ${diagnostics.join('\n')}',
              ),
            );
          }
        }),
      );
      PanelApiClient? api;
      try {
        final fixture = await ready.future.timeout(const Duration(seconds: 30));
        expect(fixture['revision'], _revision);
        const store = SharedPanelActionStore();
        api = PanelApiClient(
          baseUrl: fixture['base_url'] as String,
          allowInsecureHttp: true,
          actionStore: store,
        );
        expect(
          (await api.authenticate('delivery-fixture-token')).authenticated,
          true,
        );
        var manager = PanelNotifyManager(api);
        final channel = await manager.fetch('n');
        await expectLater(
          manager.sendTest(channel, 'a' * 32),
          throwsA(isA<PanelApiException>()),
        );
        final first = await manager.deliveryStatus('a' * 32);
        expect(first.historicalOnly, true);
        expect(first.status, 'unknown');
        expect(first.code, 'timeout');
        final current = await manager.delivery(first.deliveryId);
        await expectLater(
          manager.retryDelivery(
            current,
            channel,
            'b' * 32,
            confirmTruncated: false,
          ),
          throwsA(isA<PanelApiException>()),
        );
        expect((await manager.deliveryStatus('b' * 32)).status, 'succeeded');
        final credentials = api.sessionCredentials;
        api.close();
        expect(
          (await http.post(
            Uri.parse(fixture['remove_url'] as String),
          )).statusCode,
          200,
        );
        api = PanelApiClient(
          baseUrl: fixture['base_url'] as String,
          allowInsecureHttp: true,
          actionStore: store,
          credentials: credentials,
        );
        manager = PanelNotifyManager(api);
        for (final id in ['a' * 32, 'b' * 32]) {
          final result = await manager.deliveryStatus(id);
          expect(result.historicalOnly, true);
          expect(result.deliveryId, first.deliveryId);
          expect(result.attempt, id.startsWith('a') ? 1 : 2);
          expect(result.status, id.startsWith('a') ? 'unknown' : 'succeeded');
          expect(result.code, id.startsWith('a') ? 'timeout' : 'accepted');
          expect(result.currentAttempt, isNull);
          expect(result.active, false);
          final recovery = PanelActionRecoveryManager(api, store);
          final record = (await recovery.load()).singleWhere(
            (record) => record.requestId == id,
          );
          expect(
            (await recovery.query(record)).notifyDelivery!.attempt,
            result.attempt,
          );
        }
        await expectLater(
          manager.sendTest(channel, 'a' * 32),
          throwsA(isA<PanelApiException>()),
        );
        final local = (await SharedPreferences.getInstance()).getString(
          SharedPanelActionStore.storageKey,
        )!;
        for (final secret in [
          'private',
          'secret-body',
          'WEBHOOK_URL',
          'item_id',
          'item_version',
          first.deliveryId,
        ]) {
          expect(local, isNot(contains(secret)));
        }
        final evidence =
            jsonDecode(
                  (await http.get(
                    Uri.parse(fixture['evidence_url'] as String),
                  )).body,
                )
                as Map;
        expect(evidence['sends'], [1, 2]);
        expect(evidence['receipt_count'], 2);
        expect(evidence['history_removed'], true);
        expect(evidence['channels_removed'], true);
        expect(evidence['receipt_bytes_unchanged'], true);
        final mutations = (evidence['requests'] as List).cast<Map>().where(
          (call) =>
              call['method'] == 'POST' && call['path'] != '/api/auth/session',
        );
        expect(mutations.map((call) => call['path']), [
          '/api/notify/deliveries/test',
          '/api/notify/deliveries/${first.deliveryId}/retry',
        ]);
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
    skip: backend == null ? 'FLS_PAIR_ROOT not configured' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
