import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_notify_view.dart';
import 'package:fls_for_android/models/panel_notify.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_notify_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationResponse, requestId;
import 'panel_notify_recovery_test.dart' show notifyReceipt;
import 'panel_notify_test.dart'
    show notifySchemaFixture, notifyPageFixture, notifyItemFixture;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

http.Response _json(Object? value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);

Future<void> _lifecycle(WidgetTester tester, bool active) async {
  for (final state
      in active
          ? [
              AppLifecycleState.hidden,
              AppLifecycleState.inactive,
              AppLifecycleState.resumed,
            ]
          : [
              AppLifecycleState.inactive,
              AppLifecycleState.hidden,
              AppLifecycleState.paused,
            ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
}

void main() {
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in ['default', 'edit']) {
    for (final brightness in Brightness.values) {
      for (final size in [
        const Size(320, 640),
        const Size(360, 640),
        const Size(900, 360),
        const Size(1280, 720),
      ]) {
        testWidgets(
          'notification recovery $action ${brightness.name} ${size.width} preserves history and removal',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'notify_config')),
            );
            final calls = <http.Request>[];
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: store,
              client: panelMockClient((request) async {
                calls.add(request);
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                expectSync(
                  request.url.path,
                  '/api/notify/action-requests/$requestId',
                );
                return _json({
                  'ok': true,
                  'receipt': notifyReceipt(
                    action,
                    complete: action == 'default',
                  ),
                });
              }),
            );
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
            await pumpUntilFound(tester, find.text('通知配置操作'));
            expect(calls, isEmpty);
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            await pumpUntilFound(
              tester,
              find.text(action == 'default' ? '已读取最终回执' : '结果仍未知'),
            );
            await revealScriptControl(tester, find.text('原回执不代表当前通知配置'));
            expect(
              find.text(action == 'default' ? '保存默认通知渠道选择' : '编辑通知渠道'),
              findsOneWidget,
            );
            expect(
              find.text('原操作已保存'),
              action == 'default' ? findsOneWidget : findsNothing,
            );
            expect(find.textContaining('private'), findsNothing);
            await captureScriptLayout(
              tester,
              key,
              'notify-recovery-$action-${brightness.name}-${size.width.toInt()}-result',
            );
            await tapScriptControl(tester, find.byTooltip('移除手机记录'));
            await tester.pumpAndSettle();
            await captureScriptLayout(
              tester,
              key,
              'notify-recovery-$action-${brightness.name}-${size.width.toInt()}-remove',
            );
            await tapScriptControl(tester, find.text('取消'));
            await tester.pumpAndSettle();
            expect(
              await tester.runAsync(() => store.load(api.panelId)),
              hasLength(1),
            );
            expect(calls.every((request) => request.method == 'GET'), true);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final surface in ['records', 'list']) {
    for (final status in [200, 401]) {
      for (final transition in ['background', 'dispose', 'manager']) {
        testWidgets(
          '$surface ignores late notification $status after $transition',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'notify_config')),
            );
            final pending = PanelNotifyRecovery()..requestId = requestId;
            final late = Completer<http.Response>();
            var queries = 0, unauthorized = 0;
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: store,
              client: panelMockClient((request) async {
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                if (request.url.path.endsWith('/schema')) {
                  return _json(notifySchemaFixture());
                }
                if (request.url.path == '/api/notify/settings') {
                  return _json(notifyPageFixture());
                }
                queries++;
                return late.future;
              }),
            );
            addTearDown(api.close);
            Widget view(PanelApiClient client) => surface == 'records'
                ? PanelActionRecoveryView(
                    manager: PanelActionRecoveryManager(client, store),
                    onUnauthorized: (_) async {
                      unauthorized++;
                    },
                  )
                : PanelNotifyView(
                    manager: PanelNotifyManager(client),
                    recovery: pending,
                    onUnauthorized: (_) async {
                      unauthorized++;
                    },
                  );
            await tester.pumpWidget(MaterialApp(home: view(api)));
            await pumpUntilFound(
              tester,
              surface == 'records' ? find.text('通知配置操作') : find.text('查询原通知提交'),
            );
            await tapScriptControl(
              tester,
              surface == 'records'
                  ? find.byTooltip('查询原请求')
                  : find.text('查询原通知提交'),
            );
            await pumpUntil(tester, () => queries == 1);
            if (transition == 'dispose') {
              await tester.pumpWidget(const MaterialApp(home: SizedBox()));
            } else if (transition == 'background') {
              await _lifecycle(tester, false);
            } else {
              final replacement = PanelApiClient(
                baseUrl: 'https://fls.example',
                actionStore: store,
                client: panelMockClient((request) async {
                  if (request.url.path.endsWith('/schema')) {
                    return _json(notifySchemaFixture());
                  }
                  return _json(notifyPageFixture());
                }),
              );
              addTearDown(replacement.close);
              await tester.pumpWidget(MaterialApp(home: view(replacement)));
            }
            late.complete(
              _json({
                'ok': status == 200,
                'receipt': notifyReceipt('default'),
              }, status),
            );
            if (surface == 'list' && transition == 'manager') {
              await pumpUntilFound(tester, find.text('Alpha'));
            }
            await tester.pumpAndSettle();
            expect(unauthorized, 0);
            expect(pending.requestId, requestId);
            expect(find.text('已读取最终回执'), findsNothing);
            expect(find.text('原通知配置已保存，请以当前列表为准'), findsNothing);
            expect(
              await tester.runAsync(() => store.load(api.panelId)),
              hasLength(1),
            );
            if (transition == 'background') await _lifecycle(tester, true);
            await tester.pumpWidget(const MaterialApp(home: SizedBox()));
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets(
    'notification list shows historical save without inventing current changes',
    (tester) async {
      const store = SharedPanelActionStore();
      await tester.runAsync(
        () => store.add(actionRecord(kind: 'notify_config')),
      );
      final pending = PanelNotifyRecovery()..requestId = requestId;
      final calls = <http.Request>[];
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          calls.add(request);
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path.endsWith('/schema')) {
            return _json(notifySchemaFixture());
          }
          if (request.url.path.contains('/action-requests/')) {
            return _json({'ok': true, 'receipt': notifyReceipt('default')});
          }
          return _json(notifyPageFixture());
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelNotifyView(
            manager: PanelNotifyManager(api),
            recovery: pending,
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('查询原通知提交'));
      await tapScriptControl(tester, find.text('查询原通知提交'));
      await pumpUntilFound(tester, find.text('原通知配置已保存，请以当前列表为准'));
      expect(pending.requestId, isNull);
      expect(find.textContaining('此后配置有变化'), findsNothing);
      expect(calls.every((request) => request.method == 'GET'), true);
    },
  );

  for (final outcome in [
    'completed',
    'unknown',
    'background-200',
    'background-401',
  ]) {
    testWidgets('notification editor recovers $outcome without saving twice', (
      tester,
    ) async {
      const store = SharedPanelActionStore();
      final pending = PanelNotifyRecovery();
      final late = Completer<http.Response>();
      String? id;
      var posts = 0, queries = 0, unauthorized = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.method == 'POST') {
            posts++;
            id = (jsonDecode(request.body) as Map)['request_id'] as String;
            throw http.ClientException('lost saved response');
          }
          if (request.url.path.contains('/action-requests/')) {
            queries++;
            expectSync(request.url.path, '/api/notify/action-requests/$id');
            if (outcome.startsWith('background')) return late.future;
            return _json({
              'ok': true,
              'receipt': {
                ...notifyReceipt('edit', complete: outcome == 'completed'),
                'request_id': id,
              },
            });
          }
          if (request.url.path.endsWith('/schema')) {
            return _json(notifySchemaFixture());
          }
          if (request.url.path.endsWith('/settings/n')) {
            return _json({'ok': true, 'item': notifyItemFixture()});
          }
          return _json(notifyPageFixture());
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelNotifyView(
            manager: PanelNotifyManager(api),
            recovery: pending,
            onUnauthorized: (_) async {
              unauthorized++;
            },
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('Alpha'));
      await tapScriptControl(tester, find.text('Alpha'));
      final field = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == '通知名称',
      );
      await pumpUntilFound(tester, field);
      await tester.pumpAndSettle();
      await tester.enterText(field, 'private-editor-draft');
      await tapScriptControl(tester, find.text('保存通知'));
      await tester.pumpAndSettle();
      await tapScriptControl(tester, find.text('确认保存'));
      await pumpUntilFound(tester, find.text('查询原通知提交').last);
      await tester.pumpAndSettle();
      expect(pending.requestId, id);
      expect(
        await tester.runAsync(() => store.load(api.panelId)),
        hasLength(1),
      );
      await tapScriptControl(tester, find.text('查询原通知提交').last);
      await pumpUntil(tester, () => queries == 1);
      if (outcome.startsWith('background')) {
        await _lifecycle(tester, false);
        final status = outcome.endsWith('401') ? 401 : 200;
        late.complete(
          _json({
            'ok': status == 200,
            'receipt': {...notifyReceipt('edit'), 'request_id': id},
          }, status),
        );
        await tester.pumpAndSettle();
        await _lifecycle(tester, true);
        await tester.pumpAndSettle();
        expect(pending.requestId, id);
        expect(find.text('编辑通知'), findsOneWidget);
      } else if (outcome == 'unknown') {
        await pumpUntilFound(tester, find.text('原提交结果仍未知，暂不能再次保存'));
        expect(pending.requestId, id);
        expect(find.text('保存通知'), findsNothing);
      } else {
        await pumpUntil(tester, () => find.text('编辑通知').evaluate().isEmpty);
        expect(pending.requestId, isNull);
      }
      expect(posts, 1);
      expect(unauthorized, 0);
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      expect(tester.takeException(), isNull);
    });
  }
}
