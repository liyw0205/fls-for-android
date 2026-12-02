import 'dart:async';
import 'dart:io';

import 'package:fls_for_android/features/panel_script_files_view.dart';
import 'package:fls_for_android/features/panel_script_download_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_script_files_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_script_download_test_support.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';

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
      final prefix = 'script-download-${brightness.name}-${size.width.toInt()}';
      testWidgets('$prefix menu, progress, explicit save and return', (
        tester,
      ) async {
        var saves = 0;
        var downloads = 0;
        var trees = 0;
        await prepareDownloadCache(
          tester,
          save: (path, filename) async {
            saves++;
            expect(filename, downloadFile.name);
            final bytes = await File(path).readAsBytes();
            expect(bytes, hasLength(8 * 1024 * 1024));
            expect(bytes.take(4), [0, 255, 42, 13]);
            expect(bytes.last, 99);
            return true;
          },
        );
        final stream = StreamController<List<int>>();
        final api = PanelApiClient(
          baseUrl: 'https://panel.example/prefix',
          credentials: const PanelSessionCredentials(
            cookie: 'fls_native_session=layout-download',
            csrfToken: 'download-csrf',
          ),
          client: DownloadClient((request) async {
            expect(request.method, 'GET');
            expect(
              request.headers['Cookie'],
              'fls_native_session=layout-download',
            );
            if (request.url.path == '/prefix/api/scripts/tree') {
              trees++;
              return downloadJson(downloadTree());
            }
            expect(request.url.path, '/prefix/api/scripts/download');
            expect(request.url.queryParameters, {'path': downloadFile.path});
            downloads++;
            return http.StreamedResponse(
              stream.stream,
              200,
              contentLength: 8 * 1024 * 1024,
            );
          }),
        );
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          PanelScriptFilesView(
            manager: PanelScriptFilesManager(api),
            onUnauthorized: (_) async => fail('Unexpected expiration'),
          ),
        );
        await pumpUntilFound(tester, find.byTooltip('文件操作'));
        await tester.enterText(find.byType(TextField), '归档');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await pumpUntil(tester, () => trees == 2);
        await pumpUntilFound(tester, find.byTooltip('文件操作'));
        await tapScriptControl(tester, find.byTooltip('文件操作'));
        await tester.pump(const Duration(milliseconds: 350));
        await captureScriptLayout(tester, key, '$prefix-menu');
        await tapScriptControl(tester, find.text('下载文件'));
        await pumpUntil(tester, () => downloads == 1);
        final first = List.filled(4 * 1024 * 1024, 0);
        first.setRange(0, 4, [0, 255, 42, 13]);
        stream.add(first);
        await pumpUntilFound(tester, find.text('4.0 MB / 8.0 MB · 50%'));
        expect(saves, 0);
        await tester.pump(const Duration(milliseconds: 350));
        final filename = find.descendant(
          of: find.byType(PanelScriptDownloadView),
          matching: find.text(downloadFile.name),
        );
        expect(filename, findsOneWidget);
        expect(tester.widget<Text>(filename).maxLines, isNull);
        expectScriptTextUnclipped(tester, filename);
        await revealScriptControl(tester, find.text('取消下载'));
        await captureScriptLayout(tester, key, '$prefix-progress');
        stream.add(List.filled(4 * 1024 * 1024, 99));
        unawaited(stream.close());
        await pumpUntilFound(tester, find.text('下载完成'));
        expect(find.text('8.0 MB / 8.0 MB · 100%'), findsOneWidget);
        expect(saves, 0);
        await revealScriptControl(tester, find.text('保存到设备'));
        await captureScriptLayout(tester, key, '$prefix-ready');
        await tapScriptControl(tester, find.text('保存到设备'));
        await pumpUntilFound(tester, find.text('文件已保存'));
        await revealScriptControl(tester, find.text('文件已保存'));
        await captureScriptLayout(tester, key, '$prefix-saved');
        expect(saves, 1);
        expect(downloads, 1);
        await tester.pageBack();
        await tester.pump(const Duration(milliseconds: 350));
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '归档',
        );
        expect(trees, 2);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
