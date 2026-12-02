import 'dart:async';

import 'package:fls_for_android/features/panel_online_install_operation_view.dart';
import 'package:fls_for_android/features/panel_online_scripts_view.dart';
import 'package:fls_for_android/models/panel_online_install_receipt.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_online_scripts_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show requestId;
import 'panel_control_recovery_test.dart' show recoveryControlApi, controlJson;
import 'panel_online_install_test_support.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';

Future<void> _leave(
  WidgetTester tester,
  GlobalKey<NavigatorState> navigator,
  String reason,
  Widget replacement,
) async {
  if (reason == 'cover') {
    unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('covered installation')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  } else if (reason == 'background') {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
  } else {
    await tester.pumpWidget(replacement);
  }
}

Future<void> _return(
  WidgetTester tester,
  GlobalKey<NavigatorState> navigator,
  String reason,
) async {
  if (reason == 'cover') {
    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  } else if (reason == 'background') {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  }
}

Future<void> _release(WidgetTester tester, Completer<void> release) async {
  release.complete();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 20)),
  );
  await tester.pump();
}

Map<String, dynamic> _current({
  String progress = 'known',
  bool running = false,
}) => {
  'ok': true,
  'install_id': installParent,
  'running': running,
  'status': '当前安装检查点',
  'phase': 'downloading',
  'log': '当前安装日志\n下载检查点已读取',
  'download_progress': <String, dynamic>{
    'state': 'downloading',
    'kind': progress == 'git' ? 'git' : 'raw',
    'downloaded_bytes': 4194304,
    if (progress == 'known') 'total_bytes': 8388608,
    if (progress == 'known') 'percent': 50,
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in installActions) {
    for (final leave in ['cover', 'background', 'replace']) {
      testWidgets(
        '$action $leave before capability response never dispatches',
        (tester) async {
          final release = Completer<void>();
          var waiting = false, posts = 0;
          final api = recoveryControlApi((request) async {
            if (request.url.path.endsWith('/install-action-capabilities')) {
              waiting = true;
              await release.future;
              return controlJson(installCapabilities());
            }
            if (request.method == 'POST') {
              posts++;
              return controlJson({
                'ok': true,
                'receipt': installResult(action, requestId),
              });
            }
            fail(
              'Unexpected request before cancelled dispatch: ${request.url}',
            );
          });
          addTearDown(api.close);
          final manager = PanelOnlineScriptsManager(api);
          final navigator = GlobalKey<NavigatorState>();
          Widget page(PanelOnlineScriptsManager value) => MaterialApp(
            navigatorKey: navigator,
            home: PanelOnlineInstallOperationView(
              manager: value,
              requestId: requestId,
              onUnauthorized: (_) async =>
                  fail('Late request expired this page'),
              submit: (check) =>
                  submitManagedInstall(value, action, beforeDispatch: check),
            ),
          );
          await tester.pumpWidget(page(manager));
          await pumpUntil(tester, () => waiting);
          await _leave(
            tester,
            navigator,
            leave,
            page(PanelOnlineScriptsManager(api)),
          );
          await _release(tester, release);
          await _return(tester, navigator, leave);
          await tester.pump(const Duration(seconds: 6));
          expect(posts, 0);
          expect(manager.installDispatchAttempted(requestId), false);
          expect(manager.installReceiptFor(requestId), isNull);
          expect(
            (await tester.runAsync(() => api.actionStore!.load(api.panelId)))!,
            isEmpty,
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        },
      );
    }
  }

  for (final status in [200, 401, 503]) {
    for (final leave in ['cover', 'background', 'replace']) {
      testWidgets(
        'original GET $leave late $status never accepts or opens current',
        (tester) async {
          const store = SharedPanelActionStore();
          await tester.runAsync(() => store.add(installRecord()));
          final release = Completer<void>();
          var waiting = false, unauthorized = 0, current = 0;
          final api = recoveryControlApi((request) async {
            expect(request.method, 'GET');
            final read = installProtocolRead(request);
            if (read != null) return read;
            expect(
              request.url.path,
              '/prefix/api/online-scripts/install-action-requests/$requestId',
            );
            waiting = true;
            await release.future;
            return controlJson({
              'ok': status == 200,
              'receipt': installResult('install_retry', requestId),
            }, status);
          });
          addTearDown(api.close);
          final manager = PanelOnlineScriptsManager(api);
          final navigator = GlobalKey<NavigatorState>();
          Widget page(PanelOnlineScriptsManager value) => MaterialApp(
            navigatorKey: navigator,
            home: PanelOnlineInstallOperationView(
              manager: value,
              requestId: requestId,
              onUnauthorized: (_) async => unauthorized++,
              currentViewBuilder: (_, id) {
                current++;
                return const Scaffold();
              },
            ),
          );
          await tester.pumpWidget(page(manager));
          await pumpUntil(tester, () => waiting);
          await _leave(
            tester,
            navigator,
            leave,
            page(PanelOnlineScriptsManager(api)),
          );
          await _release(tester, release);
          await _return(tester, navigator, leave);
          final receipt = PanelOnlineInstallReceipt.fromJson(
            installResult('install_retry', requestId),
            requestId,
          );
          expect(manager.installReceiptFor(requestId), isNull);
          expect(find.text(receipt.resultLabel), findsNothing);
          expect(find.text('打开当前安装'), findsNothing);
          expect(unauthorized, 0);
          expect(current, 0);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        },
      );

      for (final stage in ['state', 'log']) {
        testWidgets(
          'current $stage $leave late $status stops polling and hides old body',
          (tester) async {
            final release = Completer<void>();
            var waiting = false, reads = 0, unauthorized = 0;
            final api = recoveryControlApi((request) async {
              expect(request.method, 'GET');
              expect(
                request.url.path,
                '/prefix/api/online-scripts/log/$installParent',
              );
              reads++;
              final isState = request.url.queryParameters['state_only'] == '1';
              if (stage == 'log' && isState) {
                return controlJson(_current(running: true));
              }
              waiting = true;
              await release.future;
              return controlJson(_current(running: true), status);
            });
            addTearDown(api.close);
            final manager = PanelOnlineScriptsManager(api);
            final navigator = GlobalKey<NavigatorState>();
            Widget page(PanelOnlineScriptsManager value) => MaterialApp(
              navigatorKey: navigator,
              home: PanelOnlineInstallRecordView(
                manager: value,
                installId: installParent,
                onUnauthorized: (_) async => unauthorized++,
              ),
            );
            await tester.pumpWidget(page(manager));
            await pumpUntil(tester, () => waiting);
            final before = reads;
            await _leave(
              tester,
              navigator,
              leave,
              page(PanelOnlineScriptsManager(api)),
            );
            await _release(tester, release);
            await _return(tester, navigator, leave);
            await tester.pump(const Duration(seconds: 6));
            expect(reads, before);
            expect(find.text('当前安装检查点'), findsNothing);
            expect(find.textContaining('下载检查点已读取'), findsNothing);
            expect(unauthorized, 0);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
          },
        );
      }
    }
  }

  testWidgets(
    'retry options covered then returned cannot open a late confirmation',
    (tester) async {
      final release = Completer<void>();
      var waiting = false, posts = 0;
      final api = recoveryControlApi((request) async {
        if (request.method == 'POST') {
          posts++;
          fail('A cancelled retry must not dispatch');
        }
        if (request.url.path.contains('/install-options/')) {
          waiting = true;
          await release.future;
          return controlJson({
            'ok': true,
            'script_id': 'demo',
            'items': [],
            'proxies': [],
            'page': 1,
            'pages': 1,
            'total': 0,
          });
        }
        expect(
          request.url.path,
          '/prefix/api/online-scripts/log/$installParent',
        );
        return controlJson({
          ..._current(),
          'recovery': {
            'script_id': 'demo',
            'api_action': '/api/online-scripts/install-retry/$installParent',
          },
        });
      });
      addTearDown(api.close);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: PanelOnlineInstallRecordView(
            manager: PanelOnlineScriptsManager(api),
            installId: installParent,
            onUnauthorized: (_) async => fail('Unexpected logout'),
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('重试安装'));
      await tapScriptControl(tester, find.text('重试安装'));
      await pumpUntil(tester, () => waiting);
      await _leave(tester, navigator, 'cover', const SizedBox.shrink());
      await _return(tester, navigator, 'cover');
      await _release(tester, release);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('继续重试'), findsNothing);
      expect(posts, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'current progress refreshes bytes and percent without an original-result read',
    (tester) async {
      var states = 0, logs = 0;
      final api = recoveryControlApi((request) async {
        expect(request.method, 'GET');
        expect(
          request.url.path,
          '/prefix/api/online-scripts/log/$installParent',
        );
        if (request.url.queryParameters['state_only'] != '1') {
          logs++;
          return controlJson(_current());
        }
        states++;
        final state = _current(running: true);
        if (states > 1) {
          (state['download_progress'] as Map<String, dynamic>).addAll({
            'downloaded_bytes': 6291456,
            'percent': 75,
          });
        }
        return controlJson(state);
      });
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelOnlineInstallRecordView(
            manager: PanelOnlineScriptsManager(api),
            installId: installParent,
            onUnauthorized: (_) async => fail('Unexpected logout'),
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('4.0 MB / 8.0 MB · 50%'));
      await tester.pump(const Duration(seconds: 2));
      await pumpUntilFound(tester, find.text('6.0 MB / 8.0 MB · 75%'));
      expect(states, 2);
      expect(logs, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final sample in [
    (
      phase: 'prepared',
      running: true,
      download: 'pending',
      phaseLabel: '准备安装',
      label: '等待 Git 下载开始',
      animated: true,
    ),
    (
      phase: 'downloading',
      running: true,
      download: 'indeterminate',
      phaseLabel: '下载脚本',
      label: 'Git 操作进行中，进度不可预估',
      animated: true,
    ),
    (
      phase: 'running_command',
      running: true,
      download: 'complete',
      phaseLabel: '执行安装命令',
      label: 'Git 下载已完成',
      animated: false,
    ),
    (
      phase: 'stopped',
      running: false,
      download: 'cancelled',
      phaseLabel: '安装已停止',
      label: 'Git 下载已停止',
      animated: false,
    ),
    (
      phase: 'failed',
      running: false,
      download: 'failed',
      phaseLabel: '安装失败',
      label: 'Git 下载失败',
      animated: false,
    ),
    (
      phase: 'scheduler_reload_pending',
      running: false,
      download: 'complete',
      phaseLabel: '等待重新加载调度器',
      label: 'Git 下载已完成',
      animated: false,
    ),
    (
      phase: 'future_phase',
      running: true,
      download: 'unknown',
      phaseLabel: '阶段未知',
      label: 'Git 下载进度不可预估',
      animated: false,
    ),
  ]) {
    testWidgets(
      'current Git ${sample.phase}/${sample.download} preserves independent install and download states',
      (tester) async {
        var reads = 0;
        final api = recoveryControlApi((request) async {
          expect(request.method, 'GET');
          expect(
            request.url.path,
            '/prefix/api/online-scripts/log/$installParent',
          );
          reads++;
          final state = _current(progress: 'git', running: sample.running);
          state['phase'] = sample.phase;
          (state['download_progress'] as Map<String, dynamic>)['state'] =
              sample.download;
          return controlJson(state);
        });
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelOnlineInstallRecordView(
              manager: PanelOnlineScriptsManager(api),
              installId: installParent,
              onUnauthorized: (_) async => fail('Unexpected logout'),
            ),
          ),
        );
        await pumpUntilFound(tester, find.text(sample.label));
        expect(
          find.text(
            '阶段：${sample.phaseLabel} · ${sample.running ? '运行中' : '未运行'}',
          ),
          findsOneWidget,
        );
        final indicators = tester.widgetList<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );
        if (sample.animated) {
          expect(indicators, hasLength(1));
          expect(indicators.single.value, isNull);
        } else {
          expect(indicators, isEmpty);
        }
        expect(find.text('安装完成'), findsNothing);
        expect(find.textContaining('future_phase'), findsNothing);
        expect(reads, 2);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final action in ['install', 'install_retry']) {
    for (final exit in ['cancel', 'background', 'replace']) {
      testWidgets(
        '$action overwrite $exit cannot continue the old confirmation',
        (tester) async {
          var posts = 0, overwrites = 0;
          final api = recoveryControlApi((request) async {
            final read = installProtocolRead(request);
            if (read != null) return read;
            expect(request.method, 'POST');
            posts++;
            return controlJson({
              'ok': false,
              'receipt': installResult(
                action,
                requestId,
                outcome: (
                  'rejected',
                  'not_attempted',
                  'not_attempted',
                  'not_attempted',
                  'overwrite_confirmation_required',
                ),
              ),
            }, 409);
          });
          addTearDown(api.close);
          final manager = PanelOnlineScriptsManager(api);
          Widget page(PanelOnlineScriptsManager value) => MaterialApp(
            home: PanelOnlineInstallOperationView(
              manager: value,
              requestId: requestId,
              onUnauthorized: (_) async {},
              submit: (check) =>
                  submitManagedInstall(value, action, beforeDispatch: check),
              overwrite: () async => overwrites++,
            ),
          );
          await tester.pumpWidget(page(manager));
          await pumpUntilFound(tester, find.text('覆盖安装'));
          await tapScriptControl(tester, find.text('覆盖安装'));
          await pumpUntilFound(tester, find.text('覆盖已有脚本？'));
          if (exit == 'background') {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.paused,
            );
            await tester.pump();
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
            await tester.pump();
          } else if (exit == 'replace') {
            await tester.pumpWidget(page(PanelOnlineScriptsManager(api)));
          }
          await tapScriptControl(
            tester,
            find.text(exit == 'cancel' ? '取消' : '确认覆盖'),
          );
          await tester.pump(const Duration(milliseconds: 350));
          expect(posts, 1);
          expect(overwrites, 0);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  for (final brightness in Brightness.values) {
    for (final size in [const Size(320, 640), const Size(900, 360)]) {
      for (final progress in ['known', 'unknown', 'git']) {
        final name =
            'install-current-$progress-${brightness.name}-${size.width.toInt()}';
        testWidgets('$name renders bounded current progress and log', (
          tester,
        ) async {
          var reads = 0;
          final api = recoveryControlApi((request) async {
            expect(request.method, 'GET');
            expect(
              request.url.path,
              '/prefix/api/online-scripts/log/$installParent',
            );
            reads++;
            return controlJson(_current(progress: progress));
          });
          addTearDown(api.close);
          final key = await mountScriptLayout(
            tester,
            size,
            brightness,
            PanelOnlineInstallRecordView(
              manager: PanelOnlineScriptsManager(api),
              installId: installParent,
              onUnauthorized: (_) async => fail('Unexpected logout'),
            ),
          );
          await pumpUntilFound(tester, find.text('当前安装检查点'));
          final label = switch (progress) {
            'known' => '4.0 MB / 8.0 MB · 50%',
            'unknown' => '已接收 4.0 MB · 总量未知',
            _ => 'Git 下载进度不可预估',
          };
          expect(find.text(label), findsOneWidget);
          expect(find.text('阶段：下载脚本 · 未运行'), findsOneWidget);
          expect(find.textContaining('downloading'), findsNothing);
          expect(
            find.byType(LinearProgressIndicator),
            progress == 'known' ? findsOneWidget : findsNothing,
          );
          await revealScriptControl(tester, find.text(label));
          await captureScriptLayout(tester, key, name);
          expect(reads, 2);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }
  }
}
