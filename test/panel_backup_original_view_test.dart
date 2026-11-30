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

Future<void> waitForBackupQuery(WidgetTester tester) => pumpUntil(
  tester,
  () => find
      .byType(LinearProgressIndicator, skipOffstage: false)
      .evaluate()
      .isEmpty,
);

void backgroundBackupView(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

Future<void> resumeBackupView(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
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
          await waitForBackupQuery(tester);
          await tester.pumpAndSettle();
          expect(calls.single.url.path, contains('/action-requests/'));
          expect(
            tester
                .widget<IconButton>(
                  find.byWidgetPredicate(
                    (widget) =>
                        widget is IconButton && widget.tooltip == '查询原备份结果',
                  ),
                )
                .onPressed,
            isNotNull,
          );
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
    var reads = 0;
    final api = recordedBackupApi((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/panel/api/backup/native/jobs/$requestId');
      reads++;
      return backupJson({'ok': false}, 404);
    });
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
    await waitForBackupQuery(tester);
    await tester.pumpAndSettle();
    expect(reads, 1);
    expect(find.text('备份请求已受理'), findsOneWidget);
    expect(find.text('尚未核对'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final current in [false, true]) {
    for (final status in [200, 401]) {
      for (final change in ['background', 'covered', 'manager']) {
        testWidgets(
          '$change ignores late $status ${current ? 'current' : 'original'} response',
          (tester) async {
            await saveBackupIdentity();
            final waiting = Completer<void>();
            var reads = 0;
            var unauthorized = 0;
            final api = recordedBackupApi((request) async {
              expect(request.method, 'GET');
              expect(
                request.url.path,
                '/panel/api/backup/native/${current ? 'jobs' : 'action-requests'}/$requestId',
              );
              reads++;
              await waiting.future;
              return backupJson(
                current
                    ? backupCurrentJob()
                    : {'ok': true, 'receipt': backupOriginal()},
                status,
              );
            });
            addTearDown(api.close);
            final key = GlobalKey<NavigatorState>();
            Widget home(PanelBackupManager manager) => MaterialApp(
              navigatorKey: key,
              home: Scaffold(
                body: PanelBackupOriginalView(
                  manager: manager,
                  requestId: requestId,
                  initialReceipt: current
                      ? PanelBackupReceipt.fromJson(backupOriginal(), requestId)
                      : null,
                  isCurrent: () => true,
                  onUnauthorized: (_) async {
                    unauthorized++;
                  },
                ),
              ),
            );
            await tester.pumpWidget(home(PanelBackupManager(api)));
            await tester.pumpAndSettle();
            final query = find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton &&
                  widget.tooltip == (current ? '核对当前备份作业' : '查询原备份结果'),
            );
            await tester.tap(query);
            await pumpUntil(tester, () => reads == 1);
            if (change == 'background') {
              backgroundBackupView(tester);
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
            await waitForBackupQuery(tester);
            await tester.pumpAndSettle();
            expect(unauthorized, 0);
            if (change == 'background') {
              await resumeBackupView(tester);
            } else if (change == 'covered') {
              key.currentState!.pop();
              await tester.pumpAndSettle();
            }
            expect(find.text(current ? '当前作业已完成' : '备份请求已受理'), findsNothing);
            if (current) expect(find.text('备份请求已受理'), findsOneWidget);
            expect(tester.widget<IconButton>(query).onPressed, isNotNull);
            expect(reads, 1);
            await tester.tap(query);
            await pumpUntil(tester, () => reads == 2);
            await waitForBackupQuery(tester);
            await tester.pumpAndSettle();
            expect(unauthorized, status == 401 ? 1 : 0);
            expect(
              find.text(current ? '当前作业已完成' : '备份请求已受理'),
              status == 200 ? findsOneWidget : findsNothing,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}
