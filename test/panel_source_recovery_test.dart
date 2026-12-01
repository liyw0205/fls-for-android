import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_source_job.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_maintenance_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_source_jobs_test.dart' show sourceInfo, sourceJob;
import 'panel_test_http.dart';

const sourcePanel = 'https://source.example/prefix';
const sourceSession = PanelSessionCredentials(
  cookie: 'fls_native_session=source-recovery',
  csrfToken: 'source-csrf',
);

Map<String, dynamic> recoveredSourceJob({
  String id = requestId,
  String action = 'update',
  String status = 'unknown',
}) => sourceJob(id: id, action: action, status: status)
  ..['checkpoint'] = {
    'version': 1,
    'status': status == 'unknown' ? 'accepted' : status,
    'error_code': status == 'rejected' ? 'source_interrupted' : '',
  };

http.Response sourceJson(Object? body, [int status = 200]) =>
    utf8Response(jsonEncode(body), status);

PanelApiClient sourceApi(
  Future<http.Response> Function(http.Request) handler, {
  PanelActionStore? store = const SharedPanelActionStore(),
}) => PanelApiClient(
  baseUrl: sourcePanel,
  credentials: sourceSession,
  actionStore: store,
  client: panelMockClient(handler),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'checkpoint requires signed stage consistency and distinguishes old jobs',
    () {
      expect(PanelSourceJob.fromJson(sourceJob()).checkpointStatus, isNull);
      final unknown = PanelSourceJob.fromJson(recoveredSourceJob());
      expect(unknown.status, 'unknown');
      expect(unknown.checkpointStatus, 'accepted');
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (row) => row['checkpoint']['status'] = 'succeeded',
        (row) => row['checkpoint']['status'] = 'running',
        (row) => row['checkpoint']['error_code'] = 'source_interrupted',
        (row) => row['checkpoint']['version'] = true,
        (row) => row['checkpoint']['extra'] = 'private',
        (row) => row['owner_active'] = true,
      ]) {
        final row = recoveredSourceJob();
        mutate(row);
        expect(() => PanelSourceJob.fromJson(row), throwsFormatException);
      }
    },
  );

  for (final action in ['refresh', 'update']) {
    test(
      '$action persists before dispatch and rebuilds only original GET',
      () async {
        const store = SharedPanelActionStore();
        var posts = 0;
        String? id;
        final first = sourceApi((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path.endsWith('/info')) {
            return sourceJson(sourceInfo());
          }
          expect(request.method, 'POST');
          posts++;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          id = body['request_id'] as String;
          final record = (await store.load(sourcePanel)).single;
          expect(record.requestId, id);
          expect(record.kind, 'source_job');
          expect(record.toJson().keys.toSet(), {
            'panel_id',
            'installation_id',
            'kind',
            'request_id',
            'created_at',
          });
          expect(request.headers['x-fls-installation'], installationId);
          expect(request.headers['x-csrf-token'], sourceSession.csrfToken);
          throw http.ClientException(
            'reply lost after server received request',
          );
        });
        final manager = PanelMaintenanceManager(first);
        await manager.fetchInfo();
        final operation = manager.prepare(
          target: action == 'update' ? 'c' * 40 : null,
        );
        await expectLater(
          manager.submit(operation),
          throwsA(isA<PanelApiException>()),
        );
        expect(operation.submitted, isTrue);
        first.close();
        final calls = <String>[];
        final rebuilt = sourceApi((request) async {
          calls.add('${request.method} ${request.url.path}');
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          expect(request.url.path, '/prefix/api/about/native/source-jobs/$id');
          expect(request.headers['x-fls-installation'], installationId);
          return sourceJson({
            'ok': true,
            'job': recoveredSourceJob(id: id!, action: action),
          });
        });
        addTearDown(rebuilt.close);
        final recovery = PanelActionRecoveryManager(rebuilt, store);
        final result = await recovery.query((await recovery.load()).single);
        expect(result.sourceJob!.checkpointStatus, 'accepted');
        expect(result.sourceJob!.status, 'unknown');
        expect(calls, [
          'GET /prefix/api/about/native/installation',
          'GET /prefix/api/about/native/source-jobs/$id',
        ]);
        expect(posts, 1);
        expect((await store.load(sourcePanel)).single.requestId, id);
      },
    );

    for (final failure in ['absent', 'save', 'duplicate', 'identity', 'old']) {
      test('$action $failure blocks POST and retains attempted ID', () async {
        final store = _Store(failure);
        var posts = 0;
        final api = sourceApi((request) async {
          if (request.url.path.endsWith('/info')) {
            return sourceJson(sourceInfo());
          }
          if (request.url.path.endsWith('/installation')) {
            return failure == 'old'
                ? sourceJson({'ok': false}, 404)
                : failure == 'identity'
                ? sourceJson({'ok': false}, 503)
                : installationResponse();
          }
          posts++;
          throw StateError('must not dispatch');
        }, store: failure == 'absent' ? null : store);
        addTearDown(api.close);
        final manager = PanelMaintenanceManager(api);
        await manager.fetchInfo();
        final operation = manager.prepare(
          target: action == 'update' ? 'c' * 40 : null,
        );
        await expectLater(
          manager.submit(operation),
          throwsA(isA<PanelApiException>()),
        );
        expect(operation.submitted, isFalse);
        await expectLater(manager.submit(operation), throwsStateError);
        expect(posts, 0);
      });
    }
  }

  for (final boundary in ['background', 'close', 'page']) {
    test(
      '$boundary during store save prevents dispatch after record persisted',
      () async {
        final store = _Store('wait');
        var current = true, posts = 0;
        final api = sourceApi((request) async {
          if (request.url.path.endsWith('/info')) {
            return sourceJson(sourceInfo());
          }
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          posts++;
          throw StateError('must not dispatch');
        }, store: store);
        addTearDown(api.close);
        final manager = PanelMaintenanceManager(api);
        await manager.fetchInfo();
        final operation = manager.prepare();
        final pending = manager.submit(
          operation,
          beforeDispatch: () {
            if (!current) throw const PanelApiException('page replaced');
          },
        );
        final assertion = expectLater(
          pending,
          throwsA(isA<PanelApiException>()),
        );
        await store.entered.future;
        switch (boundary) {
          case 'background':
            api.setMutationDispatchEnabled(false);
          case 'close':
            api.close();
          case 'page':
            current = false;
        }
        store.release.complete(true);
        await assertion;
        expect(posts, 0);
        expect(operation.submitted, isFalse);
        expect(store.records.single.requestId, operation.requestId);
      },
    );
  }

  for (final status in [401, 403, 404, 503]) {
    test(
      'query $status retains identity without history, info or POST',
      () async {
        const store = SharedPanelActionStore();
        final record = PanelActionRecord(
          panelId: sourcePanel,
          installationId: installationId,
          kind: 'source_job',
          requestId: requestId,
          createdAt: DateTime.utc(2026, 12, 1),
        );
        await store.add(record);
        final api = sourceApi((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          expect(request.url.path.endsWith('/$requestId'), isTrue);
          return sourceJson({'ok': false}, status);
        });
        addTearDown(api.close);
        await expectLater(
          PanelActionRecoveryManager(api, store).query(record),
          throwsA(isA<PanelApiException>()),
        );
        expect((await store.load(sourcePanel)).single.requestId, requestId);
      },
    );
  }
}

class _Store implements PanelActionStore {
  _Store(this.mode);
  final String mode;
  final entered = Completer<void>();
  final release = Completer<bool>();
  final records = <PanelActionRecord>[];
  @override
  Future<bool> add(PanelActionRecord record) async {
    if (mode == 'save') throw StateError('storage unavailable');
    if (mode == 'duplicate') return false;
    records.add(record);
    entered.complete();
    return mode == 'wait' ? release.future : true;
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) async => records;
  @override
  Future<void> remove(PanelActionRecord record) async => records.remove(record);
}
