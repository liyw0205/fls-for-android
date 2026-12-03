import 'dart:convert';

import 'package:fls_for_android/features/panel_config_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_config_manager.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_test_http.dart';
import 'script_layout_support.dart';

final _revision = 'a' * 64;
final _latestRevision = 'c' * 64;
const _source =
    'https://scripts.example.invalid/regional/archive/每日归档核对/index.json';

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
      final prefix = 'config-${brightness.name}-${size.width.toInt()}';

      testWidgets('$prefix groups, keyboard and cancelled refresh keep draft', (
        tester,
      ) async {
        var reads = 0;
        final api = _api((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/api/config/settings');
          reads++;
          return _json(_config());
        });
        addTearDown(api.close);
        final key = await _mount(tester, size, brightness, api);
        await _loaded(tester);
        await captureScriptLayout(tester, key, '$prefix-overview');
        expect(
          tester.getRect(_field('面板端口')).top -
              tester
                  .getRect(find.byType(DropdownButtonFormField<String>).first)
                  .bottom,
          greaterThanOrEqualTo(12),
          reason: 'Adjacent configuration inputs need room for their labels',
        );
        await tapScriptControl(
          tester,
          find.byType(DropdownButtonFormField<String>).first,
        );
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('编辑杂志风').last);
        await tester.pumpAndSettle();
        await _edit(tester, size, '面板端口', '5701');
        expect(
          tester.widget<TextField>(_field('面板端口')).keyboardType,
          TextInputType.number,
        );
        await captureScriptLayout(tester, key, '$prefix-port-keyboard');
        await _edit(tester, size, '在线脚本源', _source);
        await captureScriptLayout(tester, key, '$prefix-source-keyboard');
        final controller = tester
            .widget<TextField>(_field('在线脚本源'))
            .controller!;
        _hideKeyboard(tester);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.byTooltip('刷新配置'));
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-refresh-confirm');
        _expectDialogTextUnclipped(tester);
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect(controller.text, _source);
        expect(reads, 1);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        '$prefix save impacts stay reachable and cancel writes zero',
        (tester) async {
          final api = _api((request) async {
            expect(request.method, 'GET');
            return _json(_config());
          });
          addTearDown(api.close);
          final key = await _mount(tester, size, brightness, api);
          await _loaded(tester);
          await _edit(tester, size, '面板端口', '5701');
          await _edit(tester, size, '在线脚本源', _source);
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await revealScriptControl(tester, _field('单个日志最大大小（MB）'));
          expectScriptTextUnclipped(tester, find.text('单个日志最大大小（MB）'));
          await tapScriptControl(tester, find.text('清除登录 Token'));
          await tapScriptControl(tester, find.text('启用登录后安全验证'));
          await tapScriptControl(tester, find.text('保存配置'));
          await tester.pumpAndSettle();
          expect(find.text('确认保存配置'), findsOneWidget);
          expect(find.textContaining('清除登录 Token'), findsWidgets);
          expect(find.textContaining('日志清理并重载任务调度器'), findsOneWidget);
          expect(find.textContaining('端口变更保存后需重启'), findsOneWidget);
          await captureScriptLayout(tester, key, '$prefix-save-confirm');
          _expectDialogTextUnclipped(tester);
          await _revealDialogTextEnd(tester, '当前连接不会自动切换');
          _expectDialogActionsReachable(tester, ['取消', '确认保存']);
          await captureScriptLayout(tester, key, '$prefix-save-confirm-end');
          await tapScriptControl(tester, find.text('取消'));
          await tester.pumpAndSettle();
          await revealScriptControl(tester, _field('面板端口'), delta: -100);
          expect(
            tester.widget<TextField>(_field('面板端口')).controller!.text,
            '5701',
          );
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '$prefix conflict review keeps draft and merges exact patch',
        (tester) async {
          var saves = 0;
          final config = _config();
          final api = _api((request) async {
            if (request.method == 'GET') return _json(config);
            expect(request.url.path, '/api/config/settings');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['settings'], {'port': 5701});
            expect(body['credentials'], isEmpty);
            saves++;
            if (saves == 1) {
              expect(body['expected_revision'], _revision);
              config['revision'] = _latestRevision;
              (config['settings'] as Map<String, Object?>).addAll({
                'theme': 'editorial',
                'port': 5702,
                'online_script_source': _source,
                'log_cleanup_minutes': 45,
                'log_max_size_mb': 27,
                'log_keep_per_task': 19,
                'task_timeout_seconds': 3600,
                'random_delay_seconds': 17,
                'task_types': {'py': true, 'sh': false, 'js': true},
              });
              return _json({
                'ok': false,
                'conflict': true,
                'msg': '配置已变化，草稿未覆盖服务端',
              }, 409);
            }
            expect(body['expected_revision'], _latestRevision);
            (config['settings'] as Map)['port'] = 5701;
            return _result(body['request_id'] as String);
          });
          addTearDown(api.close);
          final key = await _mount(tester, size, brightness, api);
          await _loaded(tester);
          await _edit(tester, size, '面板端口', '5701');
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await _save(tester);
          await _writesAvailable(tester);
          await _openConflict(tester);
          await tester.pumpAndSettle();
          await captureScriptLayout(tester, key, '$prefix-conflict');
          _expectDialogTextUnclipped(tester);
          await _revealDialogTextEnd(tester, '其余字段采用服务端值。');
          _expectDialogActionsReachable(tester, [
            '继续保留草稿',
            '保留修改并合并',
            '读取服务器版本',
          ]);
          await captureScriptLayout(tester, key, '$prefix-conflict-end');
          await tapScriptControl(tester, find.text('继续保留草稿'));
          await tester.pumpAndSettle();
          expect(saves, 1);
          await revealScriptControl(tester, _field('面板端口'));
          expect(
            tester.widget<TextField>(_field('面板端口')).controller!.text,
            '5701',
          );
          await _openConflict(tester);
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.text('保留修改并合并'));
          await tester.pumpAndSettle();
          await revealScriptControl(tester, _field('全局随机延迟（秒）'));
          expect(
            tester.widget<TextField>(_field('全局随机延迟（秒）')).controller!.text,
            '17',
          );
          await captureScriptLayout(tester, key, '$prefix-merged');
          await _save(tester);
          await _loaded(tester);
          expect(saves, 2);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('$prefix lost save queries original and retries only apply', (
        tester,
      ) async {
        var saves = 0;
        var queries = 0;
        var applications = 0;
        var resolved = false;
        String? saveId;
        final config = _config();
        final api = _api((request) async {
          if (request.method == 'GET') {
            if (request.url.path == '/api/config/settings') {
              return _json(config);
            }
            expect(request.url.path, '/api/config/requests/$saveId');
            queries++;
            return _json({
              'ok': true,
              'request_id': saveId,
              'state': resolved ? 'completed' : 'missing',
              'saved': resolved ? true : null,
              if (resolved) ...{
                'apply_status': 'failed',
                'revision': _latestRevision,
                'reauth_required': false,
              },
            });
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (request.url.path == '/api/config/settings') {
            saves++;
            saveId = body['request_id'] as String;
            expect(body['settings'], {'port': 5701});
            expect(body['expected_revision'], _revision);
            config['revision'] = _latestRevision;
            (config['settings'] as Map)['port'] = 5701;
            config['apply'] = {
              'status': 'failed',
              'message': '日志清理与任务调度器应用未成功确认，请核对后单独重新应用',
            };
            return http.Response('layout response lost', 502);
          }
          expect(request.url.path, '/api/config/apply');
          expect(
            body.keys,
            unorderedEquals(['request_id', 'expected_revision']),
          );
          expect(body['request_id'], isNot(saveId));
          expect(body['expected_revision'], _latestRevision);
          applications++;
          config['apply'] = {'status': 'succeeded', 'message': ''};
          return _result(body['request_id'] as String);
        });
        addTearDown(api.close);
        final key = await _mount(tester, size, brightness, api);
        await _loaded(tester);
        await _edit(tester, size, '面板端口', '5701');
        _hideKeyboard(tester);
        await tester.pumpAndSettle();
        await _save(tester);
        await _loaded(tester);
        await revealScriptControl(tester, find.text('查询原提交'), delta: -100);
        await captureScriptLayout(tester, key, '$prefix-unknown');
        expect(queries, 1);
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '保存配置'))
              .onPressed,
          isNull,
        );
        expect(applications, 0);
        resolved = true;
        await tapScriptControl(tester, find.text('查询原提交'));
        await _writesAvailable(tester);
        expect(queries, 2);
        await tapScriptControl(tester, find.text('重新应用'));
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-apply-confirm');
        _expectDialogTextUnclipped(tester);
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect(applications, 0);
        await tapScriptControl(tester, find.text('重新应用'));
        await tester.pumpAndSettle();
        await tapScriptControl(
          tester,
          find.widgetWithText(FilledButton, '重新应用'),
        );
        await _writesAvailable(tester);
        expect(saves, 1);
        expect(applications, 1);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix explicit source reveal and TOTP numeric entry', (
        tester,
      ) async {
        var reveals = 0;
        var enrollments = 0;
        final api = _api((request) async {
          final config = _config();
          if (request.method == 'POST') {
            expect(request.url.path, '/api/config/totp/enrollment');
            expect(jsonDecode(request.body), isEmpty);
            enrollments++;
            return _json({'ok': true, 'secret': 'JBSWY3DPEHPK3PXP'});
          }
          expect(request.url.path, '/api/config/settings');
          final reveal = request.url.queryParameters['reveal_source'] == '1';
          if (reveal) reveals++;
          (config['settings'] as Map<String, Object?>).addAll({
            'online_script_source': reveal ? _source : '已隐藏脚本源',
            'online_script_source_requires_reveal': true,
          });
          return _json(config);
        });
        addTearDown(api.close);
        final key = await _mount(tester, size, brightness, api);
        await _loaded(tester);
        await pumpUntilFound(tester, _field('面板端口'));
        await revealScriptControl(tester, _field('在线脚本源'));
        expect(tester.widget<TextField>(_field('在线脚本源')).readOnly, isTrue);
        await captureScriptLayout(tester, key, '$prefix-source-hidden');
        expect(reveals, 0);
        await tapScriptControl(tester, find.byTooltip('显式查看脚本源'));
        await _writesAvailable(tester);
        await revealScriptControl(tester, _field('在线脚本源'), delta: -100);
        expect(tester.widget<TextField>(_field('在线脚本源')).readOnly, isFalse);
        expect(reveals, 1);
        expect(
          tester.widget<TextField>(_field('在线脚本源')).controller!.text,
          _source,
        );
        final tokenHint = find.text('不会读取或回显现有 Token；留空表示保持不变。');
        await revealScriptControl(tester, tokenHint);
        expectScriptTextUnclipped(tester, tokenHint);
        await tapScriptControl(tester, find.text('启用登录后安全验证'));
        final securityMenu = find.byKey(ValueKey('security-$_revision'));
        await tapScriptControl(tester, securityMenu);
        await tester.pumpAndSettle();
        await captureScriptLayout(tester, key, '$prefix-security-menu');
        await tapScriptControl(tester, find.text('TOTP 认证器').last);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('生成临时 TOTP 密钥'));
        await pumpUntilFound(tester, find.text('JBSWY3DPEHPK3PXP'));
        await _edit(tester, size, '认证器当前验证码', '123456');
        await captureScriptLayout(tester, key, '$prefix-totp-keyboard');
        expect(enrollments, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

Map<String, Object?> _config() => {
  'ok': true,
  'settings': <String, Object?>{
    'theme': 'deepseek',
    'port': 5700,
    'online_script_source': 'https://scripts.example.invalid/index.json',
    'online_script_source_requires_reveal': false,
    'log_cleanup_minutes': 30,
    'log_max_size_mb': 10,
    'log_keep_per_task': 10,
    'task_timeout_seconds': 1800,
    'random_delay_seconds': 0,
    'task_types': {'py': true, 'sh': true, 'js': false},
  },
  'revision': _revision,
  'schema': <String, Object?>{},
  'credentials': {
    'token_configured': true,
    'token_managed_by_environment': false,
    'totp_configured': false,
    'security_verify_enabled': false,
    'security_verify_type': 'code',
  },
  'apply': {'status': 'succeeded', 'message': '', 'error_count': 0},
};

http.Response _result(String id) => _json({
  'ok': true,
  'request_id': id,
  'saved': true,
  'apply_status': 'succeeded',
  'revision': _latestRevision,
  'reauth_required': false,
});

http.Response _json(Map<String, Object?> value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);

PanelApiClient _api(Future<http.Response> Function(http.Request) handler) =>
    PanelApiClient(
      baseUrl: 'https://panel.example',
      credentials: const PanelSessionCredentials(
        cookie: 'fls_native_session=config-layout',
        csrfToken: 'config-layout-csrf',
      ),
      client: panelMockClient((request) async {
        expect(request.headers['cookie'], 'fls_native_session=config-layout');
        if (request.method != 'GET') {
          expect(request.headers['x-csrf-token'], 'config-layout-csrf');
        }
        return handler(request);
      }),
    );

Future<GlobalKey> _mount(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  PanelApiClient api,
) => mountScriptLayout(
  tester,
  size,
  brightness,
  PanelConfigView(
    manager: PanelConfigManager(api),
    onUnauthorized: (_) async => fail('Unexpected unauthorized response'),
  ),
);

Finder _field(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is TextField &&
      (widget.decoration?.labelText == label ||
          widget.key == ValueKey('config-field-$label')),
);

Future<void> _loaded(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await pumpUntil(
    tester,
    () =>
        find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        find.byType(LinearProgressIndicator).evaluate().isEmpty,
  );
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _edit(
  WidgetTester tester,
  Size size,
  String label,
  String value,
) async {
  await revealScriptControl(tester, _field(label));
  tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await focusScriptField(tester, _field(label));
  await tester.enterText(_field(label), value);
  await tester.pumpAndSettle();
}

void _hideKeyboard(WidgetTester tester) {
  FocusManager.instance.primaryFocus?.unfocus();
  tester.view.viewInsets = FakeViewPadding.zero;
}

Future<void> _save(WidgetTester tester) async {
  await tapScriptControl(tester, find.text('保存配置'));
  await tester.pumpAndSettle();
  await tapScriptControl(tester, find.text('确认保存'));
}

Future<void> _openConflict(WidgetTester tester) async {
  await tester.pumpAndSettle();
  final scrollable = find
      .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(position.minScrollExtent);
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.text('查看冲突项'));
  await tapScriptControl(tester, find.text('查看冲突项'));
}

void _expectDialogTextUnclipped(WidgetTester tester) {
  final paragraphs = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(RichText),
  );
  for (final element in paragraphs.evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    final text = paragraph.text.toPlainText();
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
      reason: 'Dialog text must fit its render bounds ${paragraph.size}: $text',
    );
    natural.dispose();
  }
}

Future<void> _revealDialogTextEnd(WidgetTester tester, String suffix) async {
  final dialog = find.byType(AlertDialog);
  final view = find.descendant(
    of: dialog,
    matching: find.byType(SingleChildScrollView),
  );
  expect(view, findsOneWidget);
  final scrollable = find.descendant(
    of: view,
    matching: find.byType(Scrollable),
  );
  final position = tester.state<ScrollableState>(scrollable).position;
  for (var attempt = 0; position.extentAfter > 1 && attempt < 40; attempt++) {
    await tester.drag(view, const Offset(0, -160));
    await tester.pumpAndSettle();
  }
  expect(position.extentAfter, lessThanOrEqualTo(1));
  final content = find.descendant(
    of: view,
    matching: find.textContaining(suffix),
  );
  expect(content, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: content, matching: find.byType(RichText)),
  );
  final text = paragraph.text.toPlainText();
  expect(text.endsWith(suffix), isTrue);
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(
      baseOffset: text.length - suffix.length,
      extentOffset: text.length,
    ),
  );
  expect(boxes, isNotEmpty);
  final viewport = tester.getRect(view).inflate(1);
  for (final box in boxes) {
    final visibleText = box
        .toRect()
        .intersect(Offset.zero & paragraph.size)
        .shift(paragraph.localToGlobal(Offset.zero));
    expect(viewport.contains(visibleText.topLeft), isTrue);
    expect(viewport.contains(visibleText.bottomRight), isTrue);
  }
}

void _expectDialogActionsReachable(WidgetTester tester, List<String> labels) {
  for (final label in labels) {
    final action = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(label),
    );
    expect(action.hitTestable(), findsOneWidget);
  }
}

Future<void> _writesAvailable(WidgetTester tester) => pumpUntil(
  tester,
  () =>
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '保存配置'))
          .onPressed !=
      null,
);
