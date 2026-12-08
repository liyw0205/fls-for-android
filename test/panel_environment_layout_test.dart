import 'dart:convert';

import 'package:fls_for_android/features/panel_runtime_deps_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_runtime_deps_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_test_http.dart';
import 'script_layout_support.dart';

final _jobId = 'b' * 32;
const _package = 'regional-archive-verification-client-with-optional-adapters';
const _log = '读取区域归档清单\n核对安装依赖\n保留当前环境与上次日志';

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
      final prefix = 'environment-${brightness.name}-${size.width.toInt()}';

      testWidgets('$prefix dependency search, checks and keyboard', (
        tester,
      ) async {
        var page = 1;
        var query = '';
        var checks = 0;
        final api = _api((request) async {
          if (request.method == 'POST') {
            expect(request.url.path, '/api/deps/refresh');
            expect(jsonDecode(request.body), isEmpty);
            checks++;
            return _json({
              'ok': true,
              'time': '2026-11-29 18:27:43 +08:00',
              'packages': {
                'requests': '2.32.4',
                'APScheduler': '3.11.0',
                'optional-adapter': '不可用，请核对当前容器环境后安装',
              },
            });
          }
          expect(request.url.path, '/api/deps/packages');
          page = int.parse(request.url.queryParameters['page']!);
          query = request.url.queryParameters['q']!;
          return _packages(page: page, query: query);
        });
        addTearDown(api.close);
        final key = await _mount(tester, size, brightness, api);
        await _packagesReady(tester);
        await captureScriptLayout(tester, key, '$prefix-dependencies');
        expect(tester.takeException(), isNull);
        await tapScriptControl(tester, find.byTooltip('下一页'));
        await pumpUntil(tester, () => page == 2);
        await pumpUntilFound(tester, find.text('second-page-adapter'));
        await tapScriptControl(tester, find.byTooltip('上一页'));
        await pumpUntilFound(tester, find.text(_package));
        final search = _hint('搜索已安装依赖');
        await revealScriptControl(tester, search);
        expect(search.hitTestable(), findsOneWidget);
        await captureScriptLayout(tester, key, '$prefix-search-hint');
        expectScriptTextUnclipped(tester, find.text('搜索已安装依赖'));
        await tester.enterText(search, 'regional');
        await tester.pump(const Duration(milliseconds: 350));
        await pumpUntil(tester, () => query == 'regional' && page == 1);
        await pumpUntilFound(tester, find.byTooltip('清除搜索'));
        await tapScriptControl(tester, find.byTooltip('清除搜索'));
        await tester.pump(const Duration(milliseconds: 350));
        await pumpUntil(tester, () => query.isEmpty);
        await tapScriptControl(tester, find.byTooltip('检测核心依赖'));
        await pumpUntilFound(tester, find.text('核心依赖检测'));
        await revealScriptControl(tester, find.text('核心依赖检测'));
        await captureScriptLayout(tester, key, '$prefix-checks');
        final diagnosis = find.text('optional-adapter · 不可用，请核对当前容器环境后安装');
        await revealScriptControl(tester, diagnosis);
        expectScriptTextUnclipped(tester, diagnosis);
        expect(checks, 1);
        final field = _field('依赖包名');
        await revealScriptControl(tester, field, delta: -100);
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await focusScriptField(tester, field);
        await tester.enterText(field, 'requests[socks]>=2.32.3');
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-package-keyboard');
        expectScriptFieldTextVisible(tester, field, 'requests[socks]>=2.32.3');
        _hideKeyboard(tester);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.byTooltip('卸载 $_package'));
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-uninstall-confirm');
        _expectDialogTextUnclipped(tester);
        await revealScriptDialogTextEnd(tester, '依赖关系中的其他包或脚本可能受影响。');
        expectScriptDialogActionsReachable(tester, ['取消', '卸载']);
        await captureScriptLayout(tester, key, '$prefix-uninstall-confirm-end');
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect(checks, 1);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix runtime installation opens exact new job', (
        tester,
      ) async {
        var installs = 0;
        var runtimeReads = 0;
        String? installId;
        final api = _api((request) async {
          if (request.url.path == '/api/deps/packages') return _packages();
          if (request.url.path == '/api/runtime/status') {
            expect(request.method, 'GET');
            runtimeReads++;
            return _json({
              'ok': true,
              'items': [
                {
                  'key': 'python',
                  'name': 'Python',
                  'suffix': '.py',
                  'status': 'available',
                  'version': 'Python 3.12.11 / regional-archive-runtime',
                  'installable': false,
                },
                {
                  'key': 'node',
                  'name': 'Node.js',
                  'suffix': '.js',
                  'status': 'missing',
                  'detail': '当前容器尚未安装此运行器，将在当前环境补充安装',
                  'installable': true,
                },
              ],
            });
          }
          if (request.method == 'POST') {
            expect(request.url.path, '/api/install/runtime/node');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body.keys, ['request_id']);
            installId = body['request_id'] as String;
            expect(installId, matches(RegExp(r'^[a-f0-9]{32}$')));
            installs++;
            return _job(id: installId!, kind: 'runtime', package: 'Node.js');
          }
          expect(request.url.path, '/api/deps/install-log/$installId');
          expect(request.url.queryParameters['lines'], '600');
          return _job(id: installId!, kind: 'runtime', package: 'Node.js');
        });
        addTearDown(api.close);
        final key = await _mount(tester, size, brightness, api);
        await _packagesReady(tester);
        await _environmentTop(tester);
        await tapScriptControl(tester, find.text('运行器').first);
        await pumpUntilFound(tester, find.text('Node.js'));
        await captureScriptLayout(tester, key, '$prefix-runtimes');
        final detail = find.text('.js · 当前容器尚未安装此运行器，将在当前环境补充安装');
        await revealScriptControl(tester, detail);
        expectScriptTextUnclipped(tester, detail);
        await tapScriptControl(tester, find.byTooltip('安装Node.js'));
        await pumpUntilFound(tester, find.text('运行器安装'));
        await _jobReady(tester, '已完成');
        await revealScriptControl(tester, find.text(_log));
        await captureScriptLayout(tester, key, '$prefix-runtime-job');
        expect(installs, 1);
        await tester.pageBack();
        await pumpUntil(tester, () => runtimeReads == 2);
        await pumpUntilFound(tester, find.text('Node.js'));
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix history filters and opens read-only log', (
        tester,
      ) async {
        final kinds = <String>[];
        final api = _api((request) async {
          expect(request.method, 'GET');
          if (request.url.path == '/api/deps/packages') return _packages();
          if (request.url.path == '/api/deps/install-history') {
            final kind = request.url.queryParameters['kind']!;
            kinds.add(kind);
            return _json({
              'ok': true,
              'items': [
                _jobData(kind: kind == 'runtime' ? 'runtime' : 'dependency'),
              ],
            });
          }
          expect(request.url.path, '/api/deps/install-log/$_jobId');
          return _job();
        });
        addTearDown(api.close);
        final key = await _mount(tester, size, brightness, api);
        await _packagesReady(tester);
        await _environmentTop(tester);
        expectScriptSingleLineLabel(tester, find.text('运行器'));
        await tapScriptControl(tester, find.text('历史'));
        await pumpUntilFound(tester, find.textContaining('依赖安装 ·'));
        await captureScriptLayout(tester, key, '$prefix-history');
        expectScriptSingleLineLabel(tester, find.text('运行器').last);
        await tapScriptControl(tester, find.text('运行器').last);
        await pumpUntilFound(tester, find.textContaining('运行器安装 ·'));
        await tapScriptControl(tester, find.text('依赖').last);
        await pumpUntilFound(tester, find.textContaining('依赖安装 ·'));
        expect(kinds, ['', 'runtime', 'dependency']);
        await tapScriptControl(tester, find.textContaining('依赖安装 ·'));
        await _jobReady(tester, '已完成');
        await revealScriptControl(tester, find.text(_log));
        await captureScriptLayout(tester, key, '$prefix-history-log');
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix cancel loss queries same request without replay', (
        tester,
      ) async {
        var cancels = 0;
        var queries = 0;
        String? cancelId;
        final api = _api((request) async {
          if (request.method == 'POST') {
            expect(request.url.path, '/api/deps/install-cancel/$_jobId');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            cancelId = body['request_id'] as String;
            expect(cancelId, matches(RegExp(r'^[a-f0-9]{32}$')));
            cancels++;
            return http.Response('cancel response lost', 502);
          }
          if (request.url.path.contains('/install-cancel/')) {
            expect(
              request.url.path,
              '/api/deps/install-cancel/$_jobId/$cancelId',
            );
            queries++;
          } else {
            expect(request.url.path, '/api/deps/install-log/$_jobId');
          }
          return _job(status: cancels == 0 ? 'running' : 'cancelled');
        });
        addTearDown(api.close);
        final key = await _mount(tester, size, brightness, api, job: true);
        await _jobReady(tester, '安装中');
        await revealScriptControl(tester, find.text('取消作业'));
        await captureScriptLayout(tester, key, '$prefix-running');
        await tapScriptControl(tester, find.text('取消作业'));
        await tester.pump(const Duration(milliseconds: 350));
        await captureScriptLayout(tester, key, '$prefix-cancel-confirm');
        _expectDialogTextUnclipped(tester);
        await revealScriptDialogTextEnd(tester, '取消后请刷新环境状态。');
        expectScriptDialogActionsReachable(tester, ['继续运行', '请求取消']);
        await captureScriptLayout(tester, key, '$prefix-cancel-confirm-end');
        await tapScriptControl(tester, find.text('继续运行'));
        await tester.pump(const Duration(milliseconds: 350));
        expect(cancels, 0);
        await tapScriptControl(tester, find.text('取消作业'));
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(tester, find.text('请求取消'));
        await pumpUntil(tester, () => cancels == 1);
        await _jobTop(tester);
        await pumpUntilFound(tester, find.text('面板请求失败：HTTP 502'));
        expect(find.textContaining('cancel response lost'), findsNothing);
        expect(cancels, 1);
        expect(queries, 0);
        await tapScriptControl(tester, find.text('核对旧版取消请求'));
        await _jobReady(tester, '已取消');
        expect(cancels, 1);
        expect(queries, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('$prefix safety confirmation and independent retry', (
        tester,
      ) async {
        var confirmations = 0;
        var retries = 0;
        String? retryId;
        final api = _api((request) async {
          if (request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            if (request.url.path.contains('/install-recovery-confirm/')) {
              expect(
                request.url.path,
                '/api/deps/install-recovery-confirm/$_jobId',
              );
              expect(body, {'request_id': _jobId, 'confirm_not_running': true});
              confirmations++;
              return _job(status: 'failed', retry: true);
            }
            expect(request.url.path, '/api/deps/install-retry/$_jobId');
            retryId = body['request_id'] as String;
            expect(retryId, isNot(_jobId));
            retries++;
            return _job(id: retryId!, status: 'succeeded');
          }
          expect(
            request.url.path,
            '/api/deps/install-log/${retryId ?? _jobId}',
          );
          return _job(
            id: retryId ?? _jobId,
            status: retries > 0
                ? 'succeeded'
                : confirmations > 0
                ? 'failed'
                : 'unknown',
            safety: confirmations == 0,
            retry: confirmations > 0,
          );
        });
        addTearDown(api.close);
        final key = await _mount(tester, size, brightness, api, job: true);
        await _jobReady(tester, '结果未知');
        await tapScriptControl(tester, find.text('确认进程已停止'));
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-safety-confirm');
        _expectDialogTextUnclipped(tester);
        await revealScriptDialogTextEnd(tester, '否则可能同时修改同一 Python 环境。');
        expectScriptDialogActionsReachable(tester, ['取消', '我已确认进程停止']);
        await captureScriptLayout(tester, key, '$prefix-safety-confirm-end');
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect(confirmations, 0);
        await tapScriptControl(tester, find.text('确认进程已停止'));
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('我已确认进程停止'));
        await _jobReady(tester, '安装失败');
        await tapScriptControl(tester, find.text('明确重试'));
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-retry-confirm');
        _expectDialogTextUnclipped(tester);
        await revealScriptDialogTextEnd(tester, '避免覆盖仍在进行的包管理操作。');
        expectScriptDialogActionsReachable(tester, ['取消', '确认重试']);
        await captureScriptLayout(tester, key, '$prefix-retry-confirm-end');
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect(retries, 0);
        await tapScriptControl(tester, find.text('明确重试'));
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('确认重试'));
        await _jobReady(tester, '已完成');
        expect(confirmations, 1);
        expect(retries, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

PanelApiClient _api(Future<http.Response> Function(http.Request) handler) =>
    PanelApiClient(
      baseUrl: 'https://panel.example',
      credentials: const PanelSessionCredentials(
        cookie: 'fls_native_session=environment-layout',
        csrfToken: 'environment-layout-csrf',
      ),
      client: panelMockClient((request) async {
        expect(
          request.headers['cookie'],
          'fls_native_session=environment-layout',
        );
        if (request.method != 'GET') {
          expect(request.headers['x-csrf-token'], 'environment-layout-csrf');
        }
        return handler(request);
      }),
    );

Future<GlobalKey> _mount(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  PanelApiClient api, {
  bool job = false,
}) => mountScriptLayout(
  tester,
  size,
  brightness,
  job
      ? PanelInstallJobView(
          manager: PanelRuntimeDepsManager(api),
          installId: _jobId,
          onUnauthorized: (_) async => fail('Unexpected unauthorized response'),
        )
      : PanelRuntimeDepsView(
          manager: PanelRuntimeDepsManager(api),
          onUnauthorized: (_) async => fail('Unexpected unauthorized response'),
        ),
);

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Finder _hint(String hint) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.hintText == hint,
);

Future<void> _packagesReady(WidgetTester tester) async {
  await pumpUntilFound(tester, find.byType(SliverList, skipOffstage: false));
  await revealScriptControl(tester, find.text(_package));
}

Future<void> _environmentTop(WidgetTester tester) async {
  final scrollable = find
      .descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      )
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(position.minScrollExtent);
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _jobReady(WidgetTester tester, String status) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  final list = find.descendant(
    of: find.byType(PanelInstallJobView),
    matching: find.byType(ListView),
  );
  await pumpUntilFound(tester, list);
  await _jobTop(tester);
  await pumpUntilFound(tester, find.text('当前作业'));
  await revealScriptControl(tester, find.text(status));
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _jobTop(WidgetTester tester) async {
  final scrollable = find
      .descendant(
        of: find.descendant(
          of: find.byType(PanelInstallJobView),
          matching: find.byType(ListView),
        ),
        matching: find.byType(Scrollable),
      )
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(position.minScrollExtent);
  await tester.pump();
}

void _hideKeyboard(WidgetTester tester) {
  FocusManager.instance.primaryFocus?.unfocus();
  tester.view.viewInsets = FakeViewPadding.zero;
}

http.Response _packages({int page = 1, String query = ''}) => _json({
  'ok': true,
  'items': [
    {
      'name': page == 1 ? _package : 'second-page-adapter',
      'version': '2026.11.29.4',
    },
  ],
  'page': page,
  'pages': query.isEmpty ? 2 : 1,
  'total': query.isEmpty ? 51 : 1,
});

Map<String, Object?> _jobData({
  String? id,
  String kind = 'dependency',
  String package = _package,
  String status = 'succeeded',
  bool safety = false,
  bool retry = false,
}) => {
  'ok': true,
  'install_id': id ?? _jobId,
  'kind': kind,
  'operation': 'install',
  'package': package,
  'status': status,
  'status_label': switch (status) {
    'running' => '安装中',
    'cancelled' => '已取消',
    'unknown' => '结果未知',
    'failed' => '安装失败',
    _ => '已完成',
  },
  'running': status == 'running',
  'returncode': status == 'succeeded' ? 0 : null,
  'error': safety ? '面板曾重启，请先核对服务器上原安装进程的状态' : '',
  'log': _log,
  'retry_confirmation_required': safety,
  'retry_available': retry,
  'recovery_available': true,
  'updated_at': '2026-11-29 18:27:43 +08:00',
};

http.Response _job({
  String? id,
  String kind = 'dependency',
  String package = _package,
  String status = 'succeeded',
  bool safety = false,
  bool retry = false,
}) => _json(
  _jobData(
    id: id,
    kind: kind,
    package: package,
    status: status,
    safety: safety,
    retry: retry,
  ),
);

http.Response _json(Map<String, Object?> value) =>
    utf8Response(jsonEncode(value), 200);

void _expectDialogTextUnclipped(WidgetTester tester) {
  final paragraphs = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(RichText),
  );
  for (final element in paragraphs.evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    final natural = TextPainter(
      text: paragraph.text,
      textDirection: paragraph.textDirection,
      textAlign: paragraph.textAlign,
      textScaler: paragraph.textScaler,
      strutStyle: paragraph.strutStyle,
      textHeightBehavior: paragraph.textHeightBehavior,
    )..layout(maxWidth: paragraph.size.width);
    expect(
      natural.height,
      lessThanOrEqualTo(paragraph.size.height + 1),
      reason:
          'Dialog text must fit its render bounds ${paragraph.size}: ${paragraph.text.toPlainText()}',
    );
    natural.dispose();
  }
}
