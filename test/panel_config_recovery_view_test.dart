import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationResponse;
import 'panel_config_recovery_test.dart' show configReceipt;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

void main() {
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final kind in ['config_save', 'config_apply']) {
    final label = kind == 'config_save' ? '保存应用配置' : '应用已保存配置';
    for (final brightness in Brightness.values) {
      for (final size in [
        const Size(320, 640),
        const Size(360, 640),
        const Size(900, 360),
        const Size(1280, 720),
      ]) {
        testWidgets(
          '$kind ${brightness.name} ${size.width} separates saved and applied results',
          (tester) async {
            final record = actionRecord(kind: kind);
            await tester.runAsync(() => SharedPanelActionStore().add(record));
            final calls = <http.Request>[];
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              client: panelMockClient((request) async {
                calls.add(request);
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                return utf8Response(
                  jsonEncode({
                    'ok': true,
                    'receipt': configReceipt(
                      kind: kind,
                      applied: 'unknown',
                      reauth: kind == 'config_save',
                    ),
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
                manager: PanelActionRecoveryManager(
                  api,
                  const SharedPanelActionStore(),
                ),
                onUnauthorized: (_) async {},
              ),
            );
            await pumpUntilFound(tester, find.text(label));
            expect(calls, isEmpty);
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            await pumpUntilFound(tester, find.text('结果仍未知'));
            final savedText = kind == 'config_save'
                ? '原操作已保存'
                : '本次仅应用此前已保存的配置';
            await revealScriptControl(tester, find.text(savedText));
            await captureScriptLayout(
              tester,
              key,
              '$kind-recovery-${brightness.name}-${size.width.toInt()}-saved',
            );
            await revealScriptControl(tester, find.text('原配置应用结果未知'));
            if (kind == 'config_save') {
              await revealScriptControl(
                tester,
                find.text('原提交涉及认证变更，请使用当前凭据核对'),
              );
            }
            await captureScriptLayout(
              tester,
              key,
              '$kind-recovery-${brightness.name}-${size.width.toInt()}-applied',
            );
            expect(find.text('原配置应用已完成'), findsNothing);
            if (kind == 'config_apply') {
              expect(find.text('原操作已保存'), findsNothing);
            }
            expect(calls.every((r) => r.method == 'GET'), true);
            await tapScriptControl(tester, find.byTooltip('移除手机记录'));
            await tester.pumpAndSettle();
            await captureScriptLayout(
              tester,
              key,
              '$kind-recovery-${brightness.name}-${size.width.toInt()}-remove',
            );
            await tapScriptControl(tester, find.text('取消'));
            await tester.pumpAndSettle();
            expect(
              await tester.runAsync(
                () => SharedPanelActionStore().load(api.panelId),
              ),
              hasLength(1),
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
    for (final applied in ['succeeded', 'failed']) {
      testWidgets('$kind original $applied is explicit without apply command', (
        tester,
      ) async {
        final record = actionRecord(kind: kind);
        await tester.runAsync(() => SharedPanelActionStore().add(record));
        final calls = <http.Request>[];
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          client: panelMockClient((request) async {
            calls.add(request);
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            return utf8Response(
              jsonEncode({
                'ok': true,
                'receipt': configReceipt(kind: kind, applied: applied),
              }),
              200,
            );
          }),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelActionRecoveryView(
              manager: PanelActionRecoveryManager(
                api,
                const SharedPanelActionStore(),
              ),
              onUnauthorized: (_) async {},
            ),
          ),
        );
        await pumpUntilFound(tester, find.text(label));
        await tester.tap(find.byTooltip('查询原请求'));
        await pumpUntilFound(
          tester,
          find.text(applied == 'succeeded' ? '原配置应用已完成' : '原配置应用失败'),
        );
        expect(find.text('已读取最终回执'), findsOneWidget);
        expect(calls.every((r) => r.method == 'GET'), true);
        expect(find.text('重新应用'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
    for (final status in [200, 401]) {
      testWidgets('$kind ignores late HTTP $status after background', (
        tester,
      ) async {
        final record = actionRecord(kind: kind);
        await tester.runAsync(() => SharedPanelActionStore().add(record));
        final late = Completer<http.Response>();
        var queries = 0;
        var unauthorized = 0;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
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
              manager: PanelActionRecoveryManager(
                api,
                const SharedPanelActionStore(),
              ),
              onUnauthorized: (_) async {
                unauthorized++;
              },
            ),
          ),
        );
        await pumpUntilFound(tester, find.text(label));
        await tester.tap(find.byTooltip('查询原请求'));
        await pumpUntil(tester, () => queries == 1);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        late.complete(
          utf8Response(
            jsonEncode(
              status == 200
                  ? {'ok': true, 'receipt': configReceipt(kind: kind)}
                  : {'ok': false},
            ),
            status,
          ),
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump();
        expect(find.text('原配置应用已完成'), findsNothing);
        expect(unauthorized, 0);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(
          await tester.runAsync(
            () => SharedPanelActionStore().load(api.panelId),
          ),
          hasLength(1),
        );
        expect(queries, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
