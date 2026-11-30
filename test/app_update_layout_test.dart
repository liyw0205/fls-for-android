import 'dart:convert';

import 'package:fls_for_android/features/app_update_view.dart';
import 'package:fls_for_android/services/app_update_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'script_layout_support.dart';

const _commit = '修正区域归档任务切换后的日志恢复，并保留自定义运行环境与上次安装记录';
const _download =
    'https://github.com/liyw0205/fls-for-android/releases/download/v0.1.141+155/app-arm64.apk';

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
      final prefix = 'app-update-${brightness.name}-${size.width.toInt()}';

      testWidgets('$prefix long commits and intercepted download', (
        tester,
      ) async {
        final launches = <MethodCall>[];
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            launches.add(call);
            return false;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        final manager = _manager((request) async {
          if (request.url.path.endsWith('/releases/latest')) return _release();
          return _json({
            'commits': [
              for (var index = 0; index < 8; index++)
                {
                  'sha': index.toRadixString(16).padLeft(40, '0'),
                  'html_url':
                      'https://github.com/liyw0205/fls-for-android/commit/$index',
                  'commit': {'message': '$_commit · ${index + 1}'},
                },
            ],
          });
        });
        addTearDown(manager.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          AppUpdateView(manager: manager),
        );
        await tester.pumpAndSettle();
        expect(find.text('发现新版本'), findsOneWidget);
        await captureScriptLayout(tester, key, '$prefix-commits');
        await revealScriptControl(tester, find.text('$_commit · 8'));
        expectScriptTextUnclipped(tester, find.text('$_commit · 8'));
        await captureScriptLayout(tester, key, '$prefix-last-commit');
        await tapScriptControl(tester, find.text('下载 APK'));
        await tester.pumpAndSettle();
        expect(launches, hasLength(1));
        expect(launches.single.method, 'launch');
        expect((launches.single.arguments as Map)['url'], _download);
        expect((launches.single.arguments as Map)['useWebView'], isFalse);
        expect(find.text('无法打开版本下载地址'), findsOneWidget);
        await captureScriptLayout(tester, key, '$prefix-download-error');
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix markdown fallback and failed lookup retry', (
        tester,
      ) async {
        var releases = 0;
        final manager = _manager((request) async {
          if (request.url.path.endsWith('/releases/latest')) {
            releases++;
            if (releases == 1) return http.Response('unavailable', 503);
            return _release();
          }
          return http.Response('comparison unavailable', 503);
        });
        addTearDown(manager.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          AppUpdateView(manager: manager),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('HTTP 503'), findsOneWidget);
        await captureScriptLayout(tester, key, '$prefix-lookup-error');
        await tapScriptControl(tester, find.text('重试'));
        await tester.pumpAndSettle();
        expect(releases, 2);
        expect(find.text('更新日志'), findsOneWidget);
        await revealScriptControl(tester, _selectable('运行环境与日志'));
        await captureScriptLayout(tester, key, '$prefix-markdown');
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix current version has no download command', (
        tester,
      ) async {
        final manager = _manager(
          (_) async => _release(),
          version: '0.1.141+155',
        );
        addTearDown(manager.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          AppUpdateView(manager: manager),
        );
        await tester.pumpAndSettle();
        expect(find.text('当前已是最新版本'), findsOneWidget);
        expect(find.text('下载 APK'), findsNothing);
        await captureScriptLayout(tester, key, '$prefix-current');
        expect(tester.takeException(), isNull);
      });
    }
  }
}

AppUpdateManager _manager(
  Future<http.Response> Function(http.Request) handler, {
  String version = '0.1.140+154',
}) => AppUpdateManager(
  client: MockClient(handler),
  versionLoader: () async => version,
);

http.Response _release() => _json({
  'tag_name': 'v0.1.141+155',
  'name': 'FLS for Android v0.1.141+155',
  'body': '## 运行环境与日志\n\n- $_commit\n\n```text\nrequests[socks]>=2.32.4\n```',
  'html_url':
      'https://github.com/liyw0205/fls-for-android/releases/tag/v0.1.141+155',
  'assets': [
    {'name': 'fls-for-android-arm64.apk', 'browser_download_url': _download},
  ],
});

http.Response _json(Object value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Finder _selectable(String text) => find.byWidgetPredicate(
  (widget) =>
      widget is SelectableText &&
      (widget.data ?? widget.textSpan?.toPlainText()) == text,
);
