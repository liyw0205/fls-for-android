import 'dart:async';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_script_debug_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_script_debug_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show requestId;
import 'panel_backup_original_view_test.dart'
    show backgroundBackupView, resumeBackupView;
import 'panel_control_recovery_test.dart'
    show recoveryControlApi, controlJson, controlPanel;
import 'panel_script_debug_recovery_test.dart';
import 'panel_test_http.dart';
import 'panel_time_recovery_test.dart' show TimeGateStore;
import 'script_layout_support.dart';

Map<String, dynamic> _run({String id = debugTarget, bool active = false}) => {
  'id': id,
  'request_id': id,
  'path': 'private/demo.py',
  'status': active ? 'running' : 'succeeded',
  'running': active,
  'active': active,
  'returncode': active ? null : 0,
  'error': '',
  'created_at': '2026-12-01 12:00:00',
  'updated_at': '2026-12-01 12:00:01',
};

class _GateStore extends TimeGateStore {
  _GateStore() : super('wait');
  final saved = Completer<void>();
  @override
  Future<bool> add(PanelActionRecord record) async {
    final result = await super.add(record);
    saved.complete();
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in ['start', 'stop']) {
    for (final boundary in ['replace', 'background', 'cover', 'dispose']) {
      testWidgets('debug $action $boundary while saving prevents POST', (
        tester,
      ) async {
        final store = _GateStore();
        var posts = 0;
        final api = recoveryControlApi((request) async {
          final read = debugProtocolRead(request);
          if (read != null) return read;
          if (request.method == 'POST') posts++;
          if (request.url.path.contains('/debug-action-requests/')) {
            return controlJson({
              'ok': true,
              'receipt': debugReceipt(
                action,
                id: request.url.pathSegments.last,
              ),
            });
          }
          return controlJson({
            'ok': true,
            'run': _run(active: true),
            'log': 'private debug log',
          });
        }, store: store);
        addTearDown(api.close);
        final second = recoveryControlApi(
          (request) async =>
              debugProtocolRead(request) ??
              controlJson({'ok': true, 'run': _run(), 'log': ''}),
        );
        addTearDown(second.close);
        final manager = PanelScriptDebugManager(api);
        final navigator = GlobalKey<NavigatorState>();
        Widget page(
          PanelScriptDebugManager value, {
          bool replacement = false,
        }) => MaterialApp(
          navigatorKey: navigator,
          home: PanelScriptDebugView(
            manager: value,
            initialPath: action == 'start' && !replacement
                ? 'private/demo.py'
                : null,
            initialRunId: action == 'stop' || replacement ? debugTarget : null,
            onUnauthorized: (_) async => fail('unexpected logout'),
          ),
        );
        await tester.pumpWidget(page(manager));
        if (action == 'stop') {
          await pumpUntilFound(tester, find.text('private debug log'));
          await tester.tap(find.byTooltip('停止调试运行'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('停止运行'));
        }
        await pumpUntil(tester, () => store.entered.isCompleted);
        switch (boundary) {
          case 'replace':
            await tester.pumpWidget(
              page(PanelScriptDebugManager(second), replacement: true),
            );
          case 'background':
            backgroundBackupView(tester);
            await tester.pump();
            expect(find.text('private debug log'), findsNothing);
            expect(find.text('private/demo.py'), findsNothing);
          case 'cover':
            unawaited(
              navigator.currentState!.push<void>(
                MaterialPageRoute(
                  builder: (_) => const Scaffold(body: Text('covered')),
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 350));
          case 'dispose':
            await tester.pumpWidget(const SizedBox.shrink());
        }
        store.release.complete();
        await pumpUntil(tester, () => store.saved.isCompleted);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        final records = await store.load(controlPanel);
        expect(records, hasLength(1));
        expect(records.single.kind, 'script_debug');
        expect(records.single.toJson(), hasLength(5));
        expect(records.single.requestId, matches(RegExp(r'^[a-f0-9]{32}$')));
        expect(manager.dispatchAttempted(records.single.requestId), isFalse);
        expect(posts, 0);
        if (boundary == 'background') await resumeBackupView(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'debug $action original query opens current only after explicit click',
      (tester) async {
        await const SharedPanelActionStore().add(debugRecord());
        final calls = <String>[];
        final target = action == 'start' ? requestId : debugTarget;
        final api = recoveryControlApi((request) async {
          calls.add('${request.method} ${request.url.path}');
          expect(request.method, 'GET');
          final read = debugProtocolRead(request);
          if (read != null) return read;
          if (request.url.path.endsWith('/debug-action-requests/$requestId')) {
            return controlJson({'ok': true, 'receipt': debugReceipt(action)});
          }
          expect(request.url.path.endsWith('/debug-runs/$target'), isTrue);
          return controlJson({
            'ok': true,
            'run': _run(id: target),
            'log': 'explicit current output',
          });
        });
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelActionRecoveryView(
              manager: PanelActionRecoveryManager(
                api,
                const SharedPanelActionStore(),
              ),
              onUnauthorized: (_) async => fail('unexpected logout'),
            ),
          ),
        );
        await pumpUntilFound(tester, find.byTooltip('查询原请求'));
        expect(calls, isEmpty);
        await tapScriptControl(tester, find.byTooltip('查询原请求'));
        await pumpUntilFound(tester, find.text('打开当前调试作业'));
        expect(calls, [
          'GET /prefix/api/about/native/installation',
          'GET /prefix/api/scripts/debug-action-requests/$requestId',
        ]);
        await tapScriptControl(tester, find.text('打开当前调试作业'));
        await pumpUntilFound(tester, find.text('explicit current output'));
        expect(calls.last, 'GET /prefix/api/scripts/debug-runs/$target');
        backgroundBackupView(tester);
        await tester.pump();
        expect(find.text('explicit current output'), findsNothing);
        expect(find.text('private/demo.py'), findsNothing);
        await resumeBackupView(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );

    for (final brightness in Brightness.values) {
      for (final size in [const Size(320, 640), const Size(900, 360)]) {
        for (final mode in ['accepted', 'unknown', 'error']) {
          testWidgets('debug original $action $mode ${brightness.name} $size', (
            tester,
          ) async {
            await const SharedPanelActionStore().add(debugRecord());
            var queries = 0;
            final api = recoveryControlApi((request) async {
              expect(request.method, 'GET');
              final read = debugProtocolRead(request);
              if (read != null) return read;
              queries++;
              expect(
                request.url.path.endsWith('/debug-action-requests/$requestId'),
                isTrue,
              );
              return mode == 'error'
                  ? controlJson({'ok': false, 'msg': '无法读取原调试操作结果，结果仍未知'}, 503)
                  : controlJson({
                      'ok': true,
                      'receipt': debugReceipt(
                        action,
                        state: mode == 'unknown' ? 'unknown' : 'recorded',
                        status: mode == 'unknown' ? 'unknown' : 'accepted',
                        code: mode == 'unknown' ? 'interrupted' : null,
                      ),
                    });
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
            await pumpUntilFound(tester, find.byTooltip('查询原请求'));
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            final result = mode == 'error'
                ? find.textContaining('无法读取原调试操作结果')
                : find.text(
                    mode == 'unknown'
                        ? '原调试操作结果仍未知'
                        : action == 'start'
                        ? '原启动请求已受理'
                        : '原停止意图已保存',
                  );
            await pumpUntilFound(tester, result);
            await revealScriptControl(tester, result);
            expectScriptTextUnclipped(tester, result);
            final prefix =
                'debug-original-$action-$mode-${brightness.name}-${size.width.toInt()}';
            await captureScriptLayout(tester, key, '$prefix-result');
            if (mode != 'error') {
              final explanation = find.text(
                action == 'start' ? '启动受理不代表脚本执行成功' : '停止意图保存不代表进程树已经退出',
              );
              await revealScriptControl(tester, explanation);
              expectScriptTextUnclipped(tester, explanation);
              final current = find.text('打开当前调试作业');
              await revealScriptControl(tester, current);
              expectScriptTextUnclipped(tester, current);
              await captureScriptLayout(tester, key, '$prefix-current');
            }
            expect(queries, 1);
            expect(tester.takeException(), isNull);
          });
        }
      }
    }

    for (final boundary in ['replace', 'background', 'cover', 'dispose']) {
      for (final status in [200, 401]) {
        testWidgets(
          'debug $action original late $status after $boundary is ignored',
          (tester) async {
            await const SharedPanelActionStore().add(debugRecord());
            final pending = Completer<http.Response>();
            var queries = 0, unauthorized = 0;
            final api = recoveryControlApi((request) async {
              final read = debugProtocolRead(request);
              if (read != null) return read;
              queries++;
              return pending.future;
            });
            addTearDown(api.close);
            final second = recoveryControlApi(
              (request) async =>
                  debugProtocolRead(request) ??
                  controlJson({'ok': true, 'receipt': debugReceipt(action)}),
            );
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
            await pumpUntilFound(tester, find.byTooltip('查询原请求'));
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
                await tester.pump();
                await tester.pump(const Duration(milliseconds: 350));
              case 'dispose':
                await tester.pumpWidget(const SizedBox.shrink());
            }
            pending.complete(
              status == 401
                  ? controlJson({'ok': false}, 401)
                  : controlJson({'ok': true, 'receipt': debugReceipt(action)}),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 350));
            expect(unauthorized, 0);
            expect(find.text('原启动请求已受理'), findsNothing);
            expect(find.text('原停止意图已保存'), findsNothing);
            expect(
              (await const SharedPanelActionStore().load(
                controlPanel,
              )).single.requestId,
              requestId,
            );
            if (boundary == 'background') await resumeBackupView(tester);
            await tester.pumpWidget(const SizedBox.shrink());
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final status in [200, 401]) {
    testWidgets(
      'debug history hides paths and ignores background late $status',
      (tester) async {
        final pending = Completer<http.Response>();
        var requests = 0, unauthorized = 0;
        final api = recoveryControlApi((request) async {
          expectSync(request.method, 'GET');
          requests++;
          return requests == 2
              ? pending.future
              : controlJson({
                  'ok': true,
                  'runs': [_run()],
                });
        });
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelScriptDebugHistoryView(
              manager: PanelScriptDebugManager(api),
              onUnauthorized: (_) async => unauthorized++,
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('private/demo.py'));
        await tester.tap(find.byTooltip('刷新记录'));
        await pumpUntil(tester, () => requests == 2);
        backgroundBackupView(tester);
        await tester.pump();
        expect(find.text('private/demo.py'), findsNothing);
        pending.complete(
          status == 401
              ? controlJson({'ok': false}, 401)
              : controlJson({
                  'ok': true,
                  'runs': [_run()],
                }),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('private/demo.py'), findsNothing);
        expect(unauthorized, 0);
        await resumeBackupView(tester);
        await pumpUntilFound(tester, find.text('private/demo.py'));
        expect(requests, 3);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('cancel debug stop confirmation leaves no operation or POST', (
    tester,
  ) async {
    var posts = 0;
    final api = recoveryControlApi((request) async {
      final read = debugProtocolRead(request);
      if (read != null) return read;
      if (request.method == 'POST') posts++;
      return controlJson({
        'ok': true,
        'run': _run(active: true),
        'log': 'still running',
      });
    });
    addTearDown(api.close);
    await tester.pumpWidget(
      MaterialApp(
        home: PanelScriptDebugView(
          manager: PanelScriptDebugManager(api),
          initialRunId: debugTarget,
          onUnauthorized: (_) async => fail('unexpected logout'),
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('still running'));
    await tester.tap(find.byTooltip('停止调试运行'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续运行'));
    await pumpUntil(
      tester,
      () => find
          .byWidgetPredicate(
            (widget) =>
                widget is IconButton &&
                widget.tooltip == '停止调试运行' &&
                widget.onPressed != null,
          )
          .evaluate()
          .isNotEmpty,
    );
    expect(posts, 0);
    expect(await const SharedPanelActionStore().load(controlPanel), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
