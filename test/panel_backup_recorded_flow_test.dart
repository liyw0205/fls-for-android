import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_backup_view.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_original_view_test.dart' show backupCurrentJob;
import 'panel_test_http.dart';

class BackupFlowFixture {
  final calls = <http.Request>[];
  final posts = <Map<String, dynamic>>[];
  Future<void>? storageBarrier;

  Future<http.Response> handle(http.Request request) async {
    calls.add(request);
    final path = request.url.path;
    if (request.method == 'POST') {
      posts.add(jsonDecode(request.body) as Map<String, dynamic>);
      expect(posts.last['record_result'], true);
      return backupJson({'ok': false, 'msg': 'fixture lost response'}, 503);
    }
    if (path.endsWith('/action-capabilities')) {
      await storageBarrier;
      return backupJson(backupActionCapabilities());
    }
    if (path.contains('/action-requests/')) {
      final body = posts.single;
      final id = body['request_id'] as String;
      final action = body.containsKey('items')
          ? 'create'
          : body.containsKey('filename')
          ? 'delete'
          : 'cancel';
      return backupJson({
        'ok': true,
        'receipt': backupOriginal(
          id: id,
          action: action,
          jobId: action == 'delete'
              ? null
              : action == 'create'
              ? id
              : 'legacy-job_1',
          status: action == 'delete' ? 'completed' : 'accepted',
          code: action == 'delete'
              ? 'deleted'
              : action == 'create'
              ? 'backup_submitted'
              : 'cancel_requested',
        ),
      });
    }
    if (path.endsWith('/capabilities')) {
      return backupJson({
        'ok': true,
        'items': ['data', 'scripts'],
        'formats': ['tar.gz'],
        'upload_limit_bytes': 100,
        'extracted_limit_bytes': 100,
        'entry_limit': 100,
      });
    }
    if (path.endsWith('/files')) {
      return backupJson({
        'ok': true,
        'items': [
          {
            'name': 'fixture.tar.gz',
            'version': 'a' * 64,
            'size_bytes': 1,
            'modified_at': 'now',
          },
        ],
        'page': 1,
        'pages': 1,
        'total': 1,
      });
    }
    if (path.endsWith('/jobs')) {
      return backupJson({
        'ok': true,
        'items': [
          {
            ...backupCurrentJob()['job'] as Map,
            'id': 'legacy-job_1',
            'status': 'running',
            'active': true,
            'cancel_allowed': true,
          },
        ],
        'page': 1,
        'pages': 1,
        'total': 1,
      });
    }
    throw StateError('Unexpected backup flow request: ${request.method} $path');
  }
}

Future<void> chooseBackupAction(WidgetTester tester, String action) async {
  if (action == 'create') {
    await tester.tap(find.byTooltip('创建备份'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始备份'));
  } else if (action == 'delete') {
    await tester.tap(find.byTooltip('备份操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
  } else {
    await tester.tap(find.text('作业 · 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('取消备份'));
  }
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in ['create', 'delete', 'cancel']) {
    testWidgets(
      '$action lost reply queries original only and opens native result',
      (tester) async {
        final fixture = BackupFlowFixture();
        final api = recordedBackupApi(fixture.handle);
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelBackupView(
              manager: PanelBackupManager(api),
              onUnauthorized: (_) async {},
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('文件 · 1'));
        await tester.pumpAndSettle();
        final initialReads = fixture.calls.length;
        await chooseBackupAction(tester, action);
        await pumpUntilFound(tester, find.text('备份结果'));
        await tester.pumpAndSettle();
        expect(fixture.posts.length, 1);
        final reads = fixture.calls
            .skip(initialReads)
            .where((call) => call.method == 'GET');
        expect(
          reads
              .where((call) => call.url.path.contains('/action-requests/'))
              .length,
          1,
        );
        expect(
          reads.where(
            (call) =>
                call.url.path.endsWith('/jobs') ||
                call.url.path.contains('/requests/'),
          ),
          isEmpty,
        );
        final saved = await const SharedPanelActionStore().load(api.panelId);
        expect(saved.single.kind, 'backup');
        if (action == 'cancel') {
          expect(saved.single.requestId, isNot('legacy-job_1'));
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final action in ['create', 'delete']) {
    testWidgets('$action consent invalidated while capability is pending', (
      tester,
    ) async {
      final barrier = Completer<void>();
      final fixture = BackupFlowFixture()..storageBarrier = barrier.future;
      final api = recordedBackupApi(fixture.handle);
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelBackupView(
            manager: PanelBackupManager(api),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('文件 · 1'));
      await tester.pumpAndSettle();
      await chooseBackupAction(tester, action);
      await pumpUntil(
        tester,
        () => fixture.calls.any(
          (call) => call.url.path.endsWith('/action-capabilities'),
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      barrier.complete();
      await tester.pumpAndSettle();
      expect(fixture.posts, isEmpty);
      expect(await const SharedPanelActionStore().load(api.panelId), isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
