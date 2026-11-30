import 'dart:convert';

import 'package:fls_for_android/features/panel_setup_view.dart';
import 'package:fls_for_android/models/panel_server.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_test_http.dart';
import 'script_layout_support.dart';

const _server = PanelServer(
  name: '区域归档与自动化任务面板',
  url: 'https://fls.example/region-panel',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(360, 640),
      const Size(900, 360),
      const Size(1280, 720),
    ]) {
      final prefix = 'panel-setup-${brightness.name}-${size.width.toInt()}';

      testWidgets('$prefix keyboard validation and unknown original login', (
        tester,
      ) async {
        var writes = 0;
        PanelSetupLogin? login;
        final client = panelMockClient((request) async {
          if (request.method == 'GET') return _available();
          expect(request.url.path, '/region-panel/api/auth/setup');
          expect(request.headers['cookie'], 'session=bootstrap-cookie');
          expect(request.headers['x-csrf-token'], 'bootstrap-csrf');
          expect(jsonDecode(request.body), {
            'token': 'original-token',
            'confirm_token': 'original-token',
          });
          writes++;
          throw http.ClientException('Dropped controlled response');
        });
        addTearDown(client.close);
        final key = await _mount(
          tester,
          size,
          brightness,
          client,
          (value) => login = value,
        );
        await pumpUntilFound(tester, find.text('保存并登录'));
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-form');
        final token = find.byType(TextFormField).at(0);
        final confirmation = find.byType(TextFormField).at(1);
        await tester.enterText(token, 'original-token');
        await tester.enterText(confirmation, 'different-token');
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pumpAndSettle();
        await focusScriptField(tester, confirmation);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('保存并登录'));
        await tester.pumpAndSettle();
        expect(find.text('两次输入不一致'), findsOneWidget);
        expect(writes, 0);
        await revealScriptControl(tester, find.text('两次输入不一致'));
        await captureScriptLayout(tester, key, '$prefix-validation-keyboard');
        await tester.enterText(confirmation, 'original-token');
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('保存并登录'));
        await pumpUntilFound(tester, find.text('使用原 Token 登录核对'));
        tester.view.resetViewInsets();
        FocusManager.instance.primaryFocus?.unfocus();
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        await revealScriptControl(tester, find.text('初始化结果待核对，请使用原 Token 登录'));
        await captureScriptLayout(tester, key, '$prefix-unknown');
        expect(writes, 1);
        expect(find.text('保存并登录'), findsNothing);
        await tapScriptControl(tester, find.text('使用原 Token 登录核对'));
        await tester.pumpAndSettle();
        expect(login?.token, 'original-token');
        expect(login?.allowInsecureHttp, isFalse);
        expect(writes, 1);
        expect(find.text('受控登录入口'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      for (final status in [404, 401]) {
        testWidgets('$prefix response $status keeps login boundaries', (
          tester,
        ) async {
          var writes = 0;
          PanelSetupLogin? login;
          final client = panelMockClient((request) async {
            if (request.method != 'GET') writes++;
            return utf8Response('{"ok":false}', status);
          });
          addTearDown(client.close);
          final key = await _mount(
            tester,
            size,
            brightness,
            client,
            (value) => login = value,
          );
          final message = status == 404
              ? '此版本面板暂不支持 APP 首次设置'
              : '面板会话已过期或需要安全验证';
          await pumpUntilFound(tester, find.text(message));
          await tester.pumpAndSettle();
          await revealScriptControl(tester, find.text(message));
          await captureScriptLayout(tester, key, '$prefix-status-$status');
          expect(find.byType(TextFormField), findsNothing);
          expect(writes, 0);
          if (status == 404) {
            await tapScriptControl(tester, find.text('返回登录'));
            await tester.pumpAndSettle();
            expect(login, isNotNull);
            expect(login?.token, isNull);
          } else {
            expect(find.text('返回登录'), findsNothing);
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}

Future<GlobalKey> _mount(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  http.Client client,
  void Function(PanelSetupLogin?) complete,
) async {
  final key = await mountScriptLayout(
    tester,
    size,
    brightness,
    Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async => complete(
              await Navigator.of(context).push<PanelSetupLogin>(
                MaterialPageRoute(
                  builder: (_) =>
                      PanelSetupView(server: _server, client: client),
                ),
              ),
            ),
            child: const Text('受控登录入口'),
          ),
        ),
      ),
    ),
  );
  await tapScriptControl(tester, find.text('受控登录入口'));
  return key;
}

http.Response _available() => utf8Response(
  '{"ok":true,"configured":false,"setup_available":true,"csrf_token":"bootstrap-csrf"}',
  200,
  headers: {'set-cookie': 'session=bootstrap-cookie; HttpOnly; Path=/'},
);
