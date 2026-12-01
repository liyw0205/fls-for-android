import 'dart:async';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_time_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_time_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationResponse, requestId;
import 'panel_control_recovery_test.dart'
    show recoveryControlApi, controlJson, controlPanel;
import 'panel_time_recovery_test.dart';
import 'panel_time_test.dart' show reads, pumpTimeLoaded, timeJob;
import 'panel_backup_original_view_test.dart'
    show backgroundBackupView, resumeBackupView;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final boundary in ['replace', 'background', 'cover', 'dispose']) {
    testWidgets('time page $boundary during persistence prevents POST', (
      tester,
    ) async {
      final store = TimeGateStore('wait');
      var posts = 0;
      final api = recoveryControlApi((request) async {
        if (request.url.path.endsWith('/installation')) {
          return installationResponse();
        }
        if (request.method == 'POST') posts++;
        return reads(request);
      }, store: store);
      addTearDown(api.close);
      final second = recoveryControlApi(reads);
      addTearDown(second.close);
      final manager = PanelTimeManager(api);
      final navigator = GlobalKey<NavigatorState>();
      Widget page(PanelTimeManager value) => MaterialApp(
        navigatorKey: navigator,
        home: PanelTimeView(
          manager: value,
          onUnauthorized: (_) async => fail('unexpected logout'),
        ),
      );
      await tester.pumpWidget(page(manager));
      await pumpTimeLoaded(tester);
      await tester.tap(find.text('应用时间设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认应用'));
      await pumpUntil(tester, () => store.entered.isCompleted);
      final operation = manager.recovery.operations.single;
      expect(operation.submitted, isFalse);
      switch (boundary) {
        case 'replace':
          await tester.pumpWidget(page(PanelTimeManager(second)));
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
      if (boundary == 'replace') await pumpTimeLoaded(tester);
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
      for (final mode in timeModes) {
        testWidgets('original time $mode ${brightness.name} $size', (
          tester,
        ) async {
          await const SharedPanelActionStore().add(timeRecord());
          var queries = 0;
          final pending = const {'custom', 'apply', 'reset'}.contains(mode);
          final phase = mode == 'reset'
              ? 'saving'
              : pending
              ? 'applying'
              : 'completed';
          final apply = mode == 'utc_offset'
              ? 'failed'
              : pending
              ? mode == 'reset'
                    ? 'not_started'
                    : 'unknown'
              : 'succeeded';
          final api = recoveryControlApi((request) async {
            queries++;
            expect(request.method, 'GET');
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            expect(
              request.url.path.endsWith('/time-requests/$requestId'),
              isTrue,
            );
            return controlJson(
              timeJob(
                requestId,
                mode: mode,
                custom: mode == 'custom' ? '2026-12-01T12:34:56' : '',
                phase: phase,
                status: pending ? 'unknown' : 'completed',
                saved: mode == 'reset' ? null : true,
                apply: apply,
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
              onUnauthorized: (_) async => fail('unexpected logout'),
            ),
          );
          await pumpUntilFound(tester, find.text('面板时间与调度'));
          expect(queries, 0);
          await tapScriptControl(tester, find.byTooltip('查询原请求'));
          await pumpUntilFound(tester, find.text('已读取原时间记录'));
          final phaseText =
              '已保存阶段：${phase == 'completed'
                  ? '操作已结束'
                  : phase == 'saving'
                  ? '保存时间配置中'
                  : '应用调度中'}';
          await revealScriptControl(tester, find.text(phaseText));
          expectScriptTextUnclipped(tester, find.text(phaseText));
          final prefix =
              'time-original-$mode-${brightness.name}-${size.width.toInt()}';
          await captureScriptLayout(tester, key, '$prefix-stage');
          final applyText =
              '原请求${apply == 'succeeded'
                  ? '调度已应用'
                  : apply == 'failed'
                  ? '调度应用失败'
                  : apply == 'unknown'
                  ? '调度应用结果未知'
                  : '未开始应用调度'}';
          await revealScriptControl(tester, find.text(applyText));
          expectScriptTextUnclipped(tester, find.text(applyText));
          await revealScriptControl(tester, find.text('此记录不代表当前面板时间或当前调度状态'));
          await captureScriptLayout(tester, key, '$prefix-result');
          expect(find.text('已读取最终回执'), findsNothing);
          expect(queries, 2);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  for (final boundary in ['replace', 'background', 'cover', 'dispose']) {
    for (final status in [200, 401]) {
      testWidgets(
        'original time late $status after $boundary cannot install result or logout',
        (tester) async {
          await const SharedPanelActionStore().add(timeRecord());
          final pending = Completer<http.Response>();
          var queries = 0, unauthorized = 0;
          final api = recoveryControlApi((request) async {
            expect(request.method, 'GET');
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            return ++queries == 1
                ? pending.future
                : controlJson(timeJob(requestId));
          });
          addTearDown(api.close);
          final second = recoveryControlApi((request) async {
            expect(request.method, 'GET');
            return request.url.path.endsWith('/installation')
                ? installationResponse()
                : controlJson(timeJob(requestId));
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
          await tester.pumpWidget(
            page(
              PanelActionRecoveryManager(api, const SharedPanelActionStore()),
            ),
          );
          await pumpUntilFound(tester, find.text('面板时间与调度'));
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
              status == 200 ? timeJob(requestId) : {'ok': false},
              status,
            ),
          );
          await tester.pumpAndSettle();
          expect(unauthorized, 0);
          expect(find.text('已读取原时间记录'), findsNothing);
          expect(
            await const SharedPanelActionStore().load(controlPanel),
            hasLength(1),
          );
          if (boundary == 'background') await resumeBackupView(tester);
          if (boundary == 'cover') {
            navigator.currentState!.pop();
            await tester.pumpAndSettle();
          }
          if (boundary != 'dispose') {
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            await pumpUntilFound(tester, find.text('已读取原时间记录'));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
