import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/models/panel_backup_preflight_receipt.dart';
import 'package:fls_for_android/models/panel_backup_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:fls_for_android/services/panel_backup_preflight_actions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, requestId, installationResponse;
import 'panel_backup_action_recovery_test.dart';
import 'panel_test_http.dart';

const preflightTarget = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

Map<String, Object?> preflightOriginal({
  String id = requestId,
  String action = 'upload',
  String? target,
  String state = 'recorded',
  String status = 'accepted',
  String? code,
}) => {
  'request_id': id,
  'kind': 'backup_preflight',
  'action': action,
  'state': state,
  'status': status,
  'preflight_id': target ?? (action == 'upload' ? id : preflightTarget),
  'code':
      code ?? (action == 'upload' ? 'preflight_submitted' : 'cancel_requested'),
};

Map<String, Object?> preflightCapabilities() => {
  'ok': true,
  'capabilities': <String, Object?>{
    'version': 1,
    'original_results': true,
    'actions': ['upload', 'cancel'],
    'max_records': 4096,
    'max_record_bytes': 16384,
    'automatic_expiry': false,
  },
};

Map<String, Object?> currentPreflightPayload([String status = 'ready']) => {
  'ok': true,
  'preflight': {
    'preflight_id': requestId,
    'status': status,
    'active': status == 'checking',
    'cancel_allowed': status == 'checking',
    'filename': 'private.zip',
    'format': 'zip',
    'archive_size_bytes': 3,
    'archive_sha256': 'c' * 64,
    'items': ['data'],
    'entry_count': 1,
    'expanded_bytes': 3,
    'dependency_files': <String>[],
    'warnings': <String>[],
    'error_code': '',
    'expires_at': 1796000000,
  },
};

Future<File> preflightArchive() async {
  final directory = await Directory.systemTemp.createTemp('fls-preflight-');
  addTearDown(() => directory.delete(recursive: true));
  return File('${directory.path}/private.zip')..writeAsBytesSync([1, 2, 3]);
}

Future<Object> submitPreflight(
  PanelBackupManager manager,
  File file,
  String action,
) => action == 'upload'
    ? manager.createPreflightRecorded(
        filePath: file.path,
        filename: 'private.zip',
        requestId: requestId,
        maxBytes: 100,
        onProgress: (_, _) {},
      )
    : manager.cancelPreflightRecorded(
        requestId: requestId,
        preflightId: preflightTarget,
      );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in ['upload', 'cancel']) {
    test(
      '$action direct response records admission without reading current state',
      () async {
        final file = await preflightArchive();
        var posts = 0;
        final api = recordedBackupApi((request) async {
          if (request.url.path.endsWith('/preflight-action-capabilities')) {
            return backupJson(preflightCapabilities());
          }
          expect(request.method, 'POST');
          posts++;
          return backupJson({
            'ok': true,
            'receipt': preflightOriginal(action: action),
          }, 202);
        });
        addTearDown(api.close);
        final manager = PanelBackupManager(api);
        final result =
            await submitPreflight(manager, file, action)
                as PanelBackupPreflightReceipt;
        expect(result.status, 'accepted');
        expect(
          manager.recovery.find(requestId)!.preflightOriginal,
          same(result),
        );
        expect(manager.recovery.find(requestId)!.canReview, true);
        expect(posts, 1);
      },
    );

    test(
      '$action explicit recorded request cannot bypass missing phone store',
      () async {
        final file = await preflightArchive();
        var calls = 0;
        final api = recordedBackupApi((_) async {
          calls++;
          return backupJson({'ok': false});
        }, store: null);
        addTearDown(api.close);
        final pending = action == 'upload'
            ? api.postMultipartFile(
                '/api/backup/native/preflights',
                filePath: file.path,
                filename: 'private.zip',
                fields: {'preflight_id': requestId, 'record_result': 'true'},
                onProgress: (_, _) {},
              )
            : api.postJson(
                '/api/backup/native/preflights/$preflightTarget/cancel',
                {'request_id': requestId, 'record_result': true},
              );
        await expectLater(pending, throwsA(isA<PanelApiException>()));
        expect(calls, 0);
      },
    );

    test(
      '$action exact DTO refuses cross protocol, invalid target and outcome',
      () {
        final row = preflightOriginal(action: action);
        expect(
          PanelBackupPreflightReceipt.fromJson(row, requestId).action,
          action,
        );
        expect(
          () => PanelBackupReceipt.fromJson(row, requestId),
          throwsFormatException,
        );
        for (final mutation in [
          {'job_id': requestId},
          {'kind': 'backup'},
          {'action': 'create'},
          {'preflight_id': action == 'upload' ? preflightTarget : requestId},
          {'preflight_id': 'legacy-job'},
          {'request_id': preflightTarget},
          {'status': 'succeeded'},
          {'state': 'unknown'},
          {'status': 'completed', 'code': 'ready'},
          {'filename': 'private.zip'},
        ]) {
          expect(
            () => PanelBackupPreflightReceipt.fromJson({
              ...row,
              ...mutation,
            }, requestId),
            throwsFormatException,
            reason: mutation.toString(),
          );
        }
        for (final (state, code) in [
          ('unknown', 'interrupted'),
          ('recorded', 'legacy_result_unavailable'),
        ]) {
          expect(
            PanelBackupPreflightReceipt.fromJson({
              ...row,
              'state': state,
              'status': 'unknown',
              'code': code,
            }, requestId).status,
            'unknown',
          );
        }
        for (final code
            in action == 'upload'
                ? ['busy', 'capacity']
                : ['not_found', 'not_cancellable']) {
          expect(
            PanelBackupPreflightReceipt.fromJson({
              ...row,
              'status': 'rejected',
              'code': code,
            }, requestId).code,
            code,
          );
        }
      },
    );

    test(
      '$action persists only five identities before dispatch and never repeats',
      () async {
        final file = await preflightArchive();
        var posts = 0;
        final api = recordedBackupApi((request) async {
          if (request.url.path.endsWith('/preflight-action-capabilities')) {
            return backupJson(preflightCapabilities());
          }
          if (request.method == 'GET') {
            expect(
              request.url.path,
              '/panel/api/backup/native/preflight-action-requests/$requestId',
            );
            return backupJson({
              'ok': true,
              'receipt': preflightOriginal(action: action),
            });
          }
          posts++;
          final rows = await const SharedPanelActionStore().load(
            'https://fls.example/panel',
          );
          expect(rows.single.kind, 'backup_preflight');
          expect(rows.single.toJson().length, 5);
          expect(request.headers['X-FLS-Installation'], installationId);
          if (action == 'upload') {
            expect(
              request.body,
              contains('name="preflight_id"\r\n\r\n$requestId'),
            );
            expect(request.body, contains('name="record_result"\r\n\r\ntrue'));
            expect(request.body, isNot(contains('name="request_id"')));
            expect(request.body, contains('filename="private.zip"'));
          } else {
            expect(
              request.url.path,
              '/panel/api/backup/native/preflights/$preflightTarget/cancel',
            );
            expect(jsonDecode(request.body), {
              'request_id': requestId,
              'record_result': true,
            });
          }
          throw http.ClientException('response lost after dispatch');
        });
        addTearDown(api.close);
        final manager = PanelBackupManager(api);
        await expectLater(
          submitPreflight(manager, file, action),
          throwsA(isA<PanelApiException>()),
        );
        final operation = manager.recovery.find(requestId)!;
        expect(operation.dispatchAttempted, true);
        expect(manager.releaseUnsent(operation), false);
        final renewed = PanelBackupManager(api, recovery: manager.recovery);
        await expectLater(
          submitPreflight(renewed, file, action),
          throwsA(isA<StateError>()),
        );
        expect(
          (await renewed.queryOperation(operation)),
          isA<PanelBackupPreflightReceipt>(),
        );
        expect(operation.status, 'accepted');
        expect(posts, 1);
        final raw = (await SharedPreferences.getInstance()).getString(
          SharedPanelActionStore.storageKey,
        )!;
        expect(raw, isNot(contains('private.zip')));
        expect(raw, isNot(contains(preflightTarget)));
        expect(raw, isNot(contains('sha256')));
        final reconstructed = PanelActionRecoveryManager(
          api,
          const SharedPanelActionStore(),
        );
        final receipt = await reconstructed.query(
          (await reconstructed.load()).single,
        );
        expect(receipt.backupPreflight!.status, 'accepted');
        expect(receipt.backup, isNull);
        expect(posts, 1);
      },
    );

    for (final mode in [
      'broken-store',
      'pending-store',
      'missing-installation',
    ]) {
      test('$action $mode cannot dispatch', () async {
        final file = await preflightArchive();
        final store = DeferredBackupStore(fail: mode == 'broken-store');
        var posts = 0;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example/panel',
          actionStore: store,
          client: panelMockClient((request) async {
            if (request.method == 'POST') posts++;
            if (request.url.path.endsWith('/installation')) {
              return mode == 'missing-installation'
                  ? backupJson({'ok': false}, 404)
                  : installationResponse();
            }
            return backupJson(preflightCapabilities());
          }),
        );
        addTearDown(api.close);
        final manager = PanelBackupManager(api);
        final pending = submitPreflight(manager, file, action);
        final assertion = expectLater(
          pending,
          throwsA(isA<PanelApiException>()),
        );
        if (mode == 'pending-store') {
          await store.started.future;
          manager.recovery.invalidateObservations();
          store.release.complete();
        }
        await assertion;
        expect(posts, 0);
        expect(manager.recovery.operations, isEmpty);
      });
    }
  }

  for (final status in [401, 403, 503]) {
    test('capability $status is never treated as legacy', () async {
      final api = recordedBackupApi((request) async {
        expect(request.method, 'GET');
        return backupJson({'ok': false}, status);
      });
      addTearDown(api.close);
      await expectLater(
        PanelBackupPreflightActions(api).prepare(),
        throwsA(isA<PanelApiException>()),
      );
    });
  }
  for (final field in [
    'version',
    'original_results',
    'actions',
    'max_records',
    'max_record_bytes',
    'automatic_expiry',
  ]) {
    test('invalid preflight capability $field blocks dispatch', () async {
      final payload = preflightCapabilities();
      (payload['capabilities'] as Map)[field] = null;
      final api = recordedBackupApi((request) async {
        expect(request.method, 'GET');
        return backupJson(payload);
      });
      addTearDown(api.close);
      await expectLater(
        PanelBackupPreflightActions(api).prepare(),
        throwsA(isA<PanelApiException>()),
      );
    });
  }
  test(
    'only a genuine preflight capability 404 selects old protocol',
    () async {
      final api = recordedBackupApi(
        (_) async => backupJson({'ok': false}, 404),
      );
      addTearDown(api.close);
      expect(await PanelBackupPreflightActions(api).prepare(), false);
    },
  );
  test('capability wait invalidation cannot admit or upload', () async {
    final file = await preflightArchive();
    final waiting = Completer<void>();
    final entered = Completer<void>();
    final api = recordedBackupApi((request) async {
      expect(request.method, 'GET');
      entered.complete();
      await waiting.future;
      return backupJson(preflightCapabilities());
    });
    addTearDown(api.close);
    final manager = PanelBackupManager(api);
    final pending = submitPreflight(manager, file, 'upload');
    final assertion = expectLater(pending, throwsA(isA<PanelApiException>()));
    await entered.future;
    manager.recovery.invalidateObservations();
    waiting.complete();
    await assertion;
    expect(manager.recovery.operations, isEmpty);
    expect(await const SharedPanelActionStore().load(api.panelId), isEmpty);
  });
}
