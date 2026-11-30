import 'dart:async';

import 'package:fls_for_android/features/panel_backup_original_view.dart';
import 'package:fls_for_android/models/panel_backup_receipt.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationId, requestId;
import 'panel_backup_action_recovery_test.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';

Map<String, Object?> backupCurrentJob([String status = 'succeeded']) => {
  'ok': true,
  'job': {
    'id': requestId,
    'items': ['data'],
    'status': status,
    'active': false,
    'cancel_allowed': false,
    'filename': 'fixture.tar.gz',
    'size_bytes': 1,
    'created_at': '2026-12-01 10:00:00',
    'updated_at': '2026-12-01 10:00:01',
    'error_code': '',
    'cancel_requested': false,
  },
};

Future<void> saveBackupIdentity() async {
  await const SharedPanelActionStore().add(
    PanelActionRecord(
      panelId: 'https://fls.example/panel',
      installationId: installationId,
      kind: 'backup',
      requestId: requestId,
      createdAt: DateTime.utc(2026, 12, 1),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final brightness in Brightness.values) {
    for (final size in [const Size(320, 640), const Size(900, 360)]) {
      for (final action in ['create', 'delete', 'cancel']) {
        testWidgets('$action original/current ${brightness.name} $size', (
          tester,
        ) async {
          await saveBackupIdentity();
          final calls = <http.Request>[];
          final row = backupOriginal(
            action: action,
            jobId: action == 'delete'
                ? null
                : action == 'create'
                ? requestId
                : 'legacy-job_1',
            status: action == 'delete' ? 'completed' : 'accepted',
            code: action == 'delete'
                ? 'deleted'
                : action == 'create'
                ? 'backup_submitted'
                : 'cancel_requested',
          );
          final api = recordedBackupApi((request) async {
            calls.add(request);
            expect(request.method, 'GET');
            if (request.url.path.contains('/action-requests/')) {
              return backupJson({'ok': true, 'receipt': row});
            }
            final current = backupCurrentJob();
            (current['job'] as Map)['id'] = row['job_id'];
            return backupJson(current);
          });
          addTearDown(api.close);
          final key = await mountScriptLayout(
            tester,
            size,
            brightness,
            Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: PanelBackupOriginalView(
                  manager: PanelBackupManager(api),
                  requestId: requestId,
                  initialReceipt: PanelBackupReceipt.fromJson(row, requestId),
                  expectedInstallation: installationId,
                  isCurrent: () => true,
                  onUnauthorized: (_) async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final prefix =
              'backup-original-$action-${brightness.name}-${size.width.toInt()}';
          expect(calls, isEmpty);
          await captureScriptLayout(tester, key, '$prefix-result');
          await tapScriptControl(tester, find.byTooltip('查询原备份结果'));
          await pumpUntil(tester, () => calls.length == 1);
          await tester.pumpAndSettle();
          expect(calls.single.url.path, contains('/action-requests/'));
          if (action != 'delete') {
            await tapScriptControl(tester, find.byTooltip('核对当前备份作业'));
            await pumpUntilFound(tester, find.text('当前作业已完成'));
            await tester.pumpAndSettle();
            await captureScriptLayout(tester, key, '$prefix-current');
            expect(calls.length, 2);
            expect(
              find.text(
                PanelBackupReceipt.fromJson(row, requestId).resultLabel,
              ),
              findsOneWidget,
            );
          } else {
            expect(find.byTooltip('核对当前备份作业'), findsNothing);
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('current lookup failure preserves original result', (
    tester,
  ) async {
    await saveBackupIdentity();
    final api = recordedBackupApi(
      (request) async => backupJson({'ok': false}, 404),
    );
    addTearDown(api.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PanelBackupOriginalView(
            manager: PanelBackupManager(api),
            requestId: requestId,
            initialReceipt: PanelBackupReceipt.fromJson(
              backupOriginal(),
              requestId,
            ),
            isCurrent: () => true,
            onUnauthorized: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('核对当前备份作业'));
    await tester.pumpAndSettle();
    expect(find.text('备份请求已受理'), findsOneWidget);
    expect(find.text('尚未核对'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final status in [200, 401]) {
    for (final change in ['background', 'covered', 'manager']) {
      testWidgets('$change ignores late $status original response', (
        tester,
      ) async {
        await saveBackupIdentity();
        final waiting = Completer<void>();
        var requested = false;
        var unauthorized = 0;
        final api = recordedBackupApi((request) async {
          expect(request.method, 'GET');
          requested = true;
          await waiting.future;
          return backupJson({'ok': true, 'receipt': backupOriginal()}, status);
        });
        addTearDown(api.close);
        final key = GlobalKey<NavigatorState>();
        Widget home(PanelBackupManager manager) => MaterialApp(
          navigatorKey: key,
          home: Scaffold(
            body: PanelBackupOriginalView(
              manager: manager,
              requestId: requestId,
              isCurrent: () => true,
              onUnauthorized: (_) async {
                unauthorized++;
              },
            ),
          ),
        );
        await tester.pumpWidget(home(PanelBackupManager(api)));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('查询原备份结果'));
        await pumpUntil(tester, () => requested);
        if (change == 'background') {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          await tester.pump();
        } else if (change == 'covered') {
          unawaited(
            key.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('覆盖页面')),
              ),
            ),
          );
          await tester.pumpAndSettle();
        } else {
          await tester.pumpWidget(home(PanelBackupManager(api)));
          await tester.pump();
        }
        waiting.complete();
        await tester.pumpAndSettle();
        expect(unauthorized, 0);
        expect(find.text('备份请求已受理'), findsNothing);
        if (change == 'background') {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
}
