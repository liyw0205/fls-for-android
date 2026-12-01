import 'dart:async';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_online_task_operation_view.dart';
import 'package:fls_for_android/models/panel_online_task_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_online_scripts_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show requestId;
import 'panel_control_recovery_test.dart' show recoveryControlApi, controlJson;
import 'panel_online_task_test_support.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in taskActions) {
    testWidgets(
      '$action lost response only reads original until current is explicitly opened',
      (tester) async {
        var writes = 0, originals = 0, current = 0;
        final api = recoveryControlApi((request) async {
          final read = taskProtocolRead(request);
          if (read != null) return read;
          if (request.method == 'POST') {
            writes++;
            return controlJson({'ok': false}, 503);
          }
          expect(
            request.url.path,
            '/prefix/api/online-scripts/task-action-requests/$requestId',
          );
          originals++;
          return controlJson({
            'ok': true,
            'receipt': taskResult(action, requestId),
          });
        });
        addTearDown(api.close);
        final manager = PanelOnlineScriptsManager(api);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelOnlineTaskOperationView(
              manager: manager,
              requestId: requestId,
              onUnauthorized: (_) async => fail('Unexpected logout'),
              submit: (check) =>
                  submitManagedTask(manager, action, beforeDispatch: check),
              currentViewBuilder: (_) {
                current++;
                return const Scaffold(body: Text('explicit current task'));
              },
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('原在线任务操作结果仍未知'));
        expect(writes, 1);
        expect(originals, 0);
        expect(current, 0);
        await tapScriptControl(tester, find.text('查询原操作结果'));
        final receipt = PanelOnlineTaskReceipt.fromJson(
          taskResult(action, requestId),
          requestId,
        );
        await pumpUntilFound(tester, find.text(receipt.resultLabel));
        expect(writes, 1);
        expect(originals, 1);
        expect(current, 0);
        await tapScriptControl(tester, find.text('打开当前任务记录'));
        await pumpUntilFound(tester, find.text('explicit current task'));
        expect(current, greaterThan(0));
        expect(writes, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('$action shows verified checkpoint alongside HTTP 503', (
      tester,
    ) async {
      final api = recoveryControlApi(
        (request) async =>
            taskProtocolRead(request) ??
            controlJson({
              'ok': false,
              'receipt': taskResult(action, requestId),
            }, 503),
      );
      addTearDown(api.close);
      final manager = PanelOnlineScriptsManager(api);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelOnlineTaskOperationView(
            manager: manager,
            requestId: requestId,
            onUnauthorized: (_) async {},
            submit: (check) =>
                submitManagedTask(manager, action, beforeDispatch: check),
          ),
        ),
      );
      final receipt = PanelOnlineTaskReceipt.fromJson(
        taskResult(action, requestId),
        requestId,
      );
      await pumpUntilFound(tester, find.text(receipt.resultLabel));
      expect(find.text(receipt.publicationLabel), findsOneWidget);
      expect(find.text(receipt.schedulerLabel), findsOneWidget);
      expect(find.textContaining('HTTP 503'), findsOneWidget);
      expect(find.text('本次操作未提交'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final status in [200, 401, 503]) {
      for (final leave in ['cover', 'background', 'replace']) {
        testWidgets(
          '$action ignores $leave late $status without accepting an old result',
          (tester) async {
            final release = Completer<void>();
            var sent = false, unauthorized = 0;
            final api = recoveryControlApi((request) async {
              final read = taskProtocolRead(request);
              if (read != null) return read;
              sent = true;
              await release.future;
              return controlJson({
                'ok': status == 200,
                'receipt': taskResult(action, requestId),
              }, status);
            });
            addTearDown(api.close);
            final manager = PanelOnlineScriptsManager(api);
            final nav = GlobalKey<NavigatorState>();
            Widget page(PanelOnlineScriptsManager value) => MaterialApp(
              navigatorKey: nav,
              home: PanelOnlineTaskOperationView(
                manager: value,
                requestId: requestId,
                onUnauthorized: (_) async {
                  unauthorized++;
                },
                submit: (check) =>
                    submitManagedTask(value, action, beforeDispatch: check),
              ),
            );
            await tester.pumpWidget(page(manager));
            await pumpUntil(tester, () => sent);
            if (leave == 'cover') {
              unawaited(
                nav.currentState!.push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(body: Text('cover')),
                  ),
                ),
              );
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 350));
            } else if (leave == 'background') {
              tester.binding.handleAppLifecycleStateChanged(
                AppLifecycleState.paused,
              );
              await tester.pump();
            } else {
              final next = PanelOnlineScriptsManager(api);
              await tester.pumpWidget(page(next));
            }
            release.complete();
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
            expect(unauthorized, 0);
            expect(manager.taskReceiptFor(requestId), isNull);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
          },
        );
      }
    }

    for (final brightness in Brightness.values) {
      for (final size in [const Size(320, 640), const Size(900, 360)]) {
        final name =
            'task-original-$action-${brightness.name}-${size.width.toInt()}';
        testWidgets(
          '$name presents publication and scheduler separately with large text',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(() => store.add(taskRecord()));
            final calls = <String>[];
            final api = recoveryControlApi((request) async {
              expect(request.method, 'GET');
              calls.add(request.url.path);
              return taskProtocolRead(request) ??
                  controlJson({
                    'ok': true,
                    'receipt': taskResult(action, requestId),
                  });
            });
            addTearDown(api.close);
            final key = await mountScriptLayout(
              tester,
              size,
              brightness,
              PanelActionRecoveryView(
                manager: PanelActionRecoveryManager(api, store),
                onUnauthorized: (_) async => fail('Unexpected logout'),
              ),
            );
            await pumpUntilFound(tester, find.text('在线任务导入与同步'));
            expect(calls, isEmpty);
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            final receipt = PanelOnlineTaskReceipt.fromJson(
              taskResult(action, requestId),
              requestId,
            );
            await pumpUntilFound(tester, find.text(receipt.resultLabel));
            expect(find.text(receipt.actionLabel), findsOneWidget);
            expect(find.text(receipt.publicationLabel), findsOneWidget);
            expect(find.text(receipt.schedulerLabel), findsOneWidget);
            expect(find.text('原操作已保存'), findsNothing);
            expect(calls, [
              '/prefix/api/about/native/installation',
              '/prefix/api/online-scripts/task-action-requests/$requestId',
            ]);
            await revealScriptControl(tester, find.text(receipt.explanation));
            await captureScriptLayout(tester, key, name);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }
}
