import 'dart:async';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_control_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_control_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationResponse, requestId;
import 'panel_control_recovery_test.dart';
import 'panel_control_test.dart' show controlInfo, controlReceipt;
import 'panel_backup_original_view_test.dart'
    show backgroundBackupView, resumeBackupView;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final boundary in ['replace', 'background', 'cover', 'dispose']) {
    testWidgets('control page $boundary while persisting never sends POST', (
      tester,
    ) async {
      final store = _PageStore();
      var posts = 0;
      final api = recoveryControlApi((request) async {
        if (request.url.path.endsWith('/installation')) {
          return installationResponse();
        }
        if (request.method == 'POST') posts++;
        return controlJson(controlInfo());
      }, store: store);
      addTearDown(api.close);
      final second = recoveryControlApi(
        (_) async => controlJson(controlInfo()),
      );
      addTearDown(second.close);
      final manager = PanelControlManager(api);
      final navigator = GlobalKey<NavigatorState>();
      Widget page(PanelControlManager value) => MaterialApp(
        navigatorKey: navigator,
        home: PanelControlView(
          manager: value,
          onUnauthorized: (_) async => fail('unexpected unauthorized'),
        ),
      );
      await tester.pumpWidget(page(manager));
      await pumpUntilFound(tester, find.text('重启面板'));
      await tester.tap(find.text('重启面板'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认重启'));
      await pumpUntil(tester, () => store.entered.isCompleted);
      final operation = manager.recovery.operations.single;
      expect(operation.submitted, isFalse);
      switch (boundary) {
        case 'replace':
          await tester.pumpWidget(page(PanelControlManager(second)));
        case 'background':
          backgroundBackupView(tester);
          await tester.pump();
        case 'cover':
          unawaited(
            navigator.currentState!.push<void>(
              MaterialPageRoute(
                builder: (_) => const Scaffold(body: Text('covered')),
              ),
            ),
          );
          await tester.pumpAndSettle();
        case 'dispose':
          await tester.pumpWidget(const SizedBox.shrink());
      }
      store.release.complete();
      if (boundary == 'replace') {
        await pumpUntilFound(tester, find.text('重启面板'));
        await pumpUntil(
          tester,
          () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
        );
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(posts, 0);
      expect(operation.submitted, isFalse);
      expect(
        (await const SharedPanelActionStore().load(
          controlPanel,
        )).single.requestId,
        operation.requestId,
      );
      if (boundary == 'background') await resumeBackupView(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }

  for (final brightness in Brightness.values) {
    for (final size in [const Size(320, 640), const Size(900, 360)]) {
      for (final action in ['restart', 'stop']) {
        for (final unknown in [false, true]) {
          testWidgets(
            'control original $action unknown=$unknown ${brightness.name} $size',
            (tester) async {
              await const SharedPanelActionStore().add(controlRecord());
              var requests = 0;
              final api = recoveryControlApi((request) async {
                requests++;
                expect(request.method, 'GET');
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                expect(
                  request.url.path.endsWith('/control-requests/$requestId'),
                  isTrue,
                );
                return controlJson(
                  controlReceipt(
                    requestId,
                    action: action,
                    phase: unknown
                        ? (action == 'restart' ? 'start_requested' : 'armed')
                        : (action == 'restart'
                              ? 'start_returned'
                              : 'owner_released'),
                    status: action == 'restart' && !unknown
                        ? 'restart_observed'
                        : 'dispatched',
                  ),
                );
              });
              addTearDown(api.close);
              final key = await mountScriptLayout(
                tester,
                size,
                brightness,
                PanelActionRecoveryView(
                  manager: PanelActionRecoveryManager(
                    api,
                    const SharedPanelActionStore(),
                  ),
                  onUnauthorized: (_) async => fail('unexpected unauthorized'),
                ),
              );
              await pumpUntilFound(tester, find.text('面板重启与停止'));
              expect(requests, 0);
              await tapScriptControl(tester, find.byTooltip('查询原请求'));
              await pumpUntilFound(tester, find.text('已读取原控制记录'));
              final phase = unknown
                  ? (action == 'restart' ? '已保存阶段：已请求启动' : '已保存阶段：控制已授权')
                  : (action == 'restart' ? '已保存阶段：启动命令已返回' : '已保存阶段：原进程已释放');
              await revealScriptControl(tester, find.text(phase));
              expectScriptTextUnclipped(tester, find.text(phase));
              final prefix =
                  'control-original-$action-${unknown ? 'unknown' : 'observed'}-${brightness.name}-${size.width.toInt()}';
              await captureScriptLayout(tester, key, '$prefix-stage');
              final note = action == 'stop'
                  ? '连接中断或原进程释放不能确认面板已停止'
                  : '启动命令返回不能单独确认面板重启完成';
              await revealScriptControl(tester, find.text(note));
              expectScriptTextUnclipped(tester, find.text(note));
              await captureScriptLayout(tester, key, '$prefix-result');
              expect(find.text('已读取最终回执'), findsNothing);
              expect(requests, 2);
              expect(tester.takeException(), isNull);
            },
          );
        }
      }
    }
  }

  for (final boundary in ['replace', 'background', 'cover', 'dispose']) {
    for (final status in [200, 401]) {
      testWidgets(
        'control recovery late $status after $boundary remains read only',
        (tester) async {
          await const SharedPanelActionStore().add(controlRecord());
          final pending = Completer<http.Response>();
          var queries = 0, unauthorized = 0;
          final api = recoveryControlApi((request) async {
            expect(request.method, 'GET');
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            queries++;
            return queries == 1
                ? pending.future
                : controlJson(controlReceipt(requestId));
          });
          addTearDown(api.close);
          final second = recoveryControlApi((request) async {
            expect(request.method, 'GET');
            return request.url.path.endsWith('/installation')
                ? installationResponse()
                : controlJson(controlReceipt(requestId));
          });
          addTearDown(second.close);
          final navigator = GlobalKey<NavigatorState>();
          Widget page(PanelActionRecoveryManager manager) => MaterialApp(
            navigatorKey: navigator,
            home: PanelActionRecoveryView(
              manager: manager,
              onUnauthorized: (_) async => unauthorized++,
            ),
          );
          final manager = PanelActionRecoveryManager(
            api,
            const SharedPanelActionStore(),
          );
          await tester.pumpWidget(page(manager));
          await pumpUntilFound(tester, find.text('面板重启与停止'));
          await tester.tap(find.byTooltip('查询原请求'));
          await pumpUntil(tester, () => queries == 1);
          switch (boundary) {
            case 'replace':
              await tester.pumpWidget(
                page(
                  PanelActionRecoveryManager(
                    second,
                    const SharedPanelActionStore(),
                  ),
                ),
              );
            case 'background':
              backgroundBackupView(tester);
              await tester.pump();
            case 'cover':
              unawaited(
                navigator.currentState!.push<void>(
                  MaterialPageRoute(
                    builder: (_) => const Scaffold(body: Text('covered')),
                  ),
                ),
              );
              await tester.pumpAndSettle();
            case 'dispose':
              await tester.pumpWidget(const SizedBox.shrink());
          }
          pending.complete(
            controlJson(
              status == 200 ? controlReceipt(requestId) : {'ok': false},
              status,
            ),
          );
          await tester.pumpAndSettle();
          expect(unauthorized, 0);
          expect(find.text('已读取原控制记录'), findsNothing);
          expect(
            (await const SharedPanelActionStore().load(controlPanel)),
            hasLength(1),
          );
          if (boundary == 'background') await resumeBackupView(tester);
          if (boundary == 'cover') {
            navigator.currentState!.pop();
            await tester.pumpAndSettle();
          }
          if (boundary != 'dispose') {
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            await pumpUntilFound(tester, find.text('已读取原控制记录'));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

class _PageStore implements PanelActionStore {
  final entered = Completer<void>();
  final release = Completer<void>();
  @override
  Future<bool> add(PanelActionRecord record) async {
    final added = await const SharedPanelActionStore().add(record);
    entered.complete();
    await release.future;
    return added;
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) =>
      const SharedPanelActionStore().load(panelId);
  @override
  Future<void> remove(PanelActionRecord record) =>
      const SharedPanelActionStore().remove(record);
}
