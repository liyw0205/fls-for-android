import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_log_cleanup_view.dart';
import 'package:fls_for_android/services/panel_log_cleanup_manager.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_log_cleanup_fixtures.dart';
import 'panel_log_cleanup_recovery_test.dart'
    show
        recordedCleanupApi,
        recordedCleanupManager,
        logSelection,
        logOriginal,
        logActionCapabilities;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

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
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final stage in ['capability', 'delete']) {
    for (final status in [200, 401]) {
      for (final interruption in [
        'background',
        'replace',
        'dispose',
        'cover',
      ]) {
        testWidgets(
          '$stage late $status after $interruption never replays or expires current page',
          (tester) async {
            final response = Completer<http.Response>();
            var waiting = false, writes = 0, expired = 0;
            String? submitted;
            final api = recordedCleanupApi((request) async {
              if (request.url.path.endsWith('/action-capabilities')) {
                if (stage == 'capability') {
                  waiting = true;
                  return response.future;
                }
                return cleanupJson(logActionCapabilities());
              }
              if (request.url.path.endsWith('/capabilities')) {
                return cleanupJson(cleanupCapabilities());
              }
              if (request.url.path.endsWith('/preview')) {
                return cleanupJson(cleanupPreview(count: 1));
              }
              expect(request.url.path, cleanupPath);
              writes++;
              submitted =
                  (jsonDecode(request.body) as Map)['request_id'] as String;
              waiting = true;
              return response.future;
            });
            addTearDown(api.close);
            Widget page(PanelLogCleanupManager manager) => PanelLogCleanupView(
              manager: manager,
              files: logSelection,
              onUnauthorized: (_) async {
                expired++;
              },
            );
            final manager = recordedCleanupManager(api);
            final child = ValueNotifier<Widget>(page(manager));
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
            await pumpUntilFound(tester, find.text('确认清理'));
            await tapScriptControl(tester, find.text('确认清理'));
            await tester.pump(const Duration(milliseconds: 350));
            await tapScriptControl(tester, find.text('确认删除'));
            await pumpUntil(tester, () => waiting);
            if (interruption == 'background') {
              _background(tester);
            } else if (interruption == 'replace') {
              child.value = page(recordedCleanupManager(api));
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
            response.complete(
              cleanupJson(
                status == 401
                    ? {'msg': 'late expired'}
                    : stage == 'capability'
                    ? logActionCapabilities()
                    : {
                        'ok': true,
                        'receipt': logOriginal(
                          id: submitted!,
                          cleanupId: submitted,
                          status: 'completed',
                          code: 'delete_finished',
                          counts: const {
                            'deleted': 1,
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
              () => Future<void>.delayed(const Duration(milliseconds: 30)),
            );
            await tester.pump();
            if (interruption == 'background') await _resume(tester);
            if (interruption == 'cover') {
              expect(find.text('independent route'), findsOneWidget);
              navigator.currentState!.pop();
              await tester.pump(const Duration(milliseconds: 350));
            }
            expect(expired, 0);
            expect(writes, stage == 'delete' ? 1 : 0);
            expect(find.text('原次清理已完成记录'), findsNothing);
            final saved = await tester.runAsync(
              () => const SharedPanelActionStore().load(api.panelId),
            );
            expect(saved!.length, stage == 'delete' ? 1 : 0);
            if (stage == 'delete') {
              expect(manager.recovery.operations.single.requestId, submitted);
            } else {
              expect(manager.recovery.operations, isEmpty);
            }
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }
}
