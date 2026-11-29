import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_task_editor_view.dart';
import 'package:fls_for_android/models/panel_task_draft.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_tasks_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationResponse, requestId;
import 'panel_task_save_recovery_test.dart' show taskSaveReceipt;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

http.Response _json(Object? body, [int status = 200]) =>
    utf8Response(jsonEncode(body), status);
http.Response _options() =>
    _json({'ok': true, 'collections': [], 'proxies': [], 'notifications': []});
PanelTaskDraft _draft() => PanelTaskDraft.fromTask({
  'name': 'Private task',
  'command': 'python private.py',
  'enabled': true,
  'env': {'SECRET': 'private-value'},
  'updated_at': 'revision-1',
});

Future<void> _background(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
}

Future<void> _resume(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump();
}

void main() {
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final surface in ['records', 'editor']) {
    for (final brightness in Brightness.values) {
      for (final size in [
        const Size(320, 640),
        const Size(360, 640),
        const Size(900, 360),
        const Size(1280, 720),
      ]) {
        testWidgets(
          'task save $surface ${brightness.name} ${size.width} renders original save and reload separately',
          (tester) async {
            const store = SharedPanelActionStore();
            if (surface == 'records') {
              await tester.runAsync(
                () => store.add(actionRecord(kind: 'task_save')),
              );
            }
            var id = requestId;
            final mutations = <String>[];
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: store,
              client: panelMockClient((request) async {
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                if (request.url.path == '/api/tasks/form-options') {
                  return _options();
                }
                if (request.url.path == '/api/task-save/capabilities') {
                  return _json({'ok': true, 'task_save_receipts': 1});
                }
                if (request.method != 'GET') {
                  id =
                      (jsonDecode(request.body) as Map)['request_id'] as String;
                  mutations.add(request.method);
                  return _json({'ok': false, 'msg': 'Lost response'}, 503);
                }
                expectSync(request.url.path, '/api/task/save-requests/$id');
                return _json({
                  'ok': true,
                  'receipt': taskSaveReceipt(
                    action: 'edit',
                    id: id,
                    reload: 'failed',
                    code: 'reload_failed',
                  ),
                });
              }),
            );
            addTearDown(api.close);
            final key = await mountScriptLayout(
              tester,
              size,
              brightness,
              surface == 'records'
                  ? PanelActionRecoveryView(
                      manager: PanelActionRecoveryManager(api, store),
                      onUnauthorized: (_) async {},
                    )
                  : PanelTaskEditorView(
                      manager: PanelTasksManager(api),
                      taskId: 'daily',
                      initial: _draft(),
                      onUnauthorized: (_) async {},
                    ),
            );
            if (surface == 'records') {
              await pumpUntilFound(tester, find.text('任务新建或编辑'));
              await tapScriptControl(tester, find.byTooltip('查询原请求'));
            } else {
              await pumpUntilFound(tester, find.text('任务名称'));
              await tapScriptControl(tester, find.text('保存任务'));
              await pumpUntilFound(tester, find.text('查询原保存结果'));
              await pumpUntilFound(tester, find.text('Lost response'));
              await tapScriptControl(tester, find.text('查询原保存结果'));
            }
            await pumpUntilFound(tester, find.text('原次调度器重载失败'));
            await revealScriptControl(tester, find.text('原回执不代表当前任务内容或调度器状态'));
            expect(find.text('保存任务'), findsNothing);
            expect(mutations, hasLength(surface == 'records' ? 0 : 1));
            await captureScriptLayout(
              tester,
              key,
              'task-save-recovery-$surface-${brightness.name}-${size.width.toInt()}-result',
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final action in ['create', 'edit']) {
    for (final operation in ['save', 'query']) {
      for (final interruption in ['background', 'replace', 'dispose']) {
        for (final status in [200, 401]) {
          testWidgets(
            '$action $operation old$status after $interruption cannot pop render or expire replacement',
            (tester) async {
              const store = SharedPanelActionStore();
              final reply = Completer<http.Response>();
              final entered = Completer<void>();
              var id = requestId;
              var unauthorized = 0;
              var mutations = 0;
              final api = PanelApiClient(
                baseUrl: 'https://fls.example',
                actionStore: store,
                client: panelMockClient((request) async {
                  if (request.url.path.endsWith('/installation')) {
                    return installationResponse();
                  }
                  if (request.url.path == '/api/tasks/form-options') {
                    return _options();
                  }
                  if (request.url.path == '/api/task-save/capabilities') {
                    return _json({'ok': true, 'task_save_receipts': 1});
                  }
                  if (request.method != 'GET') {
                    mutations++;
                    id =
                        (jsonDecode(request.body) as Map)['request_id']
                            as String;
                    if (operation == 'save') {
                      entered.complete();
                      return reply.future;
                    }
                    return _json({'ok': false, 'msg': 'Lost response'}, 503);
                  }
                  expectSync(request.url.path, '/api/task/save-requests/$id');
                  entered.complete();
                  return reply.future;
                }),
              );
              addTearDown(api.close);
              final replacementApi = PanelApiClient(
                baseUrl: 'https://replacement.example',
                actionStore: store,
                client: panelMockClient((request) async => _options()),
              );
              addTearDown(replacementApi.close);
              final manager = ValueNotifier(PanelTasksManager(api));
              addTearDown(manager.dispose);
              await tester.pumpWidget(
                MaterialApp(
                  home: ValueListenableBuilder<PanelTasksManager>(
                    valueListenable: manager,
                    builder: (_, value, child) => PanelTaskEditorView(
                      key: const ValueKey('editor'),
                      manager: value,
                      taskId: action == 'edit' ? 'daily' : null,
                      initial: _draft(),
                      onUnauthorized: (_) async {
                        unauthorized++;
                      },
                    ),
                  ),
                ),
              );
              await pumpUntilFound(tester, find.text('任务名称'));
              await tester.tap(find.text('保存任务'));
              if (operation == 'query') {
                await pumpUntilFound(tester, find.text('Lost response'));
                await tester.tap(find.text('查询原保存结果'));
              }
              await pumpUntil(tester, () => entered.isCompleted);
              if (interruption == 'background') {
                await _background(tester);
                expect(find.text('Private task'), findsNothing);
                await _resume(tester);
              } else if (interruption == 'replace') {
                manager.value = PanelTasksManager(replacementApi);
                await pumpUntilFound(tester, find.text('任务名称'));
              } else {
                await tester.pumpWidget(const SizedBox.shrink());
              }
              reply.complete(
                _json(
                  status == 200
                      ? {
                          'ok': true,
                          'created': true,
                          'changed': true,
                          'receipt': taskSaveReceipt(action: action, id: id),
                        }
                      : {'ok': false},
                  status,
                ),
              );
              await tester.runAsync(() async {
                await Future<void>.delayed(Duration.zero);
              });
              await tester.pump();
              expect(unauthorized, 0);
              expect(mutations, 1);
              expect(find.text('原任务已保存'), findsNothing);
              if (interruption == 'replace') {
                expect(find.text('保存任务'), findsOneWidget);
              }
              expect(
                (await tester.runAsync(() => store.load(api.panelId)))!,
                hasLength(1),
              );
              expect(tester.takeException(), isNull);
            },
          );
        }
      }
    }
  }

  testWidgets(
    'reload confirmation expires after brief background without another save or reload',
    (tester) async {
      var id = requestId;
      var reloads = 0, saves = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path == '/api/tasks/form-options') return _options();
          if (request.url.path == '/api/task-save/capabilities') {
            return _json({'ok': true, 'task_save_receipts': 1});
          }
          if (request.url.path == '/api/scheduler/reload') {
            reloads++;
            return _json({'ok': true});
          }
          if (request.method != 'GET') {
            saves++;
            id = (jsonDecode(request.body) as Map)['request_id'] as String;
            return _json({'ok': false}, 503);
          }
          return _json({
            'ok': true,
            'receipt': taskSaveReceipt(
              id: id,
              reload: 'failed',
              code: 'reload_failed',
            ),
          });
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelTaskEditorView(
            manager: PanelTasksManager(api),
            initial: _draft(),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('任务名称'));
      await tester.tap(find.text('保存任务'));
      await pumpUntilFound(tester, find.text('查询原保存结果'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查询原保存结果'));
      await pumpUntilFound(tester, find.text('核对并重载调度器'));
      await tester.tap(find.text('核对并重载调度器'));
      await pumpUntilFound(tester, find.text('重新加载当前调度器？'));
      await _background(tester);
      await _resume(tester);
      await tester.tap(find.text('重新加载'));
      await tester.pumpAndSettle();
      expect(reloads, 0);
      expect(saves, 1);
      expect(find.text('原任务已保存'), findsNothing);
    },
  );
}
