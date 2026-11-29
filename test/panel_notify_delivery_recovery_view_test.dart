import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_notify_deliveries_view.dart';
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
import 'panel_notify_delivery_recovery_test.dart' show deliveryReceipt;
import 'panel_notify_deliveries_test.dart'
    show deliveryFixture, read, requestFixture;
import 'panel_notify_test.dart' show notifySchemaFixture;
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
  for (final surface in ['records', 'detail']) {
    for (final brightness in Brightness.values) {
      for (final size in [
        const Size(320, 640),
        const Size(360, 640),
        const Size(900, 360),
        const Size(1280, 720),
      ]) {
        testWidgets(
          'delivery recovery $surface ${brightness.name} ${size.width} preserves original attempt',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'notify_delivery')),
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
                  '/api/notify/delivery-action-requests/$requestId',
                );
                return _json({
                  'ok': true,
                  'receipt': deliveryReceipt(
                    action: surface == 'records' ? 'retry' : 'test',
                    status: surface == 'records' ? 'succeeded' : 'unknown',
                    code: surface == 'records' ? 'accepted' : 'timeout',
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
                  : PanelNotifyDeliveryView(
                      manager: PanelNotifyManager(api),
                      recovery: PanelNotifyRecovery(),
                      onUnauthorized: (_) async {},
                      requestId: requestId,
                    ),
            );
            if (surface == 'records') {
              await pumpUntilFound(tester, find.text('通知投递'));
              expect(calls, isEmpty);
              await tapScriptControl(tester, find.byTooltip('查询原请求'));
            }
            await pumpUntilFound(tester, find.text('仅表示原次尝试，不代表当前投递状态'));
            await revealScriptControl(tester, find.text('仅表示原次尝试，不代表当前投递状态'));
            expect(find.text('原操作已保存'), findsNothing);
            expect(find.text('原请求已结束，投递明细已清理。'), findsNothing);
            expect(find.text('重新选择渠道并投递'), findsNothing);
            await captureScriptLayout(
              tester,
              key,
              'notify-delivery-recovery-$surface-${brightness.name}-${size.width.toInt()}-result',
            );
            if (surface == 'records') {
              await tapScriptControl(tester, find.byTooltip('移除手机记录'));
              await tester.pumpAndSettle();
              await tapScriptControl(tester, find.text('取消'));
              await tester.pumpAndSettle();
            } else {
              await tapScriptControl(tester, find.text('查询原投递'));
              await pumpUntilFound(tester, find.text('仅表示原次尝试，不代表当前投递状态'));
            }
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

  for (final surface in ['records', 'list', 'detail']) {
    for (final status in [200, 401]) {
      for (final transition in ['background', 'dispose', 'manager']) {
        testWidgets(
          '$surface ignores late delivery $status after $transition',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'notify_delivery')),
            );
            final late = Completer<http.Response>();
            var queries = 0, unauthorized = 0;
            final calls = <http.Request>[];
            final pending = PanelNotifyRecovery()
              ..deliveryRequests.add(requestId);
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
                queries++;
                return late.future;
              }),
            );
            addTearDown(api.close);
            Widget view(PanelApiClient client) => switch (surface) {
              'records' => PanelActionRecoveryView(
                manager: PanelActionRecoveryManager(client, store),
                onUnauthorized: (_) async {
                  unauthorized++;
                },
              ),
              'list' => PanelNotifyDeliveriesView(
                manager: PanelNotifyManager(client),
                recovery: pending,
                onUnauthorized: (_) async {
                  unauthorized++;
                },
              ),
              _ => PanelNotifyDeliveryView(
                manager: PanelNotifyManager(client),
                recovery: pending,
                onUnauthorized: (_) async {
                  unauthorized++;
                },
                requestId: requestId,
              ),
            };
            await tester.pumpWidget(MaterialApp(home: view(api)));
            if (surface == 'records') {
              await pumpUntilFound(tester, find.text('通知投递'));
              await tapScriptControl(tester, find.byTooltip('查询原请求'));
            }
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
                  if (request.url.path.endsWith('/installation')) {
                    return installationResponse();
                  }
                  if (request.url.path.endsWith('/schema')) {
                    return _json(notifySchemaFixture());
                  }
                  if (surface == 'list') {
                    return _json({
                      'ok': true,
                      'items': [
                        {
                          ...deliveryFixture(),
                          'item_name': 'Replacement channel',
                        },
                      ],
                      'page': 1,
                      'pages': 1,
                      'total': 1,
                    });
                  }
                  return _json({
                    'ok': true,
                    'receipt': deliveryReceipt(
                      status: 'unknown',
                      code: 'interrupted',
                    ),
                  });
                }),
              );
              addTearDown(replacement.close);
              await tester.pumpWidget(MaterialApp(home: view(replacement)));
              await pumpUntilFound(
                tester,
                find.text(
                  surface == 'records'
                      ? '通知投递'
                      : surface == 'list'
                      ? 'Replacement channel'
                      : '仅表示原次尝试，不代表当前投递状态',
                ),
              );
            }
            late.complete(
              _json(
                surface == 'list'
                    ? {
                        'ok': status == 200,
                        'items': [
                          {...deliveryFixture(), 'item_name': 'Stale channel'},
                        ],
                        'page': 1,
                        'pages': 1,
                        'total': 1,
                      }
                    : {
                        'ok': status == 200,
                        'receipt': {
                          ...deliveryReceipt(),
                          'delivery_id': 'e' * 32,
                        },
                      },
                status,
              ),
            );
            await tester.pumpAndSettle();
            expect(unauthorized, 0);
            expect(find.text('Stale channel'), findsNothing);
            expect(find.text('上游已受理'), findsNothing);
            expect(find.text('投递：${'e' * 32}'), findsNothing);
            expect(pending.deliveryRequests, contains(requestId));
            expect(calls.every((request) => request.method == 'GET'), true);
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

  for (final status in [200, 401, 409]) {
    for (final transition in ['background', 'manager', 'dispose']) {
      testWidgets(
        'test send ignores late $status after $transition without losing original ID',
        (tester) async {
          final late = Completer<http.Response>();
          final pending = PanelNotifyRecovery();
          var posts = 0, unauthorized = 0;
          String? id;
          final api = PanelApiClient(
            baseUrl: 'https://fls.example',
            client: panelMockClient((request) async {
              if (request.method == 'POST') {
                posts++;
                id = (jsonDecode(request.body) as Map)['request_id'] as String;
                return late.future;
              }
              return read(request);
            }),
          );
          addTearDown(api.close);
          Widget view(PanelApiClient client) => PanelNotifyView(
            manager: PanelNotifyManager(client),
            recovery: pending,
            onUnauthorized: (_) async {
              unauthorized++;
            },
          );
          await tester.pumpWidget(MaterialApp(home: view(api)));
          await pumpUntilFound(tester, find.text('Alpha'));
          await tapScriptControl(tester, find.byTooltip('通知操作').first);
          await tapScriptControl(tester, find.text('发送测试通知'));
          await tapScriptControl(tester, find.text('确认发送'));
          await pumpUntil(tester, () => posts == 1);
          if (transition == 'background') {
            await _lifecycle(tester, false);
          } else if (transition == 'dispose') {
            await tester.pumpWidget(const MaterialApp(home: SizedBox()));
          } else {
            final replacement = PanelApiClient(
              baseUrl: 'https://fls.example',
              client: panelMockClient((request) async => read(request)),
            );
            addTearDown(replacement.close);
            await tester.pumpWidget(MaterialApp(home: view(replacement)));
            await pumpUntilFound(tester, find.text('Alpha'));
          }
          late.complete(
            _json(
              status == 200
                  ? requestFixture(id!, status: 'succeeded')
                  : {'ok': false, 'accepted': false},
              status,
            ),
          );
          await tester.pumpAndSettle();
          expect(unauthorized, 0);
          expect(pending.deliveryRequests, contains(id));
          expect(posts, 1);
          expect(find.text('投递详情'), findsNothing);
          if (transition == 'background') await _lifecycle(tester, true);
          await tester.pumpWidget(const MaterialApp(home: SizedBox()));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'short background invalidates test-send confirmation before dispatch',
    (tester) async {
      var posts = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        client: panelMockClient((request) async {
          if (request.method == 'POST') posts++;
          return read(request);
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelNotifyView(
            manager: PanelNotifyManager(api),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('Alpha'));
      await tapScriptControl(tester, find.byTooltip('通知操作').first);
      await tapScriptControl(tester, find.text('发送测试通知'));
      await pumpUntilFound(tester, find.text('确认发送'));
      await _lifecycle(tester, false);
      await _lifecycle(tester, true);
      await tapScriptControl(tester, find.text('确认发送'));
      await tester.pumpAndSettle();
      expect(posts, 0);
      expect(find.text('投递详情'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
