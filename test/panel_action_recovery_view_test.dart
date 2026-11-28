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
