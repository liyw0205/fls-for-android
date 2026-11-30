import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/models/panel_directory_delete.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_directory_delete_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_test_http.dart';
import 'panel_script_rename_recovery_test.dart' show renameJson;

const deleteJobId = '33333333333333333333333333333333';

Map<String, Object?> deleteReceipt({
  String id = requestId,
  String? jobId,
  String action = 'delete',
  String status = 'unknown',
  int deleted = 0,
  String code = 'interrupted',
}) => {
  'request_id': id,
  'job_id': jobId ?? (action == 'delete' ? id : deleteJobId),
  'action': action,
  'status': status,
  'deleted': deleted,
  'total': 3,
  'code': code,
};

Map<String, Object?> deletePreview({bool remaining = false}) => {
  'path': 'private/tree',
  'revision': 'a' * 64,
  if (remaining) ...{
    'job_id': deleteJobId,
    'deleted': 1,
    'total': 3,
  } else ...{
    'kind': 'directory',
    'total_entries': 3,
    'file_count': 1,
    'directory_count': 2,
    'size_bytes': 10,
  },
  'references': [
    {
      'task_id': 'task-one',
      'task_name': '关联任务',
      'fields': ['command'],
    },
  ],
};

Map<String, Object?> deleteJob({
  String id = deleteJobId,
  String status = 'partial',
  bool active = false,
  int deleted = 1,
  String code = 'attempt_limit',
}) => {
  'job_id': id,
  'request_id': id,
  'path': 'private/tree',
  'status': status,
  'active': active,
  'deleted': deleted,
  'total': 3,
  'code': code,
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'strict original results do not accept current job state or extra data',
    () {
      for (final status in ['completed', 'partial', 'unknown']) {
        final row = deleteReceipt(
          status: status,
          deleted: status == 'completed' ? 3 : 1,
          code: status == 'completed' ? 'deleted' : 'interrupted',
        );
        expect(
          PanelDirectoryDeleteReceipt.fromJson(row, requestId).status,
          status,
        );
        for (final change in <Map<String, Object?>>[
          {'path': 'secret'},
          {'total': 10001},
          {'deleted': -1},
          {'deleted': 4},
          {'job_id': deleteJobId},
          {'request_id': deleteJobId},
          {'action': 'cancel'},
          {'code': 'raw server error'},
          {'status': 'running'},
          {'status': 'completed', 'deleted': 1, 'code': 'deleted'},
          {'status': 'unknown', 'code': 'deleted'},
        ]) {
          expect(
            () => PanelDirectoryDeleteReceipt.fromJson({
              ...row,
              ...change,
            }, requestId),
            throwsFormatException,
          );
        }
      }
    },
  );

  test(
    'preview validates full counts, references, identity and bounded paths',
    () {
      final preview = deletePreview();
      expect(PanelDirectoryDeletePreview.fromJson(preview).total, 3);
      for (final change in <Map<String, Object?>>[
        {'file_count': 3},
        {'directory_count': 0},
        {'size_bytes': 536870913},
        {'path': '../private'},
        {'path': 'a\\b'},
        {'path': 'C:/private'},
        {'revision': 'bad'},
        {'content': 'private'},
        {'references': List.filled(201, (preview['references'] as List).first)},
        {
          'references': [
            (preview['references'] as List).first,
            (preview['references'] as List).first,
          ],
        },
      ]) {
        expect(
          () => PanelDirectoryDeletePreview.fromJson({...preview, ...change}),
          throwsFormatException,
        );
      }
      expect(
        PanelDirectoryDeletePreview.fromJson(
          deletePreview(remaining: true),
          jobId: deleteJobId,
        ).deleted,
        1,
      );
      expect(
        () => PanelDirectoryDeletePreview.fromJson(
          deletePreview(remaining: true),
          jobId: requestId,
        ),
        throwsFormatException,
      );
    },
  );

  test('live checkpoint requires bounded counts and matching job identity', () {
    expect(
      PanelDirectoryDeleteJob.fromJson(deleteJob(), deleteJobId).active,
      false,
    );
    for (final change in <Map<String, Object?>>[
      {'active': 1},
      {'deleted': 4},
      {'job_id': requestId},
      {'path': ''},
      {'status': 'completed', 'code': 'deleted', 'deleted': 2},
      {'status': 'running', 'active': false, 'code': ''},
    ]) {
      expect(
        () => PanelDirectoryDeleteJob.fromJson({
          ...deleteJob(),
          ...change,
        }, deleteJobId),
        throwsFormatException,
      );
    }
  });

  for (final continuation in [false, true]) {
    test(
      '${continuation ? 'continue' : 'delete'} records five fields before one POST',
      () async {
        const store = SharedPanelActionStore();
        var posts = 0;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (request.url.path.endsWith('/capabilities')) {
              return renameJson({'ok': true, 'directory_delete': 1});
            }
            expect(request.method, 'POST');
            posts++;
            final rows = await store.load('https://fls.example');
            expect(rows.single.kind, 'script_directory_delete');
            expect(rows.single.toJson().keys, hasLength(5));
            expect(
              jsonEncode(rows.single.toJson()),
              isNot(contains('private')),
            );
            expect(request.headers['X-FLS-Installation'], installationId);
            final body = jsonDecode(request.body) as Map;
            expect(
              body.keys.toSet(),
              continuation
                  ? {'request_id', 'revision', 'confirm_references'}
                  : {'request_id', 'path', 'revision', 'confirm_references'},
            );
            return renameJson({
              'ok': true,
              'receipt': deleteReceipt(
                action: continuation ? 'continue' : 'delete',
              ),
            }, 202);
          }),
        );
        addTearDown(api.close);
        final manager = PanelDirectoryDeleteManager(api);
        Future<void> submit() async => manager.submit(
          PanelDirectoryDeletePreview.fromJson(
            deletePreview(remaining: continuation),
            jobId: continuation ? deleteJobId : null,
          ),
          requestId: requestId,
          installationId: installationId,
          confirmReferences: true,
        );
        await submit();
        await expectLater(submit(), throwsA(isA<PanelApiException>()));
        expect(posts, 1);
      },
    );
  }

  test(
    'restart queries only original receipt with no live read or replay',
    () async {
      const store = SharedPanelActionStore();
      await store.add(actionRecord(kind: 'script_directory_delete'));
      final paths = <String>[];
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          expect(request.method, 'GET');
          paths.add(request.url.path);
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          return renameJson({
            'ok': true,
            'receipt': deleteReceipt(
              status: 'partial',
              deleted: 1,
              code: 'attempt_limit',
            ),
          });
        }),
      );
      addTearDown(api.close);
      final result = await PanelActionRecoveryManager(
        api,
        store,
      ).query((await store.load(api.panelId)).single);
      expect(result.directoryDelete!.deleted, 1);
      expect(paths, [
        '/api/about/native/installation',
        '/api/scripts/directory-delete/requests/$requestId',
      ]);
    },
  );

  for (final status in [404, 401, 403, 503]) {
    test('capability $status does not submit or create an index', () async {
      const store = SharedPanelActionStore();
      var posts = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.method == 'POST') posts++;
          return renameJson({'ok': false, 'msg': 'unavailable'}, status);
        }),
      );
      addTearDown(api.close);
      await expectLater(
        PanelDirectoryDeleteManager(api).submit(
          PanelDirectoryDeletePreview.fromJson(deletePreview()),
          requestId: requestId,
          installationId: installationId,
          confirmReferences: true,
        ),
        throwsA(isA<PanelApiException>()),
      );
      expect(posts, 0);
      expect(await store.load(api.panelId), isEmpty);
    });
  }

  for (final mode in [
    'index_failure',
    'index_background',
    'view_change',
    'identity_change',
    'no_store',
  ]) {
    test('$mode prevents a delayed directory POST', () async {
      final store = _GuardedStore(
        fail: mode == 'index_failure',
        delay: mode == 'index_background' || mode == 'view_change',
      );
      var posts = 0, current = true;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: mode == 'no_store' ? null : store,
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse(
              mode == 'identity_change' ? 'f' * 32 : installationId,
            );
          }
          if (request.url.path.endsWith('/capabilities')) {
            return renameJson({'ok': true, 'directory_delete': 1});
          }
          posts++;
          return renameJson({'ok': true, 'receipt': deleteReceipt()});
        }),
      );
      addTearDown(api.close);
      final result = expectLater(
        PanelDirectoryDeleteManager(api).submit(
          PanelDirectoryDeletePreview.fromJson(deletePreview()),
          requestId: requestId,
          installationId: installationId,
          confirmReferences: true,
          beforeDispatch: () {
            if (!current) throw const PanelApiException('stale page');
          },
        ),
        throwsA(isA<PanelApiException>()),
      );
      if (store.delay) {
        await store.entered.future;
        if (mode == 'view_change') {
          current = false;
        } else {
          api.setMutationDispatchEnabled(false);
          api.setMutationDispatchEnabled(true);
        }
        store.release.complete();
      }
      await result;
      expect(posts, 0);
      expect(store.rows, hasLength(store.delay ? 1 : 0));
    });
  }
}

class _GuardedStore implements PanelActionStore {
  _GuardedStore({required this.fail, required this.delay});
  final bool fail, delay;
  final entered = Completer<void>(), release = Completer<void>();
  final rows = <PanelActionRecord>[];
  @override
  Future<bool> add(PanelActionRecord record) async {
    if (fail) throw StateError('storage failure');
    rows.add(record);
    if (delay) {
      entered.complete();
      await release.future;
    }
    return true;
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) async => rows;
  @override
  Future<void> remove(PanelActionRecord record) async => rows.remove(record);
}
