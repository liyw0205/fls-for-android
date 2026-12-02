import 'dart:convert';

import 'package:fls_for_android/features/panel_proxy_view.dart';
import 'package:fls_for_android/models/panel_proxy.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_proxy_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_proxy_checks_test.dart' show checkFixture;
import 'panel_proxy_manager_test.dart' show proxyFixture, proxySession;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

const _name = '区域归档与每日脚本核对代理';
const _draftName = '区域归档代理的本地修改草稿';
const _host = 'regional-archive-verification.proxy.example.invalid';
const _remoteDns = 'SOCKS5（远程 DNS）';
const _target = 'https://regional-archive.example.invalid/verification';
final _revision = 'a' * 64;
final _latestRevision = 'c' * 64;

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
      final prefix = 'proxy-${brightness.name}-${size.width.toInt()}';

      testWidgets('$prefix list filters, search, paging and new draft cancel', (
        tester,
      ) async {
        final queries = <Map<String, String>>[];
        final api = _api((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/api/proxy/settings');
          final query = request.url.queryParameters;
          expect(query['limit'], '50');
          queries.add(query);
          return _json(_page(page: int.parse(query['page']!)));
        });
        addTearDown(api.close);
        final key = await _mount(tester, size, brightness, api);
        await _loaded(tester);
        await captureScriptLayout(tester, key, '$prefix-list');
        await tapScriptControl(tester, find.byTooltip('下一页'));
        await _loaded(tester);
        expect(queries.last['page'], '2');
        await _choose(
          tester,
          '代理类型',
          _remoteDns,
          inspect: true,
          beforeSelect: () =>
              captureScriptLayout(tester, key, '$prefix-filter-menu'),
        );
        await _loaded(tester);
        expect(queries.last['type'], 'socks5h');
        expect(queries.last['page'], '1');
        await captureScriptLayout(tester, key, '$prefix-type-filter');
        await _choose(tester, '启用状态', '已启用');
        await _loaded(tester);
        expect(queries.last['enabled'], '1');
        await _edit(tester, size, '搜索代理', '归档核对');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        _hideKeyboard(tester);
        await _loaded(tester);
        expect(queries.last['q'], '归档核对');
        expect(queries.last['page'], '1');
        await tapScriptControl(tester, find.byTooltip('新增代理'));
        await _loaded(tester);
        await _edit(tester, size, '代理名称', _draftName);
        await captureScriptLayout(tester, key, '$prefix-new-keyboard');
        _hideKeyboard(tester);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.byTooltip('返回代理列表'));
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-leave-confirm');
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(_field('代理名称')).controller!.text,
          _draftName,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        '$prefix credential intent, keyboard and save cancel keep draft',
        (tester) async {
          final api = _api((request) async {
            expect(request.method, 'GET');
            return _readSettings(request);
          });
          addTearDown(api.close);
          final key = await _mount(tester, size, brightness, api);
          await _openEditor(tester);
          await _choose(
            tester,
            '代理类型',
            _remoteDns,
            inspect: true,
            beforeSelect: () =>
                captureScriptLayout(tester, key, '$prefix-editor-menu'),
          );
          await captureScriptLayout(tester, key, '$prefix-editor-type');
          await _edit(tester, size, '代理端口', '1081');
          expect(
            tester.widget<TextField>(_field('代理端口')).keyboardType,
            TextInputType.number,
          );
          await captureScriptLayout(tester, key, '$prefix-port-keyboard');
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await _choose(tester, '用户名', '替换');
          await _edit(tester, size, '新用户名', 'fixture-user');
          expect(tester.widget<TextField>(_field('新用户名')).obscureText, isTrue);
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await _choose(tester, '密码', '替换');
          await _edit(tester, size, '新密码', 'fixture-only-password');
          expect(tester.widget<TextField>(_field('新密码')).obscureText, isTrue);
          await captureScriptLayout(tester, key, '$prefix-credential-keyboard');
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await _choose(tester, '用户名', '保持不变');
          expect(_field('新用户名'), findsNothing);
          await _choose(tester, '密码', '清空');
          expect(_field('新密码'), findsNothing);
          await _edit(tester, size, '代理名称', _draftName);
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.text('保存代理'));
          await tester.pumpAndSettle();
          await captureScriptLayout(tester, key, '$prefix-save-confirm');
          expectScriptTextUnclipped(
            tester,
            find.textContaining(_draftName).last,
          );
          await tapScriptControl(tester, find.text('取消'));
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextField>(_field('代理名称')).controller!.text,
            _draftName,
          );
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '$prefix conflict review retains local patch and current version',
        (tester) async {
          var saves = 0;
          final current = _proxy();
          final api = _api((request) async {
            if (request.method == 'GET') {
              return _readSettings(request, proxy: current);
            }
            expect(request.url.path, '/api/proxy/settings');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['action'], 'edit');
            expect(body['proxy_id'], 'p');
            expect(body['settings'], {'name': _draftName});
            expect(body['credentials'], isEmpty);
            saves++;
            if (saves == 1) {
              expect(body['version'], _revision);
              current.addAll({
                'name': '服务端已变更的区域归档代理配置',
                'host': 'current-regional-archive.proxy.example.invalid',
                'port': '2080',
                'version': _latestRevision,
                'reference_count': 48,
              });
              return _json({
                'ok': false,
                'saved': false,
                'conflict': true,
                'msg': '代理已被其他会话修改，请核对当前配置、关联任务及本地草稿后再决定是否合并。',
              }, 409);
            }
            expect(body['version'], _latestRevision);
            current['name'] = _draftName;
            return _saved(body['request_id'] as String);
          });
          addTearDown(api.close);
          final key = await _mount(tester, size, brightness, api);
          await _openEditor(tester);
          await _edit(tester, size, '代理名称', _draftName);
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await _save(tester);
          await _loaded(tester);
          expect(saves, 1);
          final review = find.widgetWithText(FilledButton, '核对当前代理');
          expect(
            review.hitTestable(at: const Alignment(0, -.9)),
            findsOneWidget,
          );
          expect(
            review.hitTestable(at: const Alignment(0, .9)),
            findsOneWidget,
          );
          expect(tester.getSize(review).height, greaterThanOrEqualTo(48));
          await captureScriptLayout(tester, key, '$prefix-conflict-banner');
          await tester.tap(review);
          await pumpUntilFound(tester, find.byType(AlertDialog));
          await tester.pump(const Duration(milliseconds: 350));
          await captureScriptLayout(tester, key, '$prefix-conflict-current');
          expectScriptTextUnclipped(
            tester,
            find.textContaining('关联任务：48').last,
          );
          await tapScriptControl(tester, find.text('保留草稿'));
          await _loaded(tester);
          expect(
            tester.widget<TextField>(_field('代理名称')).controller!.text,
            _draftName,
          );
          expect(saves, 1);
          await tapScriptControl(tester, find.text('核对当前代理'));
          await pumpUntilFound(tester, find.byType(AlertDialog));
          await tester.pump(const Duration(milliseconds: 350));
          await tapScriptControl(tester, find.text('合并本地改动'));
          await _loaded(tester);
          await _reveal(tester, _field('代理端口'));
          expect(
            tester.widget<TextField>(_field('代理端口')).controller!.text,
            '2080',
          );
          await captureScriptLayout(tester, key, '$prefix-merged');
          await _save(tester);
          await pumpUntilFound(tester, find.text('代理已保存'));
          await _loaded(tester);
          expect(saves, 2);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('$prefix lost save remains query-only across editor return', (
        tester,
      ) async {
        var saves = 0, queries = 0;
        var resolved = false;
        String? requestId;
        final recovery = PanelProxyRecovery();
        final api = _api((request) async {
          if (request.method == 'POST') {
            expect(request.url.path, '/api/proxy/settings');
            final body = jsonDecode(request.body) as Map;
            expect(body['settings'], {'name': _draftName});
            requestId = body['request_id'] as String;
            saves++;
            return http.Response('fixture response lost', 502);
          }
          if (request.url.path.startsWith('/api/proxy/requests/')) {
            expect(request.url.path, '/api/proxy/requests/$requestId');
            queries++;
            return _json({
              'ok': true,
              'request_id': requestId,
              'saved': resolved ? true : null,
              'state': resolved ? 'completed' : 'unknown',
              'resolved': resolved,
              'retry_allowed': false,
              if (resolved) ...{
                'proxy_id': 'p',
                'current_matches': true,
                'confirm_required': false,
              },
            });
          }
          return _readSettings(request);
        });
        addTearDown(api.close);
        final key = await _mount(
          tester,
          size,
          brightness,
          api,
          recovery: recovery,
        );
        await _openEditor(tester);
        await _edit(tester, size, '代理名称', _draftName);
        _hideKeyboard(tester);
        await tester.pumpAndSettle();
        await _save(tester);
        await pumpUntilFound(tester, find.text('原提交结果仍未知，暂不能再次保存'));
        await _loaded(tester);
        await captureScriptLayout(tester, key, '$prefix-save-unknown');
        expect(recovery.requestId, requestId);
        await revealScriptControl(tester, _field('代理名称'));
        expect(tester.widget<TextField>(_field('代理名称')).enabled, isFalse);
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '保存代理'))
              .onPressed,
          isNull,
        );
        expect(tester.getSize(_field('代理名称')).height, greaterThanOrEqualTo(48));
        await tapScriptControl(tester, find.text('查询原提交'));
        await _loaded(tester);
        expect(queries, 2);
        expect(saves, 1);
        await tapScriptControl(tester, find.byTooltip('返回代理列表'));
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('离开'));
        await _loaded(tester);
        await revealScriptControl(tester, find.text('有未确认的代理提交'));
        await captureScriptLayout(tester, key, '$prefix-list-recovery');
        resolved = true;
        await tapScriptControl(tester, find.text('查询原提交'));
        await _loaded(tester);
        expect(recovery.requestId, isNull);
        expect(queries, 3);
        expect(saves, 1);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        '$prefix draft diagnostics validate targets and never save settings',
        (tester) async {
          var starts = 0;
          final api = _api((request) async {
            if (request.method == 'GET') return _readSettings(request);
            expect(request.url.path, '/api/proxy/checks');
            final body = jsonDecode(request.body) as Map;
            expect(body['kind'], 'quality');
            expect(body['targets'], [_target]);
            expect(body['proxy_id'], 'p');
            expect(body['version'], _revision);
            expect(body['draft'], {
              'settings': {'name': _draftName},
              'credentials': {
                'username_action': 'keep',
                'password_action': 'keep',
              },
            });
            starts++;
            return _json({
              'ok': true,
              'check': checkFixture(
                id: body['request_id'] as String,
                name: _draftName,
                source: 'draft',
              )..['kind'] = 'quality',
            });
          });
          addTearDown(api.close);
          final key = await _mount(tester, size, brightness, api);
          await _openEditor(tester);
          await _edit(tester, size, '代理名称', _draftName);
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.byTooltip('检测草稿'));
          await tester.pumpAndSettle();
          await captureScriptLayout(tester, key, '$prefix-check-options');
          expectScriptSingleLineLabel(tester, find.text('连接'));
          expectScriptSingleLineLabel(tester, find.text('质量'));
          await _edit(
            tester,
            size,
            '检测目标（可选）',
            'https://example.invalid/?credential=fixture',
          );
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.text('开始检测'));
          await tester.pumpAndSettle();
          await revealScriptControl(
            tester,
            find.text('填写一个无凭据或查询串的 HTTP/HTTPS 地址'),
          );
          await captureScriptLayout(tester, key, '$prefix-invalid-target');
          expect(starts, 0);
          expectScriptTextUnclipped(
            tester,
            find.text('填写一个无凭据或查询串的 HTTP/HTTPS 地址'),
          );
          expect(
            tester.getSize(find.text('填写一个无凭据或查询串的 HTTP/HTTPS 地址')).width,
            greaterThanOrEqualTo(tester.getSize(_field('检测目标（可选）')).width - 1),
          );
          await tapScriptControl(tester, find.text('取消'));
          await tester.pumpAndSettle();
          expect(starts, 0);
          await tapScriptControl(tester, find.byTooltip('检测草稿'));
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.text('质量'));
          await _edit(tester, size, '检测目标（可选）', _target);
          await captureScriptLayout(tester, key, '$prefix-target-keyboard');
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.text('开始检测'));
          await pumpUntilFound(tester, find.text('未保存草稿'));
          await _loaded(tester);
          await captureScriptLayout(tester, key, '$prefix-draft-result');
          expect(starts, 1);
          expect(find.text('重新检测当前代理'), findsNothing);
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextField>(_field('代理名称')).controller!.text,
            _draftName,
          );
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '$prefix batch diagnostics preserve per-item identity and GitHub options',
        (tester) async {
          final bodies = <Map<String, dynamic>>[];
          final ids = <String>{};
          final api = _api((request) async {
            if (request.method == 'GET') return _json(_page(two: true));
            expect(request.url.path, '/api/proxy/checks');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['kind'], 'quality');
            expect(body['version'], _revision);
            expect(body.containsKey('draft'), isFalse);
            if (body['proxy_id'] == 'p') {
              expect(body['targets'], [_target]);
            } else {
              expect(body['proxy_id'], 'g');
              expect(body.containsKey('targets'), isFalse);
            }
            expect(ids.add(body['request_id'] as String), isTrue);
            bodies.add(body);
            return _json({
              'ok': true,
              'check': checkFixture(
                id: body['request_id'] as String,
                proxyId: body['proxy_id'] as String,
                name: body['proxy_id'] == 'p' ? _name : 'GitHub 区域归档加速代理',
              )..['kind'] = 'quality',
            });
          });
          addTearDown(api.close);
          final key = await _mount(tester, size, brightness, api);
          await _loaded(tester);
          for (final name in [_name, 'GitHub 区域归档加速代理']) {
            final checkbox = find.byWidgetPredicate(
              (widget) =>
                  widget is Checkbox && widget.semanticLabel == '选择 $name 检测',
            );
            await tapScriptControl(tester, checkbox);
          }
          await _listTop(tester);
          await tapScriptControl(tester, find.text('批量检测'));
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.text('取消'));
          await tester.pumpAndSettle();
          expect(bodies, isEmpty);
          await _listTop(tester);
          await tapScriptControl(tester, find.text('批量检测'));
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.text('质量'));
          await _edit(tester, size, '检测目标（可选）', _target);
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.text('开始检测'));
          await pumpUntilFound(tester, find.text('已处理 2 / 2'));
          await _loaded(tester);
          await captureScriptLayout(tester, key, '$prefix-batch-results');
          expect(bodies.map((body) => body['proxy_id']), ['p', 'g']);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '$prefix history filters, original check and retry cancel stay read-only',
        (tester) async {
          final queries = <Map<String, String>>[];
          final checkId = 'b' * 32;
          final api = _api((request) async {
            expect(request.method, 'GET');
            if (request.url.path == '/api/proxy/checks') {
              final query = request.url.queryParameters;
              expect(query['limit'], '25');
              queries.add(query);
              return _json({
                'ok': true,
                'items': [checkFixture(id: checkId, name: _name)],
                'page': int.parse(query['page']!),
                'pages': 2,
                'total': 26,
              });
            }
            if (request.url.path.startsWith('/api/proxy/checks/')) {
              expect(request.url.path, '/api/proxy/checks/$checkId');
              return _json({
                'ok': true,
                'check': checkFixture(id: checkId, name: _name),
              });
            }
            return _readSettings(request);
          });
          addTearDown(api.close);
          final recovery = PanelProxyRecovery()..checkIds.add(checkId);
          final key = await _mount(
            tester,
            size,
            brightness,
            api,
            recovery: recovery,
          );
          await _loaded(tester);
          await tapScriptControl(tester, find.byTooltip('检测历史'));
          await _loaded(tester);
          await _choose(tester, '检测类型', '质量检测');
          await _loaded(tester);
          await _choose(tester, '检测状态', '检测完成');
          await _loaded(tester);
          await tapScriptControl(tester, find.byTooltip('下一页'));
          await _loaded(tester);
          expect(queries.last['kind'], 'quality');
          expect(queries.last['status'], 'succeeded');
          expect(queries.last['page'], '2');
          await captureScriptLayout(tester, key, '$prefix-history');
          await tapScriptControl(tester, find.text('查询未确认检测'));
          await _loaded(tester);
          expect(recovery.checkIds, isEmpty);
          await captureScriptLayout(tester, key, '$prefix-check-result');
          await revealScriptControl(tester, find.text('HTTP 503 · 目标返回非成功状态'));
          expect(find.text('网络可达'), findsOneWidget);
          expectScriptTextUnclipped(tester, find.text('HTTP 503 · 目标返回非成功状态'));
          await tapScriptControl(tester, find.text('重新检测当前代理'));
          await pumpUntilFound(tester, find.byType(AlertDialog));
          await tester.pump(const Duration(milliseconds: 350));
          await captureScriptLayout(tester, key, '$prefix-retry-confirm');
          expectScriptTextUnclipped(tester, find.textContaining('配置与原检测一致'));
          await tapScriptControl(tester, find.text('取消'));
          await _loaded(tester);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

Map<String, Object?> _proxy() => {
  ...proxyFixture(name: _name, host: _host),
  'reference_count': 27,
};

Map<String, Object?> _page({
  int page = 1,
  bool two = false,
  Map<String, Object?>? proxy,
}) => {
  'ok': true,
  'items': [
    proxy ?? _proxy(),
    if (two)
      {
        ...proxyFixture(id: 'g', name: 'GitHub 区域归档加速代理'),
        'type': 'github',
        'url': 'https://github-archive.proxy.example.invalid/',
      },
  ],
  'page': page,
  'pages': 2,
  'total': 51,
};

http.Response _readSettings(
  http.Request request, {
  Map<String, Object?>? proxy,
}) {
  if (request.url.path == '/api/proxy/settings/p') {
    return _json({'ok': true, 'proxy': proxy ?? _proxy()});
  }
  expect(request.url.path, '/api/proxy/settings');
  return _json(_page(proxy: proxy));
}

http.Response _saved(String id) =>
    _json({'ok': true, 'request_id': id, 'saved': true, 'proxy_id': 'p'});

http.Response _json(Map<String, Object?> value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);

PanelApiClient _api(Future<http.Response> Function(http.Request) handler) =>
    PanelApiClient(
      baseUrl: 'https://panel.example',
      credentials: proxySession,
      client: panelMockClient((request) async {
        expect(request.headers['cookie'], proxySession.cookie);
        if (request.method != 'GET') {
          expect(request.headers['x-csrf-token'], proxySession.csrfToken);
        }
        return handler(request);
      }),
    );

Future<GlobalKey> _mount(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  PanelApiClient api, {
  PanelProxyRecovery? recovery,
}) => mountScriptLayout(
  tester,
  size,
  brightness,
  PanelProxyView(
    manager: PanelProxyManager(api),
    recovery: recovery,
    onUnauthorized: (_) async => fail('Unexpected unauthorized response'),
  ),
);

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Finder _dropdown(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is DropdownButtonFormField<String> &&
      widget.decoration.labelText == label,
);

Future<void> _loaded(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  final readiness = find.byWidgetPredicate(
    (widget) =>
        widget is IconButton &&
        const {
          '刷新代理',
          '刷新检测历史',
          '返回代理列表',
          '查询原检测',
          '刷新批量检测',
        }.contains(widget.tooltip),
  );
  await pumpUntil(tester, () {
    final buttons = tester.widgetList<IconButton>(readiness).toList();
    return buttons.isNotEmpty &&
        buttons.every((button) => button.onPressed != null);
  });
  await tester.pumpAndSettle();
}

Finder _listScrollable() => find
    .descendant(
      of: find.byType(ListView).first,
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> _listTop(WidgetTester tester) async {
  final position = tester.state<ScrollableState>(_listScrollable()).position;
  position.jumpTo(position.minScrollExtent);
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _reveal(WidgetTester tester, Finder control) async {
  if (control.evaluate().isEmpty) {
    await _listTop(tester);
    await tester.scrollUntilVisible(
      control,
      100,
      scrollable: _listScrollable(),
    );
  }
  await revealScriptControl(tester, control);
}

Future<void> _openEditor(WidgetTester tester) async {
  await _loaded(tester);
  await tapScriptControl(tester, find.text(_name));
  await _loaded(tester);
  await pumpUntilFound(tester, _field('代理名称'));
}

Future<void> _choose(
  WidgetTester tester,
  String label,
  String value, {
  bool inspect = false,
  Future<void> Function()? beforeSelect,
}) async {
  await _reveal(tester, _dropdown(label));
  await tapScriptControl(tester, _dropdown(label));
  await tester.pumpAndSettle();
  await beforeSelect?.call();
  if (inspect) expectScriptTextUnclipped(tester, find.text(value).last);
  await tapScriptControl(tester, find.text(value).last);
  await _loaded(tester);
  if (inspect) {
    final selected = find.descendant(
      of: _dropdown(label),
      matching: find.text(value),
    );
    expectScriptTextUnclipped(tester, selected);
    final field = tester.getRect(_dropdown(label));
    final text = tester.getRect(selected);
    expect(text.top, greaterThanOrEqualTo(field.top));
    expect(text.bottom, lessThanOrEqualTo(field.bottom));
  }
}

Future<void> _edit(
  WidgetTester tester,
  Size size,
  String label,
  String value,
) async {
  await _reveal(tester, _field(label));
  tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await _reveal(tester, _field(label));
  await focusScriptField(tester, _field(label));
  await tester.enterText(_field(label), value);
  await tester.pumpAndSettle();
  expectScriptFieldTextVisible(tester, _field(label), value);
}

void _hideKeyboard(WidgetTester tester) {
  FocusManager.instance.primaryFocus?.unfocus();
  tester.view.viewInsets = FakeViewPadding.zero;
}

Future<void> _save(WidgetTester tester) async {
  await tapScriptControl(tester, find.text('保存代理'));
  await tester.pumpAndSettle();
  await tapScriptControl(tester, find.text('确认保存'));
}
