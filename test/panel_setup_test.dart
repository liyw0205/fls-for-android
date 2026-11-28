import 'dart:convert';

import 'package:fls_for_android/features/panel_setup_view.dart';
import 'package:fls_for_android/models/panel_server.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_test_http.dart';

http.Response _available() => utf8Response(
  '{"ok":true,"configured":false,"setup_available":true,"csrf_token":"bootstrap-csrf"}',
  200,
  headers: {'set-cookie': 'session=bootstrap-cookie; HttpOnly; Path=/'},
);

void main() {
  for (final status in [200, 404, 401]) {
    testWidgets('setup response $status keeps the correct login boundary', (
      tester,
    ) async {
      PanelSetupLogin? login;
      var writes = 0;
      final client = panelMockClient((request) async {
        if (request.method == 'GET') {
          return status == 200
              ? _available()
              : utf8Response('{"ok":false}', status);
        }
        writes++;
        return utf8Response(
          '{"ok":true,"configured":true,"setup_available":false}',
          200,
        );
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  login = await Navigator.push<PanelSetupLogin>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PanelSetupView(
                        server: const PanelServer(
                          name: 'Home',
                          url: 'https://fls.example',
                        ),
                        client: client,
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      if (status == 200) {
        await pumpUntilFound(tester, find.text('保存并登录'));
        await tester.enterText(find.byType(TextFormField).at(0), 'new-token');
        await tester.enterText(
          find.byType(TextFormField).at(1),
          'different-token',
        );
        await tester.tap(find.text('保存并登录'));
        await tester.pump();
        expect(find.text('两次输入不一致'), findsOneWidget);
        expect(writes, 0);
        await tester.enterText(find.byType(TextFormField).at(1), 'new-token');
        await tester.tap(find.text('保存并登录'));
        await pumpUntilFound(tester, find.text('open'));
        expect(login?.token, 'new-token');
        expect(writes, 1);
      } else if (status == 404) {
        await pumpUntilFound(tester, find.text('此版本面板暂不支持 APP 首次设置'));
        await tester.tap(find.text('返回登录'));
        await pumpUntilFound(tester, find.text('open'));
        expect(login, isNotNull);
        expect(login?.token, isNull);
        expect(writes, 0);
      } else {
        await pumpUntilFound(tester, find.text('面板会话已过期或需要安全验证'));
        expect(find.byType(TextFormField), findsNothing);
        expect(find.text('此版本面板暂不支持 APP 首次设置'), findsNothing);
        expect(writes, 0);
      }
      expect(tester.takeException(), isNull);
    });
  }

  test(
    'bootstrap never becomes native credentials and cannot replay unknown POST',
    () async {
      final requests = <http.Request>[];
      final api = PanelApiClient(
        baseUrl: 'https://fls.example/panel',
        credentials: const PanelSessionCredentials(
          cookie: 'fls_native_session=existing',
          csrfToken: 'native-csrf',
        ),
        client: panelMockClient((request) async {
          requests.add(request);
          if (request.url.path.endsWith('/setup')) {
            expect(request.followRedirects, isFalse);
            if (request.method == 'GET') return _available();
            expect(request.headers['cookie'], 'session=bootstrap-cookie');
            expect(request.headers['x-csrf-token'], 'bootstrap-csrf');
            expect(jsonDecode(request.body), {
              'token': 'original-token',
              'confirm_token': 'original-token',
            });
            throw http.ClientException('Dropped accepted response');
          }
          expect(request.headers['cookie'], 'fls_native_session=existing');
          return utf8Response('{"ok":true}', 200);
        }),
      );
      addTearDown(api.close);
      expect(await api.fetchSetupStatus(), PanelSetupStatus.available);
      expect(requests.first.headers['cookie'], isNull);
      expect(api.sessionCredentials.cookie, 'fls_native_session=existing');
      await expectLater(
        api.initializePanel('original-token', 'original-token'),
        throwsA(isA<PanelApiException>()),
      );
      await api.fetchSetupStatus();
      await expectLater(
        api.initializePanel('original-token', 'original-token'),
        throwsA(isA<PanelApiException>()),
      );
      await api.getJson('/api/status');
      expect(requests.where((request) => request.method == 'POST').length, 1);
      expect(api.sessionCredentials.csrfToken, 'native-csrf');
    },
  );

  test(
    'setup errors redact tokens and only a real 404 means unsupported',
    () async {
      var code = 403;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        client: panelMockClient((request) async {
          if (code == 200 && request.method == 'GET') return _available();
          return utf8Response(
            '{"ok":false,"msg":"rejected original-token"}',
            code,
          );
        }),
      );
      addTearDown(api.close);
      await expectLater(
        api.fetchSetupStatus(),
        throwsA(
          isA<PanelApiException>().having(
            (error) => error.statusCode,
            'status',
            403,
          ),
        ),
      );
      code = 404;
      expect(await api.fetchSetupStatus(), PanelSetupStatus.unsupported);
      code = 200;
      expect(await api.fetchSetupStatus(), PanelSetupStatus.available);
      expect(api.hasSession, isFalse);
      code = 400;
      await expectLater(
        api.initializePanel('original-token', 'original-token'),
        throwsA(
          isA<PanelApiException>().having(
            (error) => error.message,
            'redacted',
            isNot(contains('original-token')),
          ),
        ),
      );
    },
  );

  testWidgets(
    'unknown setup retains original login intent without another write',
    (tester) async {
      var writes = 0;
      PanelSetupLogin? login;
      final client = panelMockClient((request) async {
        if (request.method == 'GET') return _available();
        writes++;
        throw http.ClientException('Dropped accepted response');
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  login = await Navigator.push<PanelSetupLogin>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PanelSetupView(
                        server: const PanelServer(
                          name: 'Home',
                          url: 'https://fls.example',
                        ),
                        client: client,
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await pumpUntilFound(tester, find.text('保存并登录'));
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'original-token',
      );
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'original-token',
      );
      await tester.tap(find.text('保存并登录'));
      await pumpUntilFound(tester, find.text('使用原 Token 登录核对'));
      expect(writes, 1);
      expect(find.text('保存并登录'), findsNothing);
      await tester.tap(find.text('使用原 Token 登录核对'));
      await pumpUntilFound(tester, find.text('open'));
      expect(login?.token, 'original-token');
      expect(writes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HTTP bootstrap waits for consent and configured panels offer login',
    (tester) async {
      final requests = <http.Request>[];
      await tester.pumpWidget(
        MaterialApp(
          home: PanelSetupView(
            server: const PanelServer(
              name: 'Local',
              url: 'http://127.0.0.1:5700',
            ),
            client: panelMockClient((request) async {
              requests.add(request);
              return utf8Response(
                '{"ok":true,"configured":true,"setup_available":false}',
                200,
              );
            }),
          ),
        ),
      );
      await tester.pump();
      expect(requests, isEmpty);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '读取面板状态'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.text('读取面板状态'));
      await pumpUntilFound(tester, find.text('面板已完成初始化'));
      expect(find.text('返回登录'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      expect(requests.single.method, 'GET');
    },
  );

  testWidgets(
    'setup form scrolls at narrow large text and hides in background',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.8)),
            child: child!,
          ),
          home: PanelSetupView(
            server: const PanelServer(
              name: '远程面板名称',
              url: 'https://fls.example',
            ),
            client: panelMockClient((_) async => _available()),
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('保存并登录'));
      await tester.ensureVisible(find.text('保存并登录'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.byType(TextFormField), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byType(TextFormField), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );
}
