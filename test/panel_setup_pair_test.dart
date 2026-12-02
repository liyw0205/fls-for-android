import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const _revision = String.fromEnvironment(
  'FLS_PAIR_CANDIDATE_SHA',
  defaultValue: '17311bb4e70aa79345ae3aa209fe9b457c57396a',
);

class _DropSetupResponse extends http.BaseClient {
  final _inner = http.Client();
  bool dropped = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    if (!dropped &&
        request.method == 'POST' &&
        request.url.path.endsWith('/api/auth/setup')) {
      expect(response.statusCode, 200);
      dropped = true;
      await response.stream.drain<void>();
      throw http.ClientException('Dropped accepted setup response');
    }
    return response;
  }

  @override
  void close() => _inner.close();
}

void main() {
  final backend = Platform.environment['FLS_PAIR_ROOT'];
  test(
    'pinned FLS initializes once and lost setup response recovers through native login',
    () async {
      final process = await Process.start('python3', [
        'tool/panel_setup_fixture.py',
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
            if (line.startsWith('{"setup_ready":')) {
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
      Map<String, dynamic>? info;
      try {
        info = await ready.future.timeout(const Duration(seconds: 30));
        final dropping = _DropSetupResponse();
        final api = PanelApiClient(
          baseUrl: info['base_url'] as String,
          allowInsecureHttp: true,
          client: dropping,
        );
        try {
          expect(await api.fetchSetupStatus(), PanelSetupStatus.available);
          expect(api.hasSession, isFalse);
          await expectLater(
            api.initializePanel('setup-original-token', 'setup-original-token'),
            throwsA(isA<PanelApiException>()),
          );
          expect(dropping.dropped, isTrue);
          expect(await api.fetchSetupStatus(), PanelSetupStatus.configured);
          await expectLater(
            api.initializePanel('replacement-token', 'replacement-token'),
            throwsA(isA<PanelApiException>()),
          );
          final login = await api.authenticate('setup-original-token');
          expect(login.authenticated, isTrue);
          expect(
            api.sessionCredentials.cookie,
            startsWith('fls_native_session='),
          );
          await api.getJson('/api/status');
          final evidence =
              jsonDecode(
                    (await http.get(
                      Uri.parse(info['evidence_url'] as String),
                    )).body,
                  )
                  as Map<String, dynamic>;
          expect(evidence['configured'], isTrue);
          final requests = (evidence['requests'] as List)
              .cast<Map<String, dynamic>>();
          expect(
            requests
                .where(
                  (item) =>
                      item['path'] == '/api/auth/setup' &&
                      item['method'] == 'POST',
                )
                .length,
            1,
          );
          expect(
            requests
                .where(
                  (item) =>
                      item['path'] == '/api/auth/session' &&
                      item['method'] == 'POST',
                )
                .length,
            1,
          );
        } finally {
          api.close();
          dropping.close();
        }
      } finally {
        process.stdin.writeln('stop');
        await process.stdin.close();
        final code = await process.exitCode.timeout(
          const Duration(seconds: 20),
          onTimeout: () {
            process.kill();
            return -1;
          },
        );
        await output.cancel();
        await errors.cancel();
        expect(code, 0, reason: diagnostics.join('\n'));
        if (info != null) {
          expect(await Directory(info['base_dir'] as String).exists(), isFalse);
        }
      }
    },
    skip: backend == null
        ? 'FLS_PAIR_ROOT is required for the real HTTP pair'
        : false,
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
