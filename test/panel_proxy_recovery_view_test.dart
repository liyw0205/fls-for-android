import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_proxy_view.dart';
import 'package:fls_for_android/models/panel_proxy.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_proxy_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationResponse, requestId;
import 'panel_proxy_manager_test.dart' show proxyFixture, proxyPageFixture;
import 'panel_proxy_recovery_test.dart' show proxyReceipt;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

void main() {
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in ['new', 'edit', 'toggle', 'delete']) {
    final label = switch (action) {
      'new' => '新增代理',
      'edit' => '编辑代理',
      'toggle' => '切换代理启用状态',
      _ => '删除代理',
    };
    for (final brightness in Brightness.values) {
      for (final size in [
        const Size(320, 640),
        const Size(360, 640),
        const Size(900, 360),
        const Size(1280, 720),
      ]) {
        testWidgets(
          'proxy $action ${brightness.name} ${size.width} original result and removal',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'proxy_config')),
            );
            final calls = <http.Request>[];
            var complete = false;
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: store,
              client: panelMockClient((request) async {
                calls.add(request);
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                expect(
                  request.url.path,
                  '/api/proxy/action-requests/$requestId',
                );
                return utf8Response(
                  jsonEncode({
                    'ok': true,
                    'receipt': proxyReceipt(action, complete: complete),
                  }),
                  200,
                );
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
            await pumpUntilFound(tester, find.text('代理配置操作'));
            expect(calls, isEmpty);
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            await pumpUntilFound(tester, find.text('结果仍未知'));
            await revealScriptControl(tester, find.text(label));
            await revealScriptControl(tester, find.text('原回执不代表当前代理配置'));
            await captureScriptLayout(
              tester,
              key,
              'proxy-$action-recovery-${brightness.name}-${size.width.toInt()}-unknown',
            );
            expect(find.text('重试原提交'), findsNothing);
            complete = true;
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            await pumpUntilFound(tester, find.text('已读取最终回执'));
            await revealScriptControl(tester, find.text('原操作已保存'));
            await captureScriptLayout(
              tester,
              key,
              'proxy-$action-recovery-${brightness.name}-${size.width.toInt()}-complete',
            );
            await tapScriptControl(tester, find.byTooltip('移除手机记录'));
            await tester.pumpAndSettle();
            await captureScriptLayout(
              tester,
              key,
              'proxy-$action-recovery-${brightness.name}-${size.width.toInt()}-remove',
            );
            await tapScriptControl(tester, find.text('取消'));
            await tester.pumpAndSettle();
            expect(
              await tester.runAsync(() => store.load(api.panelId)),
              hasLength(1),
            );
            await tapScriptControl(tester, find.byTooltip('移除手机记录'));
            await tester.pumpAndSettle();
            await tapScriptControl(tester, find.text('移除'));
            await pumpUntilFound(tester, find.text('暂无操作记录'));
            expect(
              await tester.runAsync(() => store.load(api.panelId)),
              isEmpty,
            );
            expect(calls.every((r) => r.method == 'GET'), true);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final status in [200, 401]) {
    for (final transition in ['background', 'dispose']) {
      testWidgets('proxy ignores late HTTP $status after $transition', (
        tester,
      ) async {
        const store = SharedPanelActionStore();
        await tester.runAsync(
          () => store.add(actionRecord(kind: 'proxy_config')),
        );
        final late = Completer<http.Response>();
        var queries = 0, unauthorized = 0;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            queries++;
            return late.future;
          }),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelActionRecoveryView(
              manager: PanelActionRecoveryManager(api, store),
              onUnauthorized: (_) async {
                unauthorized++;
              },
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('代理配置操作'));
        await tester.tap(find.byTooltip('查询原请求'));
        await pumpUntil(tester, () => queries == 1);
        if (transition == 'dispose') {
          await tester.pumpWidget(const MaterialApp(home: SizedBox()));
        } else {
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
          }
        }
        late.complete(
          utf8Response(
            jsonEncode(
              status == 200
                  ? {'ok': true, 'receipt': proxyReceipt('edit')}
                  : {'ok': false},
            ),
            status,
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        expect(unauthorized, 0);
        expect(find.text('原操作已保存'), findsNothing);
        if (transition == 'background') {
          for (final state in [
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
          }
          await tester.pumpAndSettle();
        }
        expect(queries, 1);
        expect(
          await tester.runAsync(() => store.load(api.panelId)),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'proxy editor lost save uses indexed receipt and never offers replay',
    (tester) async {
      const store = SharedPanelActionStore();
      var posts = 0, queries = 0;
      String? id;
      var complete = false;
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
            return utf8Response('{"ok":false}', 503);
          }
          if (request.url.path.startsWith('/api/proxy/action-requests/')) {
            queries++;
            expect(request.url.path, '/api/proxy/action-requests/$id');
            return utf8Response(
              jsonEncode({
                'ok': true,
                'receipt': {
                  ...proxyReceipt('edit', complete: complete),
                  'request_id': id,
                },
              }),
              200,
            );
          }
          expect(request.url.path.startsWith('/api/proxy/settings'), true);
          return utf8Response(
            jsonEncode(
              request.url.path.endsWith('/p')
                  ? {'ok': true, 'proxy': proxyFixture()}
                  : proxyPageFixture(proxyFixture()),
            ),
            200,
          );
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelProxyView(
            manager: PanelProxyManager(api),
            recovery: PanelProxyRecovery(),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('Alpha'));
      await tester.tap(find.text('Alpha'));
      await pumpUntilFound(tester, find.text('编辑代理'));
      final name = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == '代理名称',
      );
      await tester.enterText(name, 'private-edited');
      tester.testTextInput.hide();
      await tapScriptControl(tester, find.text('保存代理'));
      await pumpUntilFound(tester, find.text('确认保存'));
      await tapScriptControl(tester, find.text('确认保存'));
      await pumpUntilFound(tester, find.text('原提交结果仍未知，暂不能再次保存'));
      expect(find.text('重试原提交'), findsNothing);
      expect(
        await tester.runAsync(() => store.load(api.panelId)),
        hasLength(1),
      );
      complete = true;
      await tapScriptControl(tester, find.text('查询原提交'));
      await pumpUntilFound(tester, find.text('原代理操作已完成，请核对当前代理配置'));
      expect(find.text('原提交已保存，此后配置有变化'), findsNothing);
      expect(posts, 1);
      expect(queries, 2);
      expect(tester.takeException(), isNull);
    },
  );
}
