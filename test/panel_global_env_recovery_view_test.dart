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
import 'panel_global_env_recovery_test.dart' show envReceipt;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

void main() {
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(360, 640),
      const Size(900, 360),
      const Size(1280, 720),
    ]) {
      testWidgets(
        'env recovery ${brightness.name} ${size.width} query and remove confirmation',
        (tester) async {
          final record = actionRecord(kind: 'global_env');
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
                  'receipt': envReceipt(action: 'replace'),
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
          await pumpUntilFound(tester, find.text('全局变量操作'));
          expect(calls, isEmpty);
          expect(find.text(record.requestId), findsOneWidget);
          await tapScriptControl(tester, find.byTooltip('查询原请求'));
          await pumpUntilFound(tester, find.text('原操作已保存'));
          await revealScriptControl(tester, find.text('变更 2 项，跳过 1 项'));
          await captureScriptLayout(
            tester,
            key,
            'env-recovery-${brightness.name}-${size.width.toInt()}-completed',
          );
          expect(find.text('替换全部变量'), findsOneWidget);
          expect(calls.map((call) => call.method), ['GET', 'GET']);
          expect(
            calls.last.url.path,
            '/api/env/action-requests/${record.requestId}',
          );
          await tapScriptControl(tester, find.byTooltip('移除手机记录'));
          await tester.pumpAndSettle();
          await captureScriptLayout(
            tester,
            key,
            'env-recovery-${brightness.name}-${size.width.toInt()}-remove',
          );
          await tapScriptControl(tester, find.text('取消'));
          await tester.pumpAndSettle();
          expect(
            await tester.runAsync(
              () => SharedPanelActionStore().load(api.panelId),
            ),
            hasLength(1),
          );
          await tapScriptControl(tester, find.byTooltip('移除手机记录'));
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.text('移除'));
          await pumpUntilFound(tester, find.text('暂无操作记录'));
          expect(calls, hasLength(2));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final status in [200, 401, 404, 503]) {
    testWidgets(
      'env recovery HTTP $status retains unknown record without retry command',
      (tester) async {
        final record = actionRecord(kind: 'global_env');
        await tester.runAsync(() => SharedPanelActionStore().add(record));
        var unauthorized = 0;
        final calls = <http.Request>[];
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          client: panelMockClient((request) async {
            calls.add(request);
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            return utf8Response(
              jsonEncode(
                status == 200
                    ? {'ok': true, 'receipt': envReceipt(completed: false)}
                    : {'ok': false},
              ),
              status,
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
              onUnauthorized: (_) async {
                unauthorized++;
              },
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('全局变量操作'));
        await tester.tap(find.byTooltip('查询原请求'));
        await pumpUntil(
          tester,
          () => status == 401
              ? unauthorized == 1
              : find
                    .textContaining(
                      status == 200
                          ? '结果仍未知'
                          : status == 404
                          ? '未找到原回执，操作结果仍未知，请核对面板状态'
                          : 'HTTP 503',
                    )
                    .evaluate()
                    .isNotEmpty,
        );
        expect(calls.every((call) => call.method == 'GET'), isTrue);
        expect(
          await tester.runAsync(
            () => SharedPanelActionStore().load(api.panelId),
          ),
          hasLength(1),
        );
        expect(find.text('原操作已保存'), findsNothing);
        expect(find.text('变更 2 项，跳过 1 项'), findsNothing);
        expect(find.textContaining('重试原提交'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
