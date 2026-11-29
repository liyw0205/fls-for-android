import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fls_for_android/features/panel_log_cleanup_view.dart';
import 'package:fls_for_android/features/panel_records_view.dart';
import 'package:fls_for_android/main.dart';
import 'package:fls_for_android/models/panel_records.dart';
import 'package:fls_for_android/services/panel_log_cleanup_manager.dart';
import 'package:fls_for_android/services/panel_records_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_log_cleanup_fixtures.dart';
import 'panel_test_http.dart';

const _title = '每日跨区域数据同步与归档结果核对任务';
const _message = '上游连接中断，已保留本次执行记录。\n请核对网络后再决定是否重试。';
const _filename = 'production-daily-archive-and-verification-worker.log';
const _rawLog = 'INFO startup\nWARNING retry\nINFO archive complete\n';
const _panelLabel = '用于每日归档与跨区域数据同步的开发测试面板';
const _file = PanelLogFile(
  filename: _filename,
  group: '每日数据同步与归档任务',
  sizeBytes: 12345678,
  modifiedAt: '2026-11-29 10:30:00',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final path = Platform.environment['FLS_UI_FONT'];
    if (path == null) return;
    final bytes = ByteData.sublistView(await File(path).readAsBytes());
    await (FontLoader('Roboto')..addFont(Future.value(bytes))).load();
    final monoPath = Platform.environment['FLS_UI_MONO_FONT'];
    if (monoPath != null) {
      final mono = ByteData.sublistView(await File(monoPath).readAsBytes());
      await (FontLoader('monospace')..addFont(Future.value(mono))).load();
    }
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(360, 640),
      const Size(900, 360),
      const Size(1280, 720),
    ]) {
      final prefix = 'records-${brightness.name}-${size.width.toInt()}';
      testWidgets('$prefix history filter, keyboard, CSV and detail', (
        tester,
      ) async {
        final requests = <http.Request>[];
        List<int>? savedBytes;
        String? savedFilename;
        final api = cleanupApi((request) async {
          requests.add(request);
          expect(request.method, 'GET');
          if (request.url.path == '/api/history/export') {
            return utf8Response('id,status\nhistory-1,failed\n', 200);
          }
          expect(request.url.path, '/api/history');
          final page = int.parse(request.url.queryParameters['page']!);
          return cleanupJson({
            'ok': true,
            'items': [
              {
                'id': 'history-$page',
                'task_id': 'daily-archive-verification',
                'task_name': _title,
                'command': 'python scripts/archive_and_verify.py --region=all',
                'status': 'failed',
                'start_at': '2026-11-29 10:00:00',
                'end_at': '2026-11-29 10:03:00',
                'duration_seconds': 180,
                'return_code': 2,
                'source': 'scheduler',
                'retry_attempt': 1,
                'max_retries': 3,
                'message': _message,
              },
            ],
            'page': page,
            'pages': 2,
            'total': 31,
          });
        });
        addTearDown(api.close);
        final key = await _mount(
          tester,
          size,
          brightness,
          Scaffold(
            appBar: AppBar(title: const Text('记录')),
            body: PanelRecordsView(
              manager: PanelRecordsManager(api),
              onUnauthorized: (_) async => fail('Unexpected 401'),
              saveFile: ({required bytes, required filename}) async {
                savedBytes = bytes;
                savedFilename = filename;
                return true;
              },
            ),
          ),
        );
        await _loaded(tester);
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-history');
        await _tap(tester, find.byTooltip('下一页'), PanelRecordsView);
        await pumpUntil(
          tester,
          () => requests.last.url.queryParameters['page'] == '2',
        );
        await _loaded(tester);
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        await _focus(tester, field);
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pumpAndSettle();
        await _focus(tester, field);
        await tester.enterText(field, 'archive');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await pumpUntil(
          tester,
          () => requests.last.url.queryParameters['q'] == 'archive',
        );
        await _loaded(tester);
        expect(requests.last.url.queryParameters['page'], '1');
        await _capture(tester, key, '$prefix-history-keyboard');
        FocusManager.instance.primaryFocus?.unfocus();
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        await _tap(tester, find.text('全部状态'), PanelRecordsView);
        await tester.pumpAndSettle();
        await tester.tap(find.text('失败').last);
        await pumpUntil(
          tester,
          () => requests.last.url.queryParameters['status'] == 'failed',
        );
        await _loaded(tester);
        await tester.pumpAndSettle();
        await _tap(tester, find.byTooltip('导出筛选结果 CSV'), PanelRecordsView);
        await pumpUntilFound(tester, find.text('历史记录已导出'));
        expect(savedBytes, utf8.encode('id,status\nhistory-1,failed\n'));
        expect(savedFilename, 'fls-history-export.csv');
        final export = requests.singleWhere(
          (request) => request.url.path == '/api/history/export',
        );
        expect(export.url.queryParameters['q'], 'archive');
        expect(export.url.queryParameters['status'], 'failed');
        await _tap(tester, find.text(_title), PanelRecordsView);
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-history-detail');
        for (final label in ['任务 ID', '开始时间', '结束时间']) {
          final finder = find.text(label);
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          final paragraph = tester.renderObject<RenderParagraph>(finder);
          final rows = paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: label.length),
              )
              .map((box) => box.top)
              .toSet();
          expect(rows, hasLength(1), reason: '$label must remain one label');
        }
        final command = find.text(
          'python scripts/archive_and_verify.py --region=all',
        );
        await tester.ensureVisible(command);
        await tester.pumpAndSettle();
        expect(command.hitTestable(), findsOneWidget);
        final message = find.text(_message);
        await tester.ensureVisible(message);
        await tester.pumpAndSettle();
        expect(message.hitTestable(), findsOneWidget);
        await _capture(tester, key, '$prefix-history-detail-end');
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix log search, original bytes and refresh retry', (
        tester,
      ) async {
        final requests = <http.Request>[];
        var failRead = false;
        List<int>? savedBytes;
        String? savedFilename;
        final api = cleanupApi((request) async {
          requests.add(request);
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/download')) {
            expect(request.url.path, '/api/logfile/$_filename/download');
            return utf8Response(_rawLog, 200);
          }
          expect(request.url.path, '/api/logfile/$_filename');
          return failRead
              ? cleanupJson({'ok': false, 'msg': '日志读取暂时失败，请保留当前内容并稍后重试'}, 503)
              : cleanupJson({
                  'ok': true,
                  'filename': _filename,
                  'lines': 4,
                  'log': _rawLog,
                });
        });
        addTearDown(api.close);
        final key = await _mount(
          tester,
          size,
          brightness,
          PanelLogFileView(
            manager: PanelRecordsManager(api),
            file: _file,
            onUnauthorized: (_) async => fail('Unexpected 401'),
            saveFile: ({required bytes, required filename}) async {
              savedBytes = bytes;
              savedFilename = filename;
              return true;
            },
          ),
        );
        await pumpUntilFound(tester, _line('INFO startup'));
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-log');
        final field = find.byType(TextField);
        await _focus(tester, field);
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pumpAndSettle();
        await _focus(tester, field);
        await tester.enterText(field, 'wArNiNg');
        await tester.pumpAndSettle();
        await _reveal(tester, _line('WARNING retry'), PanelLogFileView);
        expect(_line('INFO startup'), findsNothing);
        expect(
          tester
              .widget<SelectableText>(_line('WARNING retry'))
              .textSpan!
              .toPlainText(),
          '   2  WARNING retry',
        );
        expect(_line('WARNING retry').hitTestable(), findsOneWidget);
        await _capture(tester, key, '$prefix-log-keyboard');
        await _focus(tester, field);
        await tester.enterText(field, 'missing-line');
        await tester.pumpAndSettle();
        await _reveal(tester, find.text('没有匹配的日志内容'), PanelLogFileView);
        expect(find.text('没有匹配的日志内容').hitTestable(), findsOneWidget);
        await _capture(tester, key, '$prefix-log-empty-keyboard');
        await _reveal(tester, field, PanelLogFileView, delta: -100);
        await _focus(tester, field);
        await _tap(tester, find.byTooltip('清除搜索'), PanelLogFileView);
        FocusManager.instance.primaryFocus?.unfocus();
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        await _tap(tester, find.text('保存日志文件'), PanelLogFileView);
        await pumpUntilFound(tester, find.text('日志文件已保存'));
        expect(savedBytes, utf8.encode(_rawLog));
        expect(savedFilename, _filename);
        expect(
          requests.where((request) => request.url.path.endsWith('/download')),
          hasLength(1),
        );
        failRead = true;
        await tester.tap(find.byTooltip('刷新日志'));
        await pumpUntilFound(tester, find.text('重试'));
        await _reveal(tester, find.text('重试'), PanelLogFileView);
        await _capture(tester, key, '$prefix-log-retry');
        failRead = false;
        final reads = requests.length;
        await _tap(tester, find.text('重试'), PanelLogFileView);
        await pumpUntil(tester, () => requests.length > reads);
        await tester.pumpAndSettle();
        expect(find.text('重试'), findsNothing);
        await _reveal(tester, _line('INFO startup'), PanelLogFileView);
        expect(_line('INFO startup').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix cleanup file/group preview and cancel', (
        tester,
      ) async {
        final previews = <Map<String, dynamic>>[];
        var deletes = 0;
        final api = cleanupApi((request) async {
          if (request.url.path == cleanupPath) {
            deletes++;
            throw TestFailure('Cancel must never submit a deletion');
          }
          if (request.url.path == '$cleanupPath/capabilities') {
            expect(request.method, 'GET');
            return cleanupJson(cleanupCapabilities());
          }
          if (request.url.path == '$cleanupPath/preview') {
            expect(request.method, 'POST');
            expect(request.headers['x-csrf-token'], 'cleanup-csrf');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            previews.add(body);
            final groups = (body['groups'] as List?)?.cast<String>() ?? [];
            return cleanupJson(
              cleanupPreview(groups: groups, count: groups.isEmpty ? 1 : 2),
            );
          }
          expect(request.method, 'GET');
          expect(request.url.path, isIn(['/api/history', '/api/logs']));
          return cleanupJson({
            'ok': true,
            'items': request.url.path == '/api/history'
                ? []
                : [
                    for (var i = 0; i < 2; i++)
                      {
                        'filename': 'worker$i.log',
                        'group': 'Workers',
                        'size_bytes': 12,
                        'modified_at': '2026-11-29 10:30:00',
                        'version': 'd' * 64,
                        'busy': false,
                      },
                  ],
            'page': 1,
            'pages': 1,
            'total': request.url.path == '/api/history' ? 0 : 2,
          });
        });
        addTearDown(api.close);
        final recovery = PanelLogCleanupRecovery('https://fls.example');
        final key = await _mount(
          tester,
          size,
          brightness,
          Scaffold(
            appBar: AppBar(title: const Text('记录')),
            body: PanelRecordsView(
              manager: PanelRecordsManager(api),
              cleanupManager: PanelLogCleanupManager(
                api,
                panelId: 'https://fls.example',
                panelLabel: _panelLabel,
                recovery: recovery,
              ),
              onUnauthorized: (_) async => fail('Unexpected 401'),
            ),
          ),
        );
        await _loaded(tester);
        await _tap(tester, find.text('日志文件'), PanelRecordsView);
        await pumpUntilFound(tester, find.text('worker0.log'));
        await _tap(tester, find.byTooltip('日志清理记录'), PanelRecordsView);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('暂无清理记录'));
        await tester.pumpAndSettle();
        expect(find.text('暂无清理记录').hitTestable(), findsOneWidget);
        await _capture(tester, key, '$prefix-cleanup-history');
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await tester.pumpAndSettle();
        for (final groups in [false, true]) {
          await _tap(tester, find.byTooltip('选择清理日志'), PanelRecordsView);
          await pumpUntilFound(tester, find.text('分组'));
          if (groups) {
            await _tap(tester, find.text('分组'), PanelRecordsView);
          }
          await _tap(tester, find.text('worker0.log'), PanelRecordsView);
          await _tap(tester, find.byTooltip('预检查清理日志'), PanelRecordsView);
          await pumpUntilFound(tester, find.text('确认清理'));
          expect(
            previews.last,
            groups
                ? {
                    'groups': ['Workers'],
                  }
                : {
                    'files': [
                      {'filename': 'worker0.log', 'version': 'd' * 64},
                    ],
                  },
          );
          await _reveal(tester, find.text('确认清理'), PanelLogCleanupView);
          await _capture(
            tester,
            key,
            '$prefix-cleanup-${groups ? 'group' : 'file'}',
          );
          await _tap(tester, find.text('确认清理'), PanelLogCleanupView);
          await tester.pumpAndSettle();
          await _readDeletionWarning(tester);
          expect(find.text('确认删除').hitTestable(), findsOneWidget);
          expect(find.text('取消').hitTestable(), findsOneWidget);
          await _capture(
            tester,
            key,
            '$prefix-cleanup-${groups ? 'group' : 'file'}-confirm',
          );
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
          expect(deletes, 0);
          expect(recovery.operations, isEmpty);
          await tester.pageBack();
          await pumpUntilFound(tester, find.text('worker0.log'));
          await tester.pumpAndSettle();
        }
        expect(previews, hasLength(2));
        expect(tester.takeException(), isNull);
      });
    }
  }
}

Finder _line(String text) => find.byWidgetPredicate(
  (widget) =>
      widget is SelectableText &&
      widget.textSpan?.toPlainText().contains(text) == true,
);

Future<void> _reveal(
  WidgetTester tester,
  Finder target,
  Type page, {
  double delta = 100,
}) async {
  if (target.hitTestable().evaluate().isEmpty) {
    final scrollable = find
        .descendant(
          of: find.byType(page),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        )
        .first;
    await tester.scrollUntilVisible(target, delta, scrollable: scrollable);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target, Type page) async {
  await _reveal(tester, target, page);
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pump();
}

Future<void> _loaded(WidgetTester tester) => pumpUntil(
  tester,
  () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
);

Future<void> _focus(WidgetTester tester, Finder field) async {
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(editable);
  await tester.pumpAndSettle();
  final rect = tester.getRect(editable);
  final keyboardTop =
      tester.view.physicalSize.height - tester.view.viewInsets.bottom;
  final visible = rect.intersect(
    Rect.fromLTWH(0, 0, tester.view.physicalSize.width, keyboardTop),
  );
  expect(visible.width, greaterThanOrEqualTo(32));
  expect(visible.height, greaterThanOrEqualTo(32));
  expect(
    tester.hitTestOnBinding(visible.center).path.map((entry) => entry.target),
    contains(tester.renderObject(editable)),
  );
  await tester.tapAt(visible.center);
  await tester.pumpAndSettle();
  expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
}

Future<void> _readDeletionWarning(WidgetTester tester) async {
  const warning = '删除后无法恢复。';
  final text = find.byWidgetPredicate(
    (widget) => widget is Text && (widget.data?.endsWith(warning) ?? false),
  );
  await Scrollable.ensureVisible(tester.element(text), alignment: 1);
  await tester.pumpAndSettle();
  final paragraph = tester.renderObject<RenderParagraph>(text);
  final length = tester.widget<Text>(text).data!.length;
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: length - warning.length, extentOffset: length),
  );
  final scroller = find
      .ancestor(of: text, matching: find.byType(SingleChildScrollView))
      .first;
  final viewport = tester.getRect(scroller);
  for (final box in boxes) {
    final rect = box.toRect().shift(paragraph.localToGlobal(Offset.zero));
    expect(viewport.intersect(rect).height, closeTo(rect.height, 1));
    expect(viewport.intersect(rect).width, closeTo(rect.width, 1));
    expect(
      tester.hitTestOnBinding(rect.center).path.map((entry) => entry.target),
      contains(paragraph),
    );
  }
  expect(boxes, isNotEmpty);
}

Future<GlobalKey> _mount(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  Widget home,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildFlsTheme(brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  return key;
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  final directory = Platform.environment['FLS_UI_ARTIFACT_DIR'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(directory).create(recursive: true);
      await File(
        '$directory/$name.png',
      ).writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
