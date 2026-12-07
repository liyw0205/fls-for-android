import 'dart:convert';

import 'package:fls_for_android/features/panel_script_debug_view.dart';
import 'package:fls_for_android/features/panel_script_files_view.dart';
import 'package:fls_for_android/features/panel_script_pull_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_script_debug_manager.dart';
import 'package:fls_for_android/services/panel_script_files_manager.dart';
import 'package:fls_for_android/services/panel_script_pull_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_test_http.dart';
import 'script_layout_support.dart';
import 'panel_script_debug_recovery_test.dart'
    show debugProtocolRead, debugReceipt;

const _name = 'daily-regional-archive-verification.py';
const _task = '每日跨区域同步与归档结果核对任务';
const _proxy = '用于跨区域脚本下载与仓库同步的开发代理';
const _draft = 'print("draft retained")\n';
const _server = 'print("server revision")\n';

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
      final prefix = 'scripts-${brightness.name}-${size.width.toInt()}';

      testWidgets('$prefix files search, paging and keyboard', (tester) async {
        final requests = <http.Request>[];
        final api = _api((request) async {
          requests.add(request);
          expect(request.method, 'GET');
          expect(request.url.path, '/api/scripts/tree');
          return _json(
            _tree(page: int.parse(request.url.queryParameters['page']!)),
          );
        });
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          _files(api),
        );
        await _loaded(tester);
        await captureScriptLayout(tester, key, '$prefix-files');
        await tapScriptControl(tester, find.byTooltip('下一页'));
        await pumpUntil(
          tester,
          () => requests.last.url.queryParameters['page'] == '2',
        );
        await _loaded(tester);
        final field = find.byType(TextField);
        await revealScriptControl(tester, field, delta: -100);
        await focusScriptField(tester, field);
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pump(const Duration(milliseconds: 350));
        await focusScriptField(tester, field);
        await tester.enterText(field, 'archive');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await pumpUntil(
          tester,
          () => requests.last.url.queryParameters['q'] == 'archive',
        );
        await _loaded(tester);
        expect(requests.last.url.queryParameters['page'], '1');
        await revealScriptControl(tester, find.text(_name));
        expect(find.text(_name).hitTestable(), findsOneWidget);
        await captureScriptLayout(tester, key, '$prefix-files-keyboard');
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix editor conflict preserves draft and revision', (
        tester,
      ) async {
        final puts = <Map<String, dynamic>>[];
        final api = _api((request) async {
          if (request.url.path == '/api/scripts/tree') return _json(_tree());
          expect(request.url.path, '/api/scripts/file');
          if (request.method == 'GET') {
            return _json({
              'ok': true,
              'file': _file('print("before")\n', 'a' * 64),
            });
          }
          expect(request.method, 'PUT');
          expect(request.headers['x-csrf-token'], 'script-layout-csrf');
          puts.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _json({
            'ok': false,
            'code': 'revision_conflict',
            'msg': '文件已被其他编辑者修改，草稿仍保留',
            'current': _file(_server, 'b' * 64),
          }, 409);
        });
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          _files(api),
        );
        await _loaded(tester);
        await tapScriptControl(tester, find.text(_name));
        await pumpUntil(
          tester,
          () =>
              find.byType(TextField).evaluate().length == 1 &&
              tester.widget<TextField>(find.byType(TextField)).enabled == true,
        );
        await focusScriptField(tester, find.byType(TextField));
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pump(const Duration(milliseconds: 350));
        await focusScriptField(tester, find.byType(TextField));
        await tester.enterText(find.byType(TextField), _draft);
        await captureScriptLayout(tester, key, '$prefix-editor-keyboard');
        await tapScriptControl(tester, find.byTooltip('保存文件'));
        await pumpUntilFound(tester, find.text('文件版本冲突'));
        await tester.pump(const Duration(milliseconds: 350));
        for (final text in [_draft, _server]) {
          final preview = find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(text),
          );
          await revealScriptControl(tester, preview);
          expect(preview.hitTestable(), findsOneWidget);
        }
        await captureScriptLayout(tester, key, '$prefix-conflict');
        await tapScriptControl(tester, find.text('继续编辑'));
        await tester.pump(const Duration(milliseconds: 350));
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          _draft,
        );
        expect(puts, [
          {'path': _name, 'content': _draft, 'revision': 'a' * 64},
        ]);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix create validation and keyboard submit', (
        tester,
      ) async {
        final creates = <Map<String, dynamic>>[];
        final api = _api((request) async {
          if (request.method == 'GET') return _json(_tree());
          expect(request.method, 'POST');
          expect(request.url.path, '/api/scripts/file');
          expect(request.headers['x-csrf-token'], 'script-layout-csrf');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          creates.add(body);
          return _json({
            'ok': true,
            'path': body['path'],
            'kind': body['kind'],
          });
        });
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          _files(api),
        );
        await _loaded(tester);
        await tapScriptControl(tester, find.byTooltip('新建文件或目录'));
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(tester, find.text('创建'));
        await tester.pump();
        expect(find.text('请输入有效名称'), findsOneWidget);
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        final field = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );
        await captureScriptLayout(tester, key, '$prefix-create-before-focus');
        await focusScriptField(tester, field);
        await tester.enterText(field, 'archive-jobs');
        await captureScriptLayout(tester, key, '$prefix-create-keyboard');
        final type = find.text('文件');
        await revealScriptControl(tester, type);
        await captureScriptLayout(tester, key, '$prefix-create-type');
        expect(type.hitTestable(), findsOneWidget);
        await tester.tap(type);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(tester, find.text('文件夹').last);
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(tester, find.text('创建'));
        await pumpUntil(tester, () => creates.isNotEmpty);
        await _loaded(tester);
        expect(creates, [
          {'path': 'archive-jobs', 'kind': 'directory', 'content': ''},
        ]);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix rename references and delete cancellation', (
        tester,
      ) async {
        final previews = <String>[];
        final api = _api((request) async {
          expect(
            request.method,
            'GET',
            reason: 'Cancelled review must not change files or task references',
          );
          if (request.url.path == '/api/scripts/tree') return _json(_tree());
          previews.add(request.url.path);
          if (request.url.path.endsWith('/rename/preview')) {
            expect(request.url.queryParameters, {
              'path': _name,
              'new_name': 'renamed.py',
            });
            return _json({
              'ok': true,
              'preview': {
                'source': _name,
                'destination': 'renamed.py',
                'revision': 'c' * 64,
                'references': [
                  {
                    'id': 'task-1',
                    'name': _task,
                    'manual': true,
                    'before': {
                      'command': 'python scripts/$_name --region=all',
                      'config_path': 'scripts/config/archive.json',
                    },
                    'after': {
                      'command': 'python scripts/renamed.py --region=all',
                      'config_path': 'scripts/config/archive.json',
                    },
                  },
                ],
              },
            });
          }
          expect(request.url.path, '/api/scripts/delete/preview');
          return _json({
            'ok': true,
            'preview': {
              'path': _name,
              'kind': 'file',
              'revision': 'd' * 64,
              'size_bytes': 12345,
              'modified_at': '2026-11-29 10:00:00',
              'references': [
                {
                  'task_id': 'task-1',
                  'task_name': _task,
                  'fields': ['command', 'config_path'],
                },
              ],
            },
          });
        });
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          _files(api),
        );
        await _loaded(tester);
        await tapScriptControl(tester, find.byTooltip('文件操作'));
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(tester, find.text('重命名'));
        await tester.pump(const Duration(milliseconds: 350));
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        final name = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );
        await captureScriptLayout(tester, key, '$prefix-rename-before-focus');
        await focusScriptField(tester, name);
        await tester.enterText(name, 'renamed.py');
        await captureScriptLayout(tester, key, '$prefix-rename-keyboard');
        await tester.pumpAndSettle();
        expectScriptFieldTextVisible(tester, name, 'renamed.py');
        await captureScriptLayout(tester, key, '$prefix-rename-settled');
        await tapScriptControl(tester, find.text('检查引用'));
        await pumpUntilFound(tester, find.text('检查任务引用'));
        await tester.pump(const Duration(milliseconds: 350));
        await captureScriptLayout(
          tester,
          key,
          '$prefix-rename-review-before-focus',
        );
        final command = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is TextField && widget.decoration?.labelText == '改名后的命令',
          ),
        );
        await revealScriptControl(tester, command);
        await focusScriptField(tester, command);
        await tester.enterText(
          command,
          'python scripts/renamed.py --region=regional',
        );
        await captureScriptLayout(tester, key, '$prefix-rename-review');
        final config = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is TextField &&
                widget.decoration?.labelText == '改名后的配置路径',
          ),
        );
        await revealScriptControl(tester, config);
        await focusScriptField(tester, config);
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-rename-config');
        final configLabel = find.descendant(
          of: config,
          matching: find.text('改名后的配置路径'),
        );
        expect(
          tester.getRect(configLabel).top,
          greaterThanOrEqualTo(tester.getRect(command).bottom + 4),
          reason: 'The config label must not cross the command field border',
        );
        expect(
          tester.widget<TextField>(config).controller!.text,
          'scripts/config/archive.json',
        );
        await tester.enterText(config, 'scripts/config/renamed.json');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(command).controller!.text,
          'python scripts/renamed.py --region=regional',
        );
        expect(
          tester.widget<TextField>(config).controller!.text,
          'scripts/config/renamed.json',
        );
        await tapScriptControl(tester, find.text('取消'));
        tester.view.resetViewInsets();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(tester, find.byTooltip('文件操作'));
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(tester, find.text('删除文件'));
        await pumpUntilFound(tester, find.text('以下任务引用此文件。删除后这些任务可能无法运行。'));
        await tester.pump(const Duration(milliseconds: 350));
        await revealScriptControl(tester, find.text(_task));
        await captureScriptLayout(tester, key, '$prefix-delete-review');
        expect(find.text(_task).hitTestable(), findsOneWidget);
        await tapScriptControl(tester, find.text('取消'));
        await tester.pump(const Duration(milliseconds: 350));
        expect(previews, [
          '/api/scripts/rename/preview',
          '/api/scripts/delete/preview',
        ]);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix pull proxy, progress and real cancel', (
        tester,
      ) async {
        final posts = <http.Request>[];
        var started = false;
        var cancelled = false;
        final api = _api((request) async {
          if (request.url.path.endsWith('/pull-options')) {
            return _json({
              'ok': true,
              'proxies': [
                {'id': 'relay', 'name': _proxy, 'type': 'http'},
              ],
            });
          }
          if (request.url.path.endsWith('/repo-pull-history')) {
            return _json({'ok': true, 'items': []});
          }
          if (request.url.path.endsWith('/pull-history')) {
            return _json({
              'ok': true,
              'items': started ? [_pullJob(cancelled)] : [],
            });
          }
          if (request.method == 'GET') {
            expect(request.url.path, '/api/scripts/pull/${'b' * 32}');
            return _json({'ok': true, 'job': _pullJob(cancelled)});
          }
          expect(request.method, 'POST');
          expect(request.headers['x-csrf-token'], 'script-layout-csrf');
          posts.add(request);
          if (request.url.path.endsWith('/cancel')) {
            expect(request.url.path, '/api/scripts/pull/${'b' * 32}/cancel');
            cancelled = true;
          } else {
            expect(request.url.path, '/api/scripts/pull');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['url'], 'https://example.invalid/archive.py');
            expect(body['path'], 'jobs/archive.py');
            expect(body['proxy_id'], 'relay');
            expect(body['request_id'], matches(RegExp(r'^[a-f0-9]{32}$')));
            started = true;
          }
          return _json({'ok': true, 'job': _pullJob(cancelled)}, 202);
        });
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          PanelScriptPullView(
            manager: PanelScriptPullManager(api),
            currentPath: 'jobs',
            onUnauthorized: (_) async => fail('Unexpected 401'),
          ),
        );
        await pumpUntil(
          tester,
          () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
        );
        await tester.pump(const Duration(milliseconds: 350));
        await captureScriptLayout(tester, key, '$prefix-pull');
        await tapScriptControl(
          tester,
          find.byType(DropdownButtonFormField<String>),
        );
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(tester, find.text('$_proxy · http').last);
        await tester.pump(const Duration(milliseconds: 350));
        for (final entry in {
          'panel-script-pull-url': 'https://example.invalid/archive.py',
          'panel-script-pull-name': 'archive.py',
        }.entries) {
          final field = find.byKey(ValueKey(entry.key));
          await revealScriptControl(
            tester,
            field,
            delta: entry.key.endsWith('-url') ? -100 : 100,
          );
          await focusScriptField(tester, field);
          await tester.enterText(field, entry.value);
        }
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(tester, find.text('开始拉取'));
        await pumpUntil(tester, () => started);
        await revealScriptControl(tester, find.byType(LinearProgressIndicator));
        expect(
          tester
              .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator).last,
              )
              .value,
          isNull,
        );
        await revealScriptControl(tester, find.textContaining('总量未知'));
        await captureScriptLayout(tester, key, '$prefix-pull-progress');
        await tapScriptControl(tester, find.text('取消'));
        await pumpUntil(tester, () => cancelled);
        await revealScriptControl(tester, find.text('已取消'), delta: -100);
        expect(find.text('已取消').hitTestable(), findsOneWidget);
        expect(posts, hasLength(2));
        expect(jsonDecode(posts.last.body), isEmpty);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix debug running log and stop cancellation', (
        tester,
      ) async {
        var stopped = false;
        final writes = <http.Request>[];
        final api = _api((request) async {
          if (request.method == 'POST') {
            writes.add(request);
            expect(
              request.url.path,
              '/api/scripts/debug-runs/${'a' * 32}/stop',
            );
            expect(request.headers['x-csrf-token'], 'script-layout-csrf');
            stopped = true;
          }
          return _json({
            'ok': true,
            if (request.method == 'POST')
              'receipt': debugReceipt(
                'stop',
                id: jsonDecode(request.body)['request_id'] as String,
                target: 'a' * 32,
              ),
            'run': {
              'id': 'a' * 32,
              'path': 'regional/archive/$_name',
              'status': stopped ? 'stopped' : 'running',
              'running': !stopped,
              'returncode': stopped ? -15 : null,
              'error': '',
              'created_at': '2026-11-29 10:00:00',
              'updated_at': '2026-11-29 10:00:01',
            },
            'log':
                'INFO regional archive started\nWARNING upstream retry\nINFO checkpoint retained',
          });
        }, debug: true);
        addTearDown(api.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          PanelScriptDebugView(
            manager: PanelScriptDebugManager(api),
            initialRunId: 'a' * 32,
            onUnauthorized: (_) async => fail('Unexpected 401'),
          ),
        );
        await pumpUntilFound(
          tester,
          find.textContaining('INFO regional archive started'),
        );
        await tester.pump(const Duration(milliseconds: 350));
        final log = find.textContaining('INFO regional archive started');
        await revealScriptControl(tester, log);
        expect(log.hitTestable(), findsOneWidget);
        await captureScriptLayout(tester, key, '$prefix-debug');
        await tapScriptControl(tester, find.byTooltip('停止调试运行'));
        await tester.pump(const Duration(milliseconds: 350));
        await captureScriptLayout(tester, key, '$prefix-debug-stop');
        await tapScriptControl(tester, find.text('继续运行'));
        await tester.pump(const Duration(milliseconds: 350));
        expect(writes, isEmpty);
        await pumpUntil(
          tester,
          () =>
              tester
                  .widget<IconButton>(
                    find.widgetWithIcon(IconButton, Icons.stop_circle_outlined),
                  )
                  .onPressed !=
              null,
        );
        await tapScriptControl(tester, find.byTooltip('停止调试运行'));
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(tester, find.text('停止运行'));
        await pumpUntilFound(tester, find.text('已停止'));
        expect(writes, hasLength(1));
        expect(tester.takeException(), isNull);
      });
    }
  }
}

PanelApiClient _api(
  Future<http.Response> Function(http.Request) handler, {
  bool debug = false,
}) => PanelApiClient(
  baseUrl: 'https://panel.example',
  credentials: const PanelSessionCredentials(
    cookie: 'fls_native_session=script-layout',
    csrfToken: 'script-layout-csrf',
  ),
  actionStore: debug ? const SharedPanelActionStore() : null,
  client: panelMockClient((request) async {
    expect(request.headers['cookie'], 'fls_native_session=script-layout');
    if (debug) {
      final read = debugProtocolRead(request);
      if (read != null) return read;
    }
    return handler(request);
  }),
);

Widget _files(PanelApiClient api) => Scaffold(
  appBar: AppBar(title: const Text('脚本')),
  body: PanelScriptFilesView(
    embedded: true,
    manager: PanelScriptFilesManager(api),
    pullManager: PanelScriptPullManager(api),
    debugManager: PanelScriptDebugManager(api),
    onUnauthorized: (_) async => fail('Unexpected 401'),
  ),
);

Future<void> _loaded(WidgetTester tester) async {
  await pumpUntil(
    tester,
    () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
  );
  await tester.pump(const Duration(milliseconds: 350));
}

Map<String, dynamic> _tree({int page = 1}) => {
  'ok': true,
  'path': '',
  'parent': null,
  'page': page,
  'pages': 2,
  'total': 51,
  'limit': 50,
  'items': [
    {
      'name': _name,
      'path': _name,
      'kind': 'file',
      'size_bytes': 12345,
      'modified_at': '2026-11-29 10:00:00',
    },
  ],
};
Map<String, dynamic> _file(String content, String revision) => {
  'path': _name,
  'name': _name,
  'content': content,
  'revision': revision,
  'size_bytes': utf8.encode(content).length,
  'modified_at': '2026-11-29 10:00:00',
};
Map<String, dynamic> _pullJob(bool cancelled) => {
  'id': 'b' * 32,
  'request_id': 'a' * 32,
  'kind': 'file',
  'path': 'jobs/archive.py',
  'source_host': 'example.invalid',
  'status': cancelled ? 'cancelled' : 'downloading',
  'progress': {
    'state': 'indeterminate',
    'downloaded_bytes': 524288,
    'total_bytes': null,
    'percent': null,
  },
  'error_code': '',
  'created_at': '2026-11-29 10:00:00',
  'updated_at': '2026-11-29 10:00:01',
  'replayed': false,
};
http.Response _json(Object value, [int status = 200]) => utf8Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json'},
);
