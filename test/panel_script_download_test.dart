import 'dart:async';
import 'dart:io';

import 'package:fls_for_android/features/panel_script_download_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_script_files_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_script_download_test_support.dart';
import 'panel_test_http.dart';

PanelApiClient _api(DownloadClient client) => PanelApiClient(
  baseUrl: 'https://panel.example/prefix',
  credentials: const PanelSessionCredentials(
    cookie: 'fls_native_session=download-session',
    csrfToken: 'download-csrf',
  ),
  client: client,
);

void main() {
  test(
    'streams binary bytes beyond JSON limit and encodes path as one query',
    () async {
      final root = await Directory.systemTemp.createTemp('script-manager-');
      addTearDown(() => root.delete(recursive: true));
      final progress = <(int, int?)>[];
      const total = 9 * 1024 * 1024;
      final api = _api(
        DownloadClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/prefix/api/scripts/download');
          expect(request.url.queryParameters, {'path': '归档/a & b#?.bin'});
          expect(
            request.headers['Cookie'],
            'fls_native_session=download-session',
          );
          expect(request.headers.containsKey('X-CSRF-Token'), isFalse);
          expect(request.followRedirects, isFalse);
          return http.StreamedResponse(
            Stream.fromIterable(
              List.generate(9, (_) => List.filled(1024 * 1024, 255)),
            ),
            200,
            contentLength: total,
          );
        }),
      );
      addTearDown(api.close);
      final destination = '${root.path}/binary';
      expect(
        await PanelScriptFilesManager(api).downloadFile(
          path: '归档/a & b#?.bin',
          destinationPath: destination,
          onProgress: (bytes, total) => progress.add((bytes, total)),
        ),
        total,
      );
      expect(await File(destination).length(), total);
      expect(
        (await File(destination).readAsBytes()).every((byte) => byte == 255),
        isTrue,
      );
      expect(progress.first, (0, total));
      expect(progress.last, (total, total));
    },
  );

  test(
    'rejects unsafe paths and removes truncated or cancelled downloads',
    () async {
      final root = await Directory.systemTemp.createTemp('script-errors-');
      addTearDown(() => root.delete(recursive: true));
      var requests = 0;
      final api = _api(
        DownloadClient((request) async {
          requests++;
          return http.StreamedResponse(
            Stream.value([0, 255]),
            200,
            contentLength: 8,
          );
        }),
      );
      addTearDown(api.close);
      final manager = PanelScriptFilesManager(api);
      for (final path in ['', '../secret', '/secret', 'a/../secret']) {
        expect(
          () => manager.downloadFile(
            path: path,
            destinationPath: '${root.path}/bad',
            onProgress: (_, _) {},
          ),
          throwsArgumentError,
        );
      }
      expect(requests, 0);
      final destination = '${root.path}/partial';
      await expectLater(
        manager.downloadFile(
          path: 'binary',
          destinationPath: destination,
          onProgress: (_, _) {},
        ),
        throwsA(isA<PanelApiException>()),
      );
      expect(await File(destination).exists(), isFalse);
      await expectLater(
        manager.downloadFile(
          path: 'binary',
          destinationPath: destination,
          onProgress: (_, _) => throw StateError('cancel'),
        ),
        throwsStateError,
      );
      expect(await File(destination).exists(), isFalse);
    },
  );

  testWidgets(
    'completes download and retries save cancellation/failure without GET replay',
    (tester) async {
      var saves = 0;
      var gets = 0;
      await prepareDownloadCache(
        tester,
        save: (path, filename) async {
          saves++;
          expect(filename, downloadFile.name);
          expect(await File(path).readAsBytes(), [0, 255, 42]);
          if (saves == 1) return false;
          if (saves == 2) throw PlatformException(code: 'save-failed');
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          return true;
        },
      );
      final api = _api(
        DownloadClient((request) async {
          gets++;
          return http.StreamedResponse(
            Stream.value([0, 255, 42]),
            200,
            contentLength: 3,
          );
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelScriptDownloadView(
            manager: PanelScriptFilesManager(api),
            file: downloadFile,
            onUnauthorized: (_) async => fail('Unexpected expiration'),
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('下载完成'));
      expect(saves, 0);
      await tester.tap(find.text('保存到设备'));
      await pumpUntil(
        tester,
        () => saves == 1 && find.text('下载完成').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('保存到设备'));
      await pumpUntilFound(tester, find.text('文件保存失败，请重新选择保存位置'));
      await tester.tap(find.text('保存到设备'));
      await pumpUntilFound(tester, find.text('文件已保存'));
      expect(find.text('文件保存失败，请重新选择保存位置'), findsNothing);
      expect(gets, 1);
      expect(saves, 3);
      expect(tester.takeException(), isNull);
    },
  );

  for (final mode in [
    'cancel',
    'background',
    'replaced',
    'disposed',
    'stale401',
  ]) {
    testWidgets('$mode ignores late download and never opens the save picker', (
      tester,
    ) async {
      var saves = 0;
      var expired = 0;
      final cache = await prepareDownloadCache(
        tester,
        save: (_, _) async {
          saves++;
          return true;
        },
      );
      final stream = StreamController<List<int>>();
      final response = Completer<http.StreamedResponse>();
      var requests = 0;
      final api = _api(
        DownloadClient((request) async {
          requests++;
          if (mode == 'stale401') return response.future;
          return http.StreamedResponse(stream.stream, 200, contentLength: 8);
        }),
      );
      final replacement = _api(
        DownloadClient((_) async => fail('No automatic retry')),
      );
      addTearDown(api.close);
      addTearDown(replacement.close);
      var current = true;
      final manager = PanelScriptFilesManager(api);
      Widget page(PanelScriptFilesManager value) => MaterialApp(
        home: PanelScriptDownloadView(
          manager: value,
          file: downloadFile,
          isCurrent: () => current,
          onUnauthorized: (_) async => expired++,
        ),
      );
      await tester.pumpWidget(page(manager));
      await pumpUntil(tester, () => requests == 1);
      if (mode == 'cancel') {
        await tester.tap(find.text('取消下载'));
      } else if (mode == 'background') {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      } else if (mode == 'replaced') {
        await tester.pumpWidget(page(PanelScriptFilesManager(replacement)));
      } else if (mode == 'disposed') {
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: Text('Gone'))),
        );
      } else {
        current = false;
        response.complete(downloadJson({'ok': false, 'msg': 'expired'}, 401));
      }
      if (mode != 'stale401') {
        stream.add([1, 2, 3, 4, 5, 6, 7, 8]);
        unawaited(stream.close());
      }
      if (mode == 'background') {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await pumpUntil(
        tester,
        () =>
            find.text('正在下载').evaluate().isEmpty &&
            find.text('正在取消').evaluate().isEmpty,
      );
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        final empty = await tester.runAsync(() => cache.list().isEmpty);
        if (empty == true) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect(await tester.runAsync(() => cache.list().toList()), isEmpty);
      expect(saves, 0);
      expect(expired, 0);
      expect(requests, 1);
      expect(tester.takeException(), isNull);
    });
  }

  for (final status in [401, 404, 500]) {
    testWidgets('HTTP $status shows failure without saving or retrying', (
      tester,
    ) async {
      var requests = 0;
      var expired = 0;
      await prepareDownloadCache(
        tester,
        save: (_, _) async => fail('No save on error'),
      );
      final api = _api(
        DownloadClient((_) async {
          requests++;
          return downloadJson({
            'ok': false,
            'msg': 'Download unavailable',
          }, status);
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelScriptDownloadView(
            manager: PanelScriptFilesManager(api),
            file: downloadFile,
            onUnauthorized: (_) async => expired++,
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('下载失败'));
      expect(expired, status == 401 ? 1 : 0);
      expect(requests, 1);
      expect(find.text('保存到设备'), findsNothing);
      if (status == 404) expect(find.textContaining('升级 FLS'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final length in <int?>[null, 0]) {
    testWidgets(
      'handles ${length ?? "unknown"} length without invalid percentage',
      (tester) async {
        await prepareDownloadCache(tester, save: (_, _) async => true);
        final api = _api(
          DownloadClient(
            (_) async => http.StreamedResponse(
              length == 0 ? const Stream.empty() : Stream.value([0, 255]),
              200,
              contentLength: length,
            ),
          ),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelScriptDownloadView(
              manager: PanelScriptFilesManager(api),
              file: downloadFile,
              onUnauthorized: (_) async => fail('Unexpected expiration'),
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('下载完成'));
        expect(
          find.text(length == 0 ? '0 B / 0 B' : '2 B 已接收'),
          findsOneWidget,
        );
        expect(find.textContaining('%'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('failed download retries only after explicit click', (
    tester,
  ) async {
    var requests = 0;
    var saves = 0;
    await prepareDownloadCache(
      tester,
      save: (path, _) async {
        saves++;
        expect(await File(path).readAsBytes(), [42, 255]);
        return true;
      },
    );
    final api = _api(
      DownloadClient((_) async {
        requests++;
        if (requests == 1) {
          return downloadJson({'ok': false, 'msg': 'Unavailable'}, 500);
        }
        return http.StreamedResponse(
          Stream.value([42, 255]),
          200,
          contentLength: 2,
        );
      }),
    );
    addTearDown(api.close);
    await tester.pumpWidget(
      MaterialApp(
        home: PanelScriptDownloadView(
          manager: PanelScriptFilesManager(api),
          file: downloadFile,
          onUnauthorized: (_) async => fail('Unexpected expiration'),
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('重新下载'));
    expect(requests, 1);
    expect(saves, 0);
    await tester.tap(find.text('重新下载'));
    await pumpUntilFound(tester, find.text('下载完成'));
    expect(requests, 2);
    expect(saves, 0);
    expect(find.text('Unavailable'), findsNothing);
    await tester.tap(find.text('保存到设备'));
    await pumpUntilFound(tester, find.text('文件已保存'));
    expect(saves, 1);
    expect(requests, 2);
    expect(tester.takeException(), isNull);
  });
}
