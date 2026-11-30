import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_log_cleanup_recovery.dart';
import 'package:fls_for_android/features/panel_log_cleanup_view.dart';
import 'package:fls_for_android/models/panel_log_cleanup_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_log_cleanup_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, requestId;
import 'panel_log_cleanup_fixtures.dart';
import 'panel_log_cleanup_recovery_test.dart'
    show
        recordedCleanupApi,
        recordedCleanupManager,
        logSelection,
        logOriginal,
        logActionCapabilities,
        BrokenLogStore;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

Map<String, Object?> _observation(String id) => logOriginal(
  id: id,
  action: 'reconcile',
  cleanupId: requestId,
  status: 'completed',
  code: 'observation_finished',
  counts: const {'missing': 1, 'conflict': 0, 'unknown': 0, 'skipped': 1},
);

Widget _recovery(
  PanelLogCleanupActions actions, {
  Future<void> Function(Object)? onUnauthorized,
  PanelLogCleanupReceipt? receipt,
}) => Scaffold(
  body: SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: PanelLogCleanupRecoveryView(
      actions: actions,
      requestId: requestId,
      expectedInstallation: installationId,
      initialReceipt:
          receipt ?? PanelLogCleanupReceipt.fromJson(logOriginal(), requestId),
      isCurrent: () => true,
      onUnauthorized: onUnauthorized ?? (_) async {},
    ),
  ),
);

void _background(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

Future<void> _resume(WidgetTester tester) async {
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
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in ['delete', 'reconcile']) {
    for (final brightness in Brightness.values) {
      for (final size in [const Size(320, 640), const Size(900, 360)]) {
        testWidgets(
          '$action original/current ${brightness.name} $size double text',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'log_cleanup')),
            );
            var originals = 0, currents = 0;
            final cleanupId = action == 'delete' ? requestId : 'a' * 32;
            final api = recordedCleanupApi((request) async {
              expect(request.method, 'GET');
              expect(request.headers['x-fls-installation'], installationId);
              if (request.url.path.contains('/action-requests/')) {
                originals++;
                return cleanupJson({
                  'ok': true,
                  'receipt': action == 'delete'
                      ? logOriginal()
                      : logOriginal(
                          action: 'reconcile',
                          cleanupId: cleanupId,
                          code: 'observation_unknown',
                          counts: const {
                            'missing': 1,
                            'conflict': 0,
                            'unknown': 1,
                            'skipped': 0,
                          },
                        ),
                });
              }
              expect(request.url.path, '$cleanupPath/requests/$cleanupId');
              currents++;
              return cleanupJson(
                cleanupResult(
                  cleanupPreview(),
                  cleanupId,
                  statuses: ['missing', 'unknown'],
                ),
              );
            });
            addTearDown(api.close);
            final key = await mountScriptLayout(
              tester,
              size,
              brightness,
              PanelActionRecoveryView(
                manager: PanelActionRecoveryManager(api, store),
                onUnauthorized: (_) async {},
              ),
            );
            await pumpUntilFound(tester, find.byTooltip('查询原请求'));
            expect(originals, 0);
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            await pumpUntilFound(tester, find.text('查询原请求结果'));
            expect(originals, 1);
            expect(currents, 0);
            expect(find.textContaining('worker0'), findsNothing);
            final result = find.text(
              action == 'delete' ? '原次删除结果仍未知' : '本次现场核对结果仍未知',
            );
            await revealScriptControl(tester, result);
            expectScriptTextUnclipped(tester, result);
            final prefix =
                'log-recovery-$action-${brightness.name}-${size.width.toInt()}';
            await captureScriptLayout(tester, key, '$prefix-original');
            await tapScriptControl(tester, find.text('读取当前清理记录'));
            await pumpUntilFound(tester, find.text('当前记录仍有未知目标'));
            expect(currents, 1);
            expect(originals, 1);
            expect(result, findsOneWidget);
            await revealScriptControl(tester, find.text('核对未知目标'));
            await captureScriptLayout(tester, key, '$prefix-current');
            await tapScriptControl(tester, find.text('核对未知目标'));
            await tester.pump(const Duration(milliseconds: 350));
            expect(find.text('确认核对未知目标'), findsOneWidget);
            await captureScriptLayout(tester, key, '$prefix-confirm');
            await tapScriptControl(tester, find.text('取消'));
            await tester.pump(const Duration(milliseconds: 350));
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets(
    'fresh confirmed observation keeps original conclusion and only queries after lost reply',
    (tester) async {
      const store = SharedPanelActionStore();
      await tester.runAsync(() => store.add(actionRecord(kind: 'log_cleanup')));
      var writes = 0;
      String? submitted;
      final api = recordedCleanupApi((request) async {
        if (request.url.path.endsWith('/action-capabilities')) {
          return cleanupJson(logActionCapabilities());
        }
        if (request.method == 'POST') {
          writes++;
          final body = jsonDecode(request.body) as Map;
          submitted = body['request_id'] as String;
          expect(submitted, isNot(requestId));
          expect(body['record_result'], true);
          return cleanupJson({'msg': '核对回复丢失'}, 503);
        }
        if (request.url.path.contains('/action-requests/')) {
          return cleanupJson({'ok': true, 'receipt': _observation(submitted!)});
        }
        return cleanupJson(
          cleanupResult(
            cleanupPreview(),
            requestId,
            statuses: ['deleted', 'unknown'],
          ),
        );
      });
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(home: _recovery(PanelLogCleanupActions(api))),
      );
      await tapScriptControl(tester, find.text('读取当前清理记录'));
      await pumpUntilFound(tester, find.text('核对未知目标'));
      await tapScriptControl(tester, find.text('核对未知目标'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(writes, 0);
      await tapScriptControl(tester, find.text('确认核对'));
      await pumpUntilFound(tester, find.text('查询本次核对结果'));
      await pumpUntilFound(tester, find.text('核对回复丢失'));
      expect(writes, 1);
      expect(find.text('核对未知目标'), findsNothing);
      await tapScriptControl(tester, find.text('查询本次核对结果'));
      await pumpUntilFound(tester, find.text('本次现场核对已完成记录'));
      expect(find.text('原次删除结果仍未知'), findsOneWidget);
      expect(writes, 1);
      final records = await tester.runAsync(() => store.load(api.panelId));
      expect(records!.map((r) => r.requestId).toSet(), {requestId, submitted});
      expect(tester.takeException(), isNull);
    },
  );

  for (final readCurrent in [false, true]) {
    for (final status in [200, 401]) {
      for (final interruption in [
        'background',
        'replace',
        'dispose',
        'cover',
      ]) {
        testWidgets(
          'late $status ${readCurrent ? 'current' : 'original'} ignored after $interruption',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'log_cleanup')),
            );
            final reply = Completer<http.Response>();
            var started = false, expired = 0;
            final api = recordedCleanupApi((request) async {
              started = true;
              return reply.future;
            });
            addTearDown(api.close);
            final actions = PanelLogCleanupActions(api);
            final child = ValueNotifier<Widget>(
              _recovery(
                actions,
                onUnauthorized: (_) async {
                  expired++;
                },
              ),
            );
            addTearDown(child.dispose);
            final navigator = GlobalKey<NavigatorState>();
            await tester.pumpWidget(
              MaterialApp(
                navigatorKey: navigator,
                home: ValueListenableBuilder<Widget>(
                  valueListenable: child,
                  builder: (_, value, _) => value,
                ),
              ),
            );
            await tapScriptControl(
              tester,
              find.text(readCurrent ? '读取当前清理记录' : '查询原请求结果'),
            );
            await pumpUntil(tester, () => started);
            if (interruption == 'background') {
              _background(tester);
            } else if (interruption == 'replace') {
              child.value = _recovery(PanelLogCleanupActions(api));
              await tester.pump();
            } else if (interruption == 'dispose') {
              child.value = const Scaffold(body: Text('replacement'));
              await tester.pump();
            } else {
              unawaited(
                navigator.currentState!.push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        const Scaffold(body: Text('independent route')),
                  ),
                ),
              );
              await tester.pump(const Duration(milliseconds: 350));
            }
            reply.complete(
              cleanupJson(
                status == 401
                    ? {'msg': 'expired'}
                    : readCurrent
                    ? cleanupResult(
                        cleanupPreview(),
                        requestId,
                        statuses: ['deleted', 'deleted'],
                      )
                    : {
                        'ok': true,
                        'receipt': logOriginal(
                          status: 'completed',
                          code: 'delete_finished',
                          counts: const {
                            'deleted': 2,
                            'missing': 0,
                            'busy': 0,
                            'conflict': 0,
                            'failed': 0,
                            'unknown': 0,
                          },
                        ),
                      },
                status,
              ),
            );
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
            if (interruption == 'background') await _resume(tester);
            if (interruption == 'cover') {
              expect(find.text('independent route'), findsOneWidget);
              navigator.currentState!.pop();
              await tester.pump(const Duration(milliseconds: 350));
            }
            expect(expired, 0);
            expect(find.text('原次清理已完成记录'), findsNothing);
            expect(find.text('当前记录已记录全部目标状态'), findsNothing);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }

  for (final interruption in [
    'background',
    'queued consent',
    'replace',
    'dispose',
    'covered replace',
  ]) {
    testWidgets(
      'observation consent invalidates on $interruption without touching covering route',
      (tester) async {
        await tester.runAsync(
          () => const SharedPanelActionStore().add(
            actionRecord(kind: 'log_cleanup'),
          ),
        );
        var writes = 0;
        final api = recordedCleanupApi((request) async {
          if (request.method == 'POST') writes++;
          if (request.url.path.endsWith('/action-capabilities')) {
            return cleanupJson(logActionCapabilities());
          }
          return cleanupJson(
            cleanupResult(
              cleanupPreview(),
              requestId,
              statuses: ['deleted', 'unknown'],
            ),
          );
        });
        addTearDown(api.close);
        final child = ValueNotifier<Widget>(
          _recovery(PanelLogCleanupActions(api)),
        );
        addTearDown(child.dispose);
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            home: ValueListenableBuilder<Widget>(
              valueListenable: child,
              builder: (_, value, _) => value,
            ),
          ),
        );
        await tapScriptControl(tester, find.text('读取当前清理记录'));
        await pumpUntilFound(tester, find.text('核对未知目标'));
        await tapScriptControl(tester, find.text('核对未知目标'));
        await tester.pump(const Duration(milliseconds: 350));
        if (interruption == 'background' || interruption == 'queued consent') {
          if (interruption == 'queued consent') {
            await tester.tap(find.text('确认核对'));
          }
          _background(tester);
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await _resume(tester);
        } else {
          if (interruption == 'covered replace') {
            unawaited(
              navigator.currentState!.push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const Scaffold(body: Text('independent route')),
                ),
              ),
            );
            await tester.pump();
          }
          child.value = interruption == 'dispose'
              ? const Scaffold(body: Text('replacement'))
              : _recovery(PanelLogCleanupActions(api));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          if (interruption == 'covered replace') {
            expect(find.text('independent route'), findsOneWidget);
          }
        }
        await tester.pump(const Duration(milliseconds: 350));
        if (interruption == 'covered replace') {
          expect(find.text('independent route'), findsOneWidget);
          navigator.currentState!.pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
        }
        expect(find.text('确认核对'), findsNothing);
        expect(writes, 0);
        expect(
          (await tester.runAsync(
            () => const SharedPanelActionStore().load(api.panelId),
          ))!.length,
          1,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'zero-dispatch phone storage failure unlocks deletion preview for a fresh confirmation',
    (tester) async {
      var deletes = 0;
      final api = recordedCleanupApi((request) async {
        if (request.url.path.endsWith('/action-capabilities')) {
          return cleanupJson(logActionCapabilities());
        }
        if (request.url.path.endsWith('/capabilities')) {
          return cleanupJson(cleanupCapabilities());
        }
        if (request.url.path.endsWith('/preview')) {
          return cleanupJson(cleanupPreview(count: 1));
        }
        deletes++;
        throw StateError('must not dispatch');
      }, store: BrokenLogStore());
      addTearDown(api.close);
      final manager = recordedCleanupManager(api);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelLogCleanupView(
            manager: manager,
            files: logSelection,
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('确认清理'));
      await tapScriptControl(tester, find.text('确认清理'));
      await tester.pump(const Duration(milliseconds: 350));
      await tapScriptControl(tester, find.text('确认删除'));
      await pumpUntilFound(tester, find.text('手机操作记录保存失败，未提交操作'));
      expect(manager.recovery.operations, isEmpty);
      expect(find.text('确认清理').hitTestable(), findsOneWidget);
      expect(deletes, 0);
    },
  );
}
