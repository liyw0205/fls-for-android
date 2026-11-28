import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_test_http.dart';
import 'panel_action_recovery_test.dart'
    show actionRecord, installationResponse, actionReceiptResponse;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'task configuration receipt shows saved state and cleanup without revealing input',
    (tester) async {
      await tester.runAsync(
        () => SharedPanelActionStore().add(actionRecord(kind: 'task_config')),
      );
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        client: panelMockClient((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          return utf8Response(
            jsonEncode({
              'ok': true,
              'receipt': {
                'kind': 'task_config',
                'request_id': actionRecord().requestId,
                'state': 'recorded',
                'saved': true,
                'cleanup_required': true,
                'results': [
                  {'target_id': 'task-a', 'status': 'succeeded'},
                ],
              },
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
      await pumpUntilFound(tester, find.text('保存任务配置'));
      await tester.tap(find.byTooltip('查询原请求'));
      await pumpUntilFound(tester, find.text('原操作已保存'));
      expect(find.text('原回执记录临时文件清理待处理，请先核对面板状态'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reconstructed records show original GET results at narrow width and large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() => SharedPanelActionStore().add(actionRecord()));
      final calls = <String>[];
      final api = PanelApiClient(
        baseUrl: 'https://fls.example/',
        client: panelMockClient((request) async {
          calls.add(request.method);
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          return actionReceiptResponse();
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: PanelActionRecoveryView(
            manager: PanelActionRecoveryManager(
              api,
              const SharedPanelActionStore(),
            ),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('待核对'));
      expect(calls, isEmpty);
      await tester.tap(find.byTooltip('查询原请求'));
      await pumpUntilFound(tester, find.text('已读取最终回执'));
      expect(calls, ['GET', 'GET']);
      expect(find.text('task-a · 已完成'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '401 preserves stored records and returns to panel authentication',
    (tester) async {
      await tester.runAsync(() => SharedPanelActionStore().add(actionRecord()));
      var expired = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        client: panelMockClient((request) async {
          expect(request.method, 'GET');
          return utf8Response(jsonEncode({'ok': false}), 401);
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
              expired++;
            },
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('待核对'));
      await tester.tap(find.byTooltip('查询原请求'));
      await pumpUntil(tester, () => expired == 1);
      final records = await tester.runAsync(
        () => SharedPanelActionStore().load(api.panelId),
      );
      expect(records, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );
}
