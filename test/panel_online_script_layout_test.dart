import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_online_script_admin_view.dart';
import 'package:fls_for_android/features/panel_online_scripts_view.dart';
import 'package:fls_for_android/features/panel_online_source_operation_view.dart';
import 'package:fls_for_android/features/panel_script_debug_view.dart';
import 'package:fls_for_android/features/panel_script_import_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_online_scripts_manager.dart';
import 'package:fls_for_android/services/panel_script_debug_manager.dart';
import 'package:fls_for_android/services/panel_script_import_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_test_http.dart';
import 'script_layout_support.dart';
import 'panel_online_source_test_support.dart';
import 'panel_online_install_test_support.dart';
import 'panel_action_recovery_test.dart' show installationResponse;

const _script = '每日跨区域归档与同步结果核对脚本';
const _proxy = '用于跨区域脚本下载与任务源同步的开发代理';
const _task = '区域归档与完整性核对任务';
const _path = 'regional/archive/daily-regional-archive-verification.py';
const _draft = '[{"id":"draft","name":"本地草稿保留"}]';
const _current = '[{"id":"current","name":"服务器最新缓存"}]';
final _requestId = 'a' * 32;
final _jobId = 'b' * 32;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(360, 640),
      const Size(900, 360),
      const Size(1280, 720),
    ]) {
      final prefix = 'online-${brightness.name}-${size.width.toInt()}';

      testWidgets('$prefix HTML document uses native reading controls', (
        tester,
      ) async {
        final reads = <Uri>[];
        const document = '''
<h1 id="guide">归档安装说明</h1><p>每日归档结果。</p>
<ul><li>保留本机配置</li><li>核对归档结果</li></ul>
<blockquote>请保留原始数据。</blockquote>
<table><tr><th>运行环境</th><th>模式</th></tr>
<tr><td>本机归档</td><td>Full</td></tr></table>
<pre><code>python scripts/archive.py --region=all\n# 核对结果</code></pre>
<p><img src="https://tracking.example/image.png" alt="归档目录示意"></p>
<script>SECRET SCRIPT</script><iframe>SECRET FRAME</iframe>
''';
        final api = _api((request) async {
          expect(request.method, 'GET');
          reads.add(request.url);
          if (request.url.path == '/api/online-scripts/doc/demo') {
            return _json({
              'ok': true,
              'format': 'html',
              'content': document,
              'source_url': 'https://docs.example/scripts/readme.html',
              'size_bytes': utf8.encode(document).length,
            });
          }
          return _browseResponse(request);
        });
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          _catalog(api),
        );
        await _loaded(tester);
        await tapScriptControl(tester, find.text(_script));
        await _loaded(tester);
        await revealScriptControl(tester, find.text('文档'));
        await pumpUntilFound(tester, find.text('每日归档结果。'));
        await revealScriptControl(tester, find.text('归档安装说明'));
        await captureScriptLayout(tester, key, '$prefix-html-heading');
        await revealScriptControl(tester, find.text('本机归档'));
        await captureScriptLayout(tester, key, '$prefix-html-table');
        await revealScriptControl(tester, find.byTooltip('复制代码'));
        await captureScriptLayout(tester, key, '$prefix-html-code');
        expect(find.byType(Image), findsNothing);
        expect(find.textContaining('SECRET'), findsNothing);
        expect(find.textContaining('<h1'), findsNothing);
        expect(
          reads.where((uri) => uri.path == '/api/online-scripts/doc/demo'),
          hasLength(1),
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text(_script), findsOneWidget);
        expect(reads.any((uri) => uri.host != 'panel.example'), isFalse);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix catalog, document and install history', (
        tester,
      ) async {
        final reads = <Uri>[];
        var panelFileOpens = 0;
        final api = _api((request) async {
          expect(request.method, 'GET');
          reads.add(request.url);
          return _browseResponse(request);
        });
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          _catalog(api, onOpenPanelFiles: () => panelFileOpens++),
        );
        await _loaded(tester);
        await captureScriptLayout(tester, key, '$prefix-catalog');
        expectScriptSingleLineLabel(tester, find.text('搜索在线脚本'));
        for (final tooltip in ['面板文件', '安装历史', '脚本源管理']) {
          expect(find.byTooltip(tooltip).hitTestable(), findsOneWidget);
        }
        final readsBeforeFiles = reads.length;
        await tapScriptControl(tester, find.byTooltip('面板文件'));
        expect(panelFileOpens, 1);
        expect(reads.length, readsBeforeFiles);
        await tapScriptControl(tester, find.byTooltip('下一页'));
        await _loaded(tester);
        expect(reads.last.queryParameters['page'], '2');
        final search = find.byType(TextField);
        await focusScriptField(tester, search);
        await _keyboard(tester, size);
        await focusScriptField(tester, search);
        await tester.enterText(search, 'archive');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await _loaded(tester);
        expect(reads.last.queryParameters['q'], 'archive');
        expect(reads.last.queryParameters['page'], '1');
        await captureScriptLayout(tester, key, '$prefix-catalog-keyboard');
        _expectCatalogQueryVisible(tester, 'archive');
        for (final tooltip in ['面板文件', '安装历史', '脚本源管理', '清除搜索']) {
          expect(find.byTooltip(tooltip).hitTestable(), findsOneWidget);
        }
        await tapScriptControl(tester, find.text(_script));
        await _loaded(tester);
        _hideKeyboard(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await revealScriptControl(tester, find.text('文档'));
        await pumpUntilFound(tester, find.text('每日归档结果。'));
        await revealScriptControl(tester, find.text('每日归档结果。'));
        await captureScriptLayout(tester, key, '$prefix-document');
        await tester.pageBack();
        await tester.pumpAndSettle();
        _expectCatalogQueryVisible(tester, 'archive');
        await tapScriptControl(tester, find.byTooltip('安装历史'));
        await _loaded(tester);
        await captureScriptLayout(tester, key, '$prefix-install-history');
        await tapScriptControl(tester, find.byTooltip('下一页'));
        await _loaded(tester);
        final history = reads.lastWhere(
          (uri) => uri.path.endsWith('/install-history'),
        );
        expect(history.queryParameters['offset'], '30');
        expect(history.queryParameters['snapshot'], 'layout-snapshot');
        await tester.pageBack();
        await tester.pumpAndSettle();
        _expectCatalogQueryVisible(tester, 'archive');
        final catalogReadsBeforeClear = reads
            .where((uri) => uri.path == '/api/online-scripts/catalog')
            .length;
        await tapScriptControl(tester, find.byTooltip('清除搜索'));
        await _loaded(tester);
        final catalogReads = reads
            .where((uri) => uri.path == '/api/online-scripts/catalog')
            .toList();
        expect(catalogReads, hasLength(catalogReadsBeforeClear + 1));
        expect(catalogReads.last.queryParameters.containsKey('q'), isFalse);
        expect(catalogReads.last.queryParameters['page'], '1');
        expect(tester.widget<TextField>(search).controller!.text, isEmpty);
        expect(find.byTooltip('清除搜索'), findsNothing);
        expectScriptSingleLineLabel(tester, find.text('搜索在线脚本'));
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix install options and overwrite cancellation', (
        tester,
      ) async {
        final writes = <Map<String, dynamic>>[];
        final options = <Uri>[];
        final api = _api((request) async {
          if (request.method == 'GET') {
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (request.url.path.endsWith('/install-action-capabilities')) {
              return _json(installCapabilities());
            }
            if (request.url.path.contains('/install-options/')) {
              options.add(request.url);
            }
            return _browseResponse(request);
          }
          expect(request.method, 'POST');
          expect(request.url.path, '/api/online-scripts/install/demo');
          expect(request.headers['x-csrf-token'], 'online-layout-csrf');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['proxy_id'], 'long-proxy');
          expect(body['import_task'], isTrue);
          expect(body['enable_task'], isTrue);
          expect(body['task_indexes'], ['1', '2']);
          expect(body['force'], isFalse);
          expect(body['request_id'], matches(RegExp(r'^[a-f0-9]{32}$')));
          writes.add(body);
          return _json({
            'ok': false,
            'confirm_required': true,
            'retry_allowed': true,
            'request_id': body['request_id'],
            'receipt': installResult(
              'install',
              body['request_id'] as String,
              outcome: (
                'rejected',
                'not_attempted',
                'not_attempted',
                'not_attempted',
                'overwrite_confirmation_required',
              ),
            ),
            'msg': '目标已存在，请确认覆盖',
          }, 409);
        }, actionStore: const SharedPanelActionStore());
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          _catalog(api),
        );
        await _loaded(tester);
        await tapScriptControl(tester, find.text(_script));
        await _loaded(tester);
        await tapScriptControl(tester, find.text('安装 / 更新'));
        await _loaded(tester);
        await captureScriptLayout(tester, key, '$prefix-options');
        await tapScriptControl(
          tester,
          find.byType(DropdownButtonFormField<String>),
        );
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('$_proxy · github').last);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('导入附带任务'));
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('导入后启用任务'));
        await tapScriptControl(tester, find.text('$_task 1'));
        await tapScriptControl(tester, find.byTooltip('下一页'));
        await _loaded(tester);
        await tapScriptControl(tester, find.text('$_task 2'));
        final filter = find.byType(TextField);
        await revealScriptControl(tester, filter, delta: -100);
        await focusScriptField(tester, filter);
        await _keyboard(tester, size);
        await focusScriptField(tester, filter);
        await tester.enterText(filter, 'archive');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await _loaded(tester);
        expect(options.last.queryParameters['q'], 'archive');
        expect(options.last.queryParameters['page'], '1');
        await captureScriptLayout(tester, key, '$prefix-options-keyboard');
        expect(
          writes,
          isEmpty,
          reason: 'Changing installation options must not install',
        );
        _hideKeyboard(tester);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('继续 · 已选 2 个任务'));
        await pumpUntilFound(tester, find.text('原请求需要确认覆盖，尚未执行'));
        await tapScriptControl(tester, find.text('覆盖安装'));
        await pumpUntilFound(tester, find.text('覆盖已有脚本？'));
        await captureScriptLayout(tester, key, '$prefix-overwrite');
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect(
          writes,
          hasLength(1),
          reason: 'Cancellation must not force a second installation',
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix source conflict keeps draft after viewing current', (
        tester,
      ) async {
        var reads = 0;
        final writes = <Map<String, dynamic>>[];
        final api = _api((request) async {
          if (request.url.path.contains('/source-action-requests/')) {
            return _json({
              'ok': true,
              'receipt': sourceResult(
                'source_save',
                request.url.path.split('/').last,
                rejected: true,
              ),
            });
          }
          expect(request.url.path, '/api/online-scripts/source');
          if (request.method == 'GET') {
            reads++;
            return _json({
              'ok': true,
              'json_text': reads == 1 ? '[{"id":"old"}]' : _current,
              'cache_revision': (reads == 1 ? 'c' : 'd') * 64,
            });
          }
          expect(request.method, 'PUT');
          expect(request.headers['x-csrf-token'], 'online-layout-csrf');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body, {
            'json_text': _draft,
            'cache_revision': 'c' * 64,
            'request_id': matches(RegExp(r'^[a-f0-9]{32}$')),
            'record_result': true,
          });
          writes.add(body);
          return _json({'ok': false, 'msg': '缓存已变更，未保存'}, 409);
        }, actionStore: const SharedPanelActionStore());
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          Scaffold(
            appBar: AppBar(title: const Text('源 JSON')),
            body: PanelOnlineScriptSourceEditorView(
              manager: PanelOnlineScriptsManager(api),
              onUnauthorized: (_) async =>
                  fail('Unexpected unauthorized response'),
            ),
          ),
        );
        await _loaded(tester);
        final editor = find.byType(TextField);
        await expectScriptCjkGlyphs(tester, editor);
        final draftController = tester.widget<TextField>(editor).controller!;
        await focusScriptField(tester, editor);
        await _keyboard(tester, size);
        await focusScriptField(tester, editor);
        await tester.enterText(editor, _draft);
        await captureScriptLayout(tester, key, '$prefix-source-keyboard');
        await tapScriptControl(tester, find.text('保存'));
        await pumpUntilFound(tester, find.text('原源管理操作结果仍未知'));
        expect(reads, 1);
        await tapScriptControl(
          tester,
          find.descendant(
            of: find.byType(PanelOnlineSourceOperationView),
            matching: find.text('查询原操作结果'),
          ),
        );
        await pumpUntilFound(tester, find.text('原源管理请求已拒绝'));
        _hideKeyboard(tester);
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('读取当前缓存'),
          -100,
          scrollable: find
              .descendant(
                of: find.byType(PanelOnlineScriptSourceEditorView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tapScriptControl(tester, find.text('读取当前缓存'));
        await pumpUntil(tester, () => reads == 2);
        await revealScriptControl(tester, editor, delta: -100);
        await pumpUntil(
          tester,
          () => tester.widget<TextField>(editor).enabled == true,
        );
        await revealScriptControl(tester, find.text('查看当前'), delta: -100);
        await captureScriptLayout(tester, key, '$prefix-source-conflict');
        expect(draftController.text, _draft);
        await tapScriptControl(tester, find.text('查看当前'));
        await tester.pumpAndSettle();
        await revealScriptControl(tester, find.text(_current));
        await captureScriptLayout(tester, key, '$prefix-source-current');
        await tapScriptControl(tester, find.text('关闭'));
        await tester.pumpAndSettle();
        expect(draftController.text, _draft);
        await revealScriptControl(tester, find.text('保存'));
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
              .onPressed,
          isNull,
        );
        await revealScriptControl(tester, find.text('保留草稿并继续'), delta: -100);
        await tapScriptControl(tester, find.text('保留草稿并继续'));
        await tester.pumpAndSettle();
        expect(draftController.text, _draft);
        await revealScriptControl(tester, find.text('保存'));
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
              .onPressed,
          isNotNull,
        );
        expect(reads, 2);
        expect(writes, hasLength(1));
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix source refresh history stays read only', (
        tester,
      ) async {
        final reads = <String>[];
        final api = _api((request) async {
          expect(
            request.method,
            'GET',
            reason: 'Browsing source history must never synchronize',
          );
          reads.add(request.url.path);
          switch (request.url.path) {
            case '/api/online-scripts/refresh-options':
              return _json({'ok': true, 'proxies': _proxies});
            case '/api/online-scripts/refresh-history':
              return _json({
                'ok': true,
                'items': [
                  {
                    'request_id': _requestId,
                    'status': '结果未知',
                    'running': false,
                    'updated_at': '2026-11-29 10:00:00',
                  },
                ],
              });
            case '/api/online-scripts/refresh-status/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa':
              return _json({
                'ok': true,
                'request_id': _requestId,
                'status': 'unknown',
                'running': false,
                'active': false,
                'task_link_failure_count': 0,
              });
            case '/api/online-scripts/refresh-log/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa':
              return _json({
                'ok': true,
                'log':
                    'GET https://user:fixture-secret@example.invalid/source?token=fixture-token',
              });
            case '/api/online-scripts/source':
              return _json({
                'ok': true,
                'json_text': '[]',
                'cache_revision': 'c' * 64,
              });
            case '/api/online-scripts/import-tasks-history':
            case '/api/online-scripts/task-link-history':
              return _json({'ok': true, 'items': [], 'has_more': false});
            default:
              fail('Unexpected request: ${request.url}');
          }
        });
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          PanelOnlineScriptAdminView(
            manager: PanelOnlineScriptsManager(api),
            onUnauthorized: (_) async =>
                fail('Unexpected unauthorized response'),
          ),
        );
        await _loaded(tester);
        await captureScriptLayout(tester, key, '$prefix-refresh');
        for (final entry in [
          ('源 JSON', 1, 'json'),
          ('任务记录', 2, 'tasks'),
          ('源同步', 0, 'sync'),
        ]) {
          final label = find.text(entry.$1);
          await tester.ensureVisible(label);
          await tester.pumpAndSettle();
          final paragraph = tester.renderObject<RenderParagraph>(label);
          expect(
            paragraph.size.width,
            greaterThanOrEqualTo(
              paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5,
            ),
            reason: 'Source tab ${entry.$1} must paint its complete label',
          );
          expect(label.hitTestable(), findsOneWidget);
          await tester.tap(label);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          await _loaded(tester);
          expect(
            DefaultTabController.of(tester.element(label)).index,
            entry.$2,
          );
          if (entry.$2 == 1) {
            await pumpUntil(
              tester,
              () =>
                  tester.widget<TextField>(find.byType(TextField)).enabled ==
                  true,
            );
          } else if (entry.$2 == 0) {
            await revealScriptControl(tester, find.text('结果未知'));
          }
          await captureScriptLayout(tester, key, '$prefix-tabs-${entry.$3}');
        }
        await tapScriptControl(
          tester,
          find.byType(DropdownButtonFormField<String>),
        );
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('$_proxy · github').last);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('结果未知'));
        await pumpUntilFound(tester, find.text('脚本源同步状态'));
        await pumpUntil(
          tester,
          () =>
              tester
                  .widget<IconButton>(
                    find.byWidgetPredicate(
                      (widget) =>
                          widget is IconButton && widget.tooltip == '刷新状态',
                    ),
                  )
                  .onPressed !=
              null,
        );
        await tester.pumpAndSettle();
        expect(find.text('结果未知'), findsOneWidget);
        await revealScriptControl(tester, find.textContaining('GET https://'));
        await captureScriptLayout(tester, key, '$prefix-refresh-history');
        expect(find.textContaining('fixture-secret'), findsNothing);
        expect(find.textContaining('fixture-token'), findsNothing);
        expect(
          reads,
          contains('/api/online-scripts/refresh-status/$_requestId'),
        );
        expect(reads, contains('/api/online-scripts/refresh-log/$_requestId'));
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix task history and archive cancellation', (
        tester,
      ) async {
        final reads = <String>[];
        final api = _api((request) async {
          expect(
            request.method,
            'GET',
            reason: 'Cancelled archive must not change the original request',
          );
          reads.add(request.url.path);
          if (request.url.path.endsWith('-history')) {
            return _json({
              'ok': true,
              'items': [
                {
                  'request_id': _requestId,
                  'state': 'unknown',
                  'script_id': 'demo',
                  'script_name': _script,
                  'active': false,
                  'updated_at': '2026-11-29 10:00:00',
                },
              ],
              'has_more': false,
            });
          }
          expect(
            request.url.path,
            '/api/online-scripts/task-link-status/$_requestId',
          );
          return _json({
            'ok': true,
            'request_id': _requestId,
            'state': 'unknown',
            'script_id': 'demo',
            'script_name': _script,
            'active': false,
            'message':
                'https://user:fixture-secret@example.invalid/task?token=fixture-token',
          });
        });
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          Scaffold(
            appBar: AppBar(title: const Text('任务记录')),
            body: PanelOnlineScriptTaskHistoryView(
              manager: PanelOnlineScriptsManager(api),
              onUnauthorized: (_) async =>
                  fail('Unexpected unauthorized response'),
            ),
          ),
        );
        await _loaded(tester);
        await captureScriptLayout(tester, key, '$prefix-task-history');
        expect(find.textContaining('unknown'), findsNothing);
        expect(find.textContaining('结果未知'), findsOneWidget);
        expect(find.byIcon(Icons.help_outline), findsOneWidget);
        expect(find.byIcon(Icons.check_circle_outline), findsNothing);
        expectScriptSingleLineLabel(tester, find.text('任务导入'));
        expectScriptSingleLineLabel(tester, find.text('外部任务同步'));
        await tapScriptControl(tester, find.text('外部任务同步'));
        await _loaded(tester);
        await tapScriptControl(tester, find.text(_script));
        await pumpUntilFound(tester, find.text('外部任务同步记录'));
        await pumpUntilFound(tester, find.text('结果未知'));
        await revealScriptControl(tester, find.text('归档记录'));
        await captureScriptLayout(tester, key, '$prefix-task-unknown');
        expect(find.textContaining('fixture-secret'), findsNothing);
        expect(find.textContaining('fixture-token'), findsNothing);
        await tapScriptControl(tester, find.text('归档记录'));
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-task-archive');
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect(
          reads,
          contains('/api/online-scripts/task-link-status/$_requestId'),
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        '$prefix import upload and cancellation retain job identity',
        (tester) async {
          final temp = Directory.systemTemp.createTempSync(
            'fls-layout-import-',
          );
          addTearDown(() => temp.deleteSync(recursive: true));
          const filename = 'daily-regional-archive-verification.zip';
          final source = File('${temp.path}/fixture.upload')
            ..writeAsStringSync('fixture-archive-bytes');
          final writes = <http.Request>[];
          var cancelled = false;
          var uploaded = false;
          String? originalId;
          final api = _api((request) async {
            if (request.method == 'POST') {
              expect(request.headers['x-csrf-token'], 'online-layout-csrf');
              writes.add(request);
              if (request.url.path == '/api/scripts/import') {
                final body = utf8.decode(request.bodyBytes);
                expect(body, contains('filename="$filename"'));
                expect(body, contains('regional/archive/verified-archive'));
                expect(body, contains('fixture-archive-bytes'));
                originalId = RegExp(
                  r'name="request_id"\r\n\r\n([a-f0-9]{32})',
                ).firstMatch(body)?.group(1);
                expect(originalId, isNotNull);
                uploaded = true;
              } else {
                expect(request.url.path, '/api/scripts/import/$_jobId/cancel');
                expect(jsonDecode(request.body), isEmpty);
                cancelled = true;
              }
              return _json({
                'ok': true,
                'job': _importJob(originalId!, cancelled),
              });
            }
            expect(request.method, 'GET');
            if (request.url.path == '/api/scripts/import-history') {
              return _json({
                'ok': true,
                'items': uploaded ? [_importJob(originalId!, cancelled)] : [],
              });
            }
            expect(request.url.path, '/api/scripts/import/$_jobId');
            return _json({
              'ok': true,
              'job': _importJob(originalId!, cancelled),
            });
          });
          addTearDown(api.close);
          final key = await mountScriptLayout(
            tester,
            size,
            brightness,
            PanelScriptImportView(
              manager: PanelScriptImportManager(api),
              currentPath: 'regional/archive',
              onUnauthorized: (_) async =>
                  fail('Unexpected unauthorized response'),
              pickFile: () async => PanelScriptImportSource(
                path: source.path,
                filename: filename,
                sizeBytes: source.lengthSync(),
              ),
            ),
          );
          await _loaded(tester);
          await tapScriptControl(tester, find.byTooltip('选择文件'));
          await pumpUntilFound(tester, find.text(filename));
          final name = find.byType(TextField);
          await captureScriptLayout(tester, key, '$prefix-import-before-focus');
          await focusScriptField(tester, name);
          await _keyboard(tester, size);
          await focusScriptField(tester, name);
          await tester.enterText(name, 'verified-archive');
          await captureScriptLayout(tester, key, '$prefix-import-keyboard');
          await tapScriptControl(tester, find.text('上传并导入'));
          await pumpUntilFound(tester, find.byTooltip('取消导入'));
          await revealScriptControl(tester, find.byTooltip('取消导入'));
          await captureScriptLayout(tester, key, '$prefix-import-processing');
          await tapScriptControl(tester, find.byTooltip('取消导入'));
          await pumpUntil(tester, () => cancelled);
          await pumpUntilFound(tester, find.text('已取消'));
          await captureScriptLayout(tester, key, '$prefix-import-cancelled');
          expect(writes, hasLength(2));
          expect(writes.last.url.path, '/api/scripts/import/$_jobId/cancel');
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('$prefix original debug request query never starts or stops', (
        tester,
      ) async {
        final reads = <String>[];
        final api = _api((request) async {
          expect(
            request.method,
            'GET',
            reason: 'Unknown debug results must remain read only',
          );
          reads.add(request.url.path);
          if (request.url.path == '/api/scripts/debug-runs') {
            return _json({
              'ok': true,
              'runs': [_debugRun()],
            });
          }
          if (request.url.path == '/api/scripts/debug-requests/$_requestId') {
            return _json({'ok': true, 'run': _debugRun()});
          }
          expect(request.url.path, '/api/scripts/debug-runs/$_jobId');
          return _json({
            'ok': true,
            'run': _debugRun(),
            'log':
                'INFO archive checkpoint retained\nWARN process result unknown',
          });
        });
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          PanelScriptDebugHistoryView(
            manager: PanelScriptDebugManager(api),
            onUnauthorized: (_) async =>
                fail('Unexpected unauthorized response'),
          ),
        );
        await _loaded(tester);
        await captureScriptLayout(tester, key, '$prefix-debug-history');
        await tapScriptControl(tester, find.byTooltip('查询原调试提交'));
        await tester.pumpAndSettle();
        await _keyboard(tester, size);
        final field = find.byType(TextField);
        await focusScriptField(tester, field);
        await tester.enterText(field, _requestId);
        await captureScriptLayout(tester, key, '$prefix-debug-query');
        await tapScriptControl(tester, find.text('查询'));
        await pumpUntilFound(tester, find.text('结果未知'));
        _hideKeyboard(tester);
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-debug-unknown');
        expect(find.byTooltip('停止调试运行'), findsNothing);
        expect(find.text('重新运行'), findsNothing);
        expect(reads, contains('/api/scripts/debug-requests/$_requestId'));
        expect(reads, contains('/api/scripts/debug-runs/$_jobId'));
        expect(tester.takeException(), isNull);
      });
    }
  }
}

void _expectCatalogQueryVisible(WidgetTester tester, String query) {
  final field = find.byType(TextField);
  expectScriptFieldTextVisible(tester, field, query);
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  final render = tester.state<EditableTextState>(editable).renderEditable;
  final bounds = (Offset.zero & render.size).inflate(1);
  final boxes = render.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: query.length),
  );
  for (final box in boxes) {
    expect(
      bounds.contains(box.toRect().topLeft) &&
          bounds.contains(box.toRect().bottomRight),
      isTrue,
      reason: 'Short search query must fit in full: $query, $bounds, $box',
    );
  }
}

Widget _catalog(PanelApiClient api, {VoidCallback? onOpenPanelFiles}) =>
    Scaffold(
      appBar: AppBar(title: const Text('在线脚本')),
      body: PanelOnlineScriptsView(
        manager: PanelOnlineScriptsManager(api),
        onUnauthorized: (_) async => fail('Unexpected unauthorized response'),
        onOpenPanelFiles:
            onOpenPanelFiles ?? () => fail('Unexpected panel files navigation'),
      ),
    );

PanelApiClient _api(
  Future<http.Response> Function(http.Request) handler, {
  PanelActionStore? actionStore,
}) => PanelApiClient(
  baseUrl: 'https://panel.example',
  actionStore: actionStore,
  credentials: const PanelSessionCredentials(
    cookie: 'fls_native_session=online-layout',
    csrfToken: 'online-layout-csrf',
  ),
  client: panelMockClient((request) async {
    expect(request.headers['cookie'], 'fls_native_session=online-layout');
    final protocol = sourceProtocolRead(request);
    if (protocol != null) return protocol;
    return handler(request);
  }),
);

Future<void> _loaded(WidgetTester tester) async {
  await pumpUntil(
    tester,
    () =>
        find.byType(LinearProgressIndicator).evaluate().isEmpty &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty,
  );
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _keyboard(WidgetTester tester, Size size) async {
  tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

void _hideKeyboard(WidgetTester tester) {
  tester.view.resetViewInsets();
  FocusManager.instance.primaryFocus?.unfocus();
}

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

final _proxies = [
  {'id': 'direct', 'name': '直连', 'type': ''},
  {'id': 'long-proxy', 'name': _proxy, 'type': 'github'},
];

final _scriptData = {
  'id': 'demo',
  'name': _script,
  'type': 'raw',
  'link_name': 'regional/archive/daily-regional-archive-verification.py',
  'description': '跨区域归档、同步并核对每日结果。',
  'has_install': true,
  'has_doc': true,
  'has_tasks': true,
  'task_count': 21,
};

http.Response _browseResponse(http.Request request) {
  switch (request.url.path) {
    case '/api/online-scripts/catalog':
      return _json({
        'ok': true,
        'items': [_scriptData],
        'page': int.parse(request.url.queryParameters['page']!),
        'pages': 2,
        'total': 21,
      });
    case '/api/online-scripts/detail/demo':
      return _json({'ok': true, 'item': _scriptData});
    case '/api/online-scripts/doc/demo':
      return _json({
        'ok': true,
        'format': 'markdown',
        'content': '# 归档核对\n\n每日归档结果。',
        'source_url': 'https://example.invalid/README.md',
        'size_bytes': 48,
      });
    case '/api/online-scripts/install-options/demo':
      final page = int.parse(request.url.queryParameters['page']!);
      return _json({
        'ok': true,
        'script_id': 'demo',
        'proxies': _proxies,
        'items': [
          {
            'index': page,
            'name': '$_task $page',
            'cron': '0 0 * * *',
            'command': 'python scripts/archive.py --region=all',
            'valid': true,
            'variable_names': ['ARCHIVE_REGION'],
          },
        ],
        'page': page,
        'pages': 2,
        'total': 21,
      });
    case '/api/online-scripts/install-history':
      final offset = int.parse(request.url.queryParameters['offset']!);
      return _json({
        'ok': true,
        'items': [
          {
            'id': _jobId,
            'script_id': 'demo',
            'script_name': _script,
            'status': '已完成',
            'running': false,
            'start_time': '2026-11-29 10:00:00',
          },
        ],
        'offset': offset,
        'limit': 30,
        'total': 31,
        'has_more': offset == 0,
        'snapshot': 'layout-snapshot',
      });
    default:
      fail('Unexpected request: ${request.method} ${request.url}');
  }
}

Map<String, dynamic> _importJob(String requestId, bool cancelled) => {
  'id': _jobId,
  'request_id': requestId,
  'kind': 'zip',
  'path': 'regional/archive/verified-archive',
  'source_host': 'local-upload',
  'status': cancelled ? 'cancelled' : 'processing',
  'progress': {
    'phase': cancelled ? 'cancelled' : 'extracting',
    'uploaded_bytes': 21,
    'processed_bytes': 12,
    'total_bytes': null,
    'total_files': null,
  },
  'error_code': '',
  'created_at': '2026-11-29 10:00:00',
  'updated_at': '2026-11-29 10:00:01',
  'replayed': false,
};

Map<String, dynamic> _debugRun() => {
  'id': _jobId,
  'request_id': _requestId,
  'path': _path,
  'status': 'unknown',
  'running': false,
  'active': false,
  'returncode': null,
  'error': '',
  'created_at': '2026-11-29 10:00:00',
  'updated_at': '2026-11-29 10:00:01',
};
