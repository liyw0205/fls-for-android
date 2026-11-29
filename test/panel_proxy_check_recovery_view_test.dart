import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_proxy_checks_view.dart';
import 'package:fls_for_android/models/panel_proxy.dart';
import 'package:fls_for_android/models/panel_proxy_check.dart';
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
import 'panel_proxy_check_recovery_test.dart' show checkReceipt;
import 'panel_proxy_checks_test.dart' show checkFixture;
import 'panel_proxy_manager_test.dart' show proxyFixture;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

class ObservedProxyManager extends PanelProxyManager {
  ObservedProxyManager(super.api);

  int completedReads = 0;
  final readErrors = <String>[];

  @override
  Future<PanelProxyCheck> check(String id) async {
    try {
      return await super.check(id);
    } catch (error, stack) {
      readErrors.add('$error\n$stack');
      rethrow;
    } finally {
      completedReads++;
    }
  }
}

Future<void> background(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
}

Future<void> foreground(WidgetTester tester) async {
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
  for (final status in ['unknown', 'partial']) {
    for (final brightness in Brightness.values) {
      for (final size in [
        const Size(320, 640),
        const Size(360, 640),
        const Size(900, 360),
        const Size(1280, 720),
      ]) {
        testWidgets(
          'check recovery $status ${brightness.name} ${size.width} preserves observations and removal',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'proxy_check')),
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
                expect(
                  request.url.path,
                  '/api/proxy/check-requests/$requestId',
                );
                return utf8Response(
                  jsonEncode({
                    'ok': true,
                    'receipt': checkReceipt(
                      status: status,
                      source: status == 'unknown' ? 'draft' : 'saved',
                      retryOf: 'a' * 32,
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
                manager: PanelActionRecoveryManager(api, store),
                onUnauthorized: (_) async {},
              ),
            );
            await pumpUntilFound(tester, find.text('代理检测'));
            expect(calls, isEmpty);
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            await pumpUntilFound(
              tester,
              find.text(status == 'unknown' ? '结果仍未知' : '已读取最终回执'),
            );
            await revealScriptControl(tester, find.text('原检测结果不代表当前代理质量'));
            await captureScriptLayout(
              tester,
              key,
              'check-recovery-$status-${brightness.name}-${size.width.toInt()}-summary',
            );
            await revealScriptControl(tester, find.text('检测项 2 · HTTP 目标'));
            await captureScriptLayout(
              tester,
              key,
              'check-recovery-$status-${brightness.name}-${size.width.toInt()}-items',
            );
            expect(find.text('原操作已保存'), findsNothing);
            expect(find.text('重新检测当前代理'), findsNothing);
            expect(find.textContaining('https://'), findsNothing);
            await tapScriptControl(tester, find.byTooltip('移除手机记录'));
            await tester.pumpAndSettle();
            await captureScriptLayout(
              tester,
              key,
              'check-recovery-$status-${brightness.name}-${size.width.toInt()}-remove',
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

  for (final responseStatus in [200, 401]) {
    for (final transition in ['background', 'dispose']) {
      testWidgets(
        'check recovery ignores late $responseStatus after $transition',
        (tester) async {
          const store = SharedPanelActionStore();
          await tester.runAsync(
            () => store.add(actionRecord(kind: 'proxy_check')),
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
          await pumpUntilFound(tester, find.text('代理检测'));
          await tester.tap(find.byTooltip('查询原请求'));
          await pumpUntil(tester, () => queries == 1);
          if (transition == 'dispose') {
            await tester.pumpWidget(const MaterialApp(home: SizedBox()));
          } else {
            await background(tester);
          }
          late.complete(
            utf8Response(
              jsonEncode({
                'ok': responseStatus == 200,
                'receipt': checkReceipt(),
              }),
              responseStatus,
            ),
          );
          await tester.pumpAndSettle();
          expect(unauthorized, 0);
          expect(find.text('已读取最终回执'), findsNothing);
          expect(
            await tester.runAsync(() => store.load(api.panelId)),
            hasLength(1),
          );
          if (transition == 'background') await foreground(tester);
          await tester.pumpWidget(const MaterialApp(home: SizedBox()));
        },
      );
    }
  }

  testWidgets(
    'explicit retry reads current proxy and creates a distinct persisted request only after confirmation',
    (tester) async {
      const store = SharedPanelActionStore();
      final oldId = 'a' * 32;
      var posts = 0;
      String? newId;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path == '/api/proxy/settings/p') {
            return utf8Response(
              jsonEncode({'ok': true, 'proxy': proxyFixture()}),
              200,
            );
          }
          if (request.method == 'POST') {
            posts++;
            expect(request.url.path, '/api/proxy/checks/$oldId/retry');
            final data = jsonDecode(request.body) as Map;
            newId = data['request_id'] as String;
            expect(newId, isNot(oldId));
            final records = await store.load('https://fls.example');
            expect(records.single.kind, 'proxy_check');
            expect(records.single.requestId, newId);
            throw http.ClientException('lost retry reply');
          }
          return utf8Response(
            jsonEncode({'ok': true, 'check': checkFixture(id: oldId)}),
            200,
          );
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelProxyCheckView(
            manager: PanelProxyManager(api),
            recovery: PanelProxyRecovery(),
            id: oldId,
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('重新检测当前代理'));
      await tapScriptControl(tester, find.text('重新检测当前代理'));
      await pumpUntilFound(tester, find.text('重新检测当前代理？'));
      expect(posts, 0);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(() => store.load(api.panelId)), isEmpty);
      await tapScriptControl(tester, find.text('重新检测当前代理'));
      await pumpUntilFound(tester, find.text('重新检测当前代理？'));
      await tester.tap(find.text('重新检测'));
      await pumpUntil(tester, () => posts == 1);
      await pumpUntilFound(tester, find.text('查询原检测').last);
      expect(newId, isNotNull);
      expect(
        await tester.runAsync(() => store.load(api.panelId)),
        hasLength(1),
      );
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
    },
  );

  for (final responseStatus in [200, 401]) {
    testWidgets(
      'batch stops after background and ignores old $responseStatus before continuing queries',
      (tester) async {
        const store = SharedPanelActionStore();
        final late = Completer<http.Response>();
        final fresh = Completer<http.Response>();
        var posts = 0, reads = 0, unauthorized = 0;
        String? id;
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
              return late.future;
            }
            reads++;
            expectSync(request.url.path, '/api/proxy/checks/$id');
            return fresh.future;
          }),
        );
        addTearDown(api.close);
        final manager = ObservedProxyManager(api);
        addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: PanelProxyBatchCheckView(
              manager: manager,
              proxies: [
                PanelProxy.fromJson(proxyFixture()),
                PanelProxy.fromJson({...proxyFixture(), 'id': 'p2'}),
              ],
              options: const ProxyCheckOptions('test', null),
              recovery: PanelProxyRecovery(),
              onUnauthorized: (_) async {
                unauthorized++;
              },
            ),
          ),
        );
        await pumpUntil(tester, () => posts == 1);
        await background(tester);
        late.complete(
          utf8Response(
            jsonEncode({
              'ok': responseStatus == 200,
              'check': checkFixture(id: id),
            }),
            responseStatus,
          ),
        );
        await foreground(tester);
        await pumpUntilFound(tester, find.text('未提交'));
        await pumpUntil(tester, () => reads == 1);
        expect(manager.readErrors, isEmpty);
        expect(posts, 1);
        expect(unauthorized, 0);
        expect(
          await tester.runAsync(() => store.load(api.panelId)),
          hasLength(1),
        );
        expect(find.text('未提交'), findsOneWidget);
        await pumpUntilFound(tester, find.text('受理结果待核对'));
        expect(find.text('已处理 0 / 2'), findsOneWidget);
        fresh.complete(
          utf8Response(
            jsonEncode({'ok': true, 'check': checkFixture(id: id)}),
            200,
          ),
        );
        await pumpUntil(tester, () => manager.completedReads == 1);
        expect(manager.readErrors, isEmpty);
        await pumpUntilFound(tester, find.text('已处理 1 / 2'));
        expect(reads, 1);
        expect(posts, 1);
        expect(unauthorized, 0);
        expect(find.text('已处理 1 / 2'), findsOneWidget);
        await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      },
    );
  }

  for (final responseStatus in [200, 401]) {
    testWidgets(
      'single check ignores late $responseStatus and recovers through a fresh GET after resume',
      (tester) async {
        const store = SharedPanelActionStore();
        final late = Completer<http.Response>();
        final fresh = Completer<http.Response>();
        final recovery = PanelProxyRecovery();
        final body = <String, Object?>{
          'request_id': requestId,
          'kind': 'test',
          'proxy_id': 'p',
          'version': 'a' * 64,
        };
        var posts = 0, reads = 0, unauthorized = 0;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (request.method == 'POST') {
              posts++;
              return late.future;
            }
            reads++;
            expectSync(request.url.path, '/api/proxy/checks/$requestId');
            return fresh.future;
          }),
        );
        addTearDown(api.close);
        final manager = ObservedProxyManager(api);
        addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: PanelProxyCheckView(
              manager: manager,
              recovery: recovery,
              id: requestId,
              submission: body,
              onUnauthorized: (_) async {
                unauthorized++;
              },
            ),
          ),
        );
        await pumpUntil(tester, () => posts == 1);
        await background(tester);
        late.complete(
          utf8Response(
            jsonEncode({
              'ok': responseStatus == 200,
              'check': checkFixture(id: requestId, name: 'old-reply'),
            }),
            responseStatus,
          ),
        );
        await pumpUntil(tester, () => body.isEmpty);
        expect(reads, 0);
        expect(unauthorized, 0);
        expect(find.text('old-reply'), findsNothing);
        expect(body, isEmpty);
        expect(recovery.checkIds, contains(requestId));
        await foreground(tester);
        await pumpUntil(tester, () => reads == 1);
        expect(find.text('old-reply'), findsNothing);
        expect(recovery.checkIds, contains(requestId));
        fresh.complete(
          utf8Response(
            jsonEncode({'ok': true, 'check': checkFixture(id: requestId)}),
            200,
          ),
        );
        await pumpUntil(tester, () => manager.completedReads == 1);
        expect(manager.readErrors, isEmpty);
        await pumpUntilFound(tester, find.text('Alpha'));
        expect(reads, 1);
        expect(posts, 1);
        expect(unauthorized, 0);
        expect(recovery.checkIds, isEmpty);
        expect(
          await tester.runAsync(() => store.load(api.panelId)),
          hasLength(1),
        );
        await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      },
    );
  }
}
