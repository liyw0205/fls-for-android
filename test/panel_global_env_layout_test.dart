import 'dart:convert';

import 'package:fls_for_android/features/panel_global_env_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_global_env_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_test_http.dart';
import 'script_layout_support.dart';

const _name = 'REGIONAL_ARCHIVE_VERIFICATION_ENDPOINT';
const _task = '每日跨区域归档与同步结果核对任务';
const _draft = 'https://archive.example.invalid/daily/区域核对';
final _version = 'a' * 64;
final _currentVersion = 'c' * 64;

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
      final prefix = 'env-${brightness.name}-${size.width.toInt()}';

      testWidgets(
        '$prefix list search, pagination and new draft cancellation',
        (tester) async {
          final reads = <Uri>[];
          final api = _api((request) async {
            expect(request.method, 'GET');
            expect(request.url.path, '/api/env/variables');
            reads.add(request.url);
            return _page(request);
          });
          addTearDown(api.close);
          final key = await _mount(tester, size, brightness, api);
          await _loaded(tester);
          await captureScriptLayout(tester, key, '$prefix-list');
          await tapScriptControl(tester, find.byTooltip('下一页'));
          await _loaded(tester);
          expect(reads.last.queryParameters['page'], '2');
          final search = _field('搜索变量名');
          await _keyboard(tester, size);
          await focusScriptField(tester, search);
          await tester.enterText(search, 'ARCHIVE');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await _loaded(tester);
          expect(reads.last.queryParameters['page'], '1');
          expect(reads.last.queryParameters['q'], 'ARCHIVE');
          await captureScriptLayout(tester, key, '$prefix-search');
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await tapScriptControl(tester, find.byTooltip('新增变量'));
          await _loaded(tester);
          await _keyboard(tester, size);
          await revealScriptControl(tester, _field('变量名'));
          await focusScriptField(tester, _field('变量名'));
          await tester.enterText(_field('变量名'), 'ARCHIVE_LAYOUT_ENDPOINT');
          await tester.pumpAndSettle();
          await captureScriptLayout(tester, key, '$prefix-new-before-reveal');
          await tapScriptControl(tester, find.byTooltip('显示变量值'));
          await revealScriptControl(tester, _field('变量值'));
          await focusScriptField(tester, _field('变量值'));
          await tester.enterText(_field('变量值'), _draft);
          final controller = tester
              .widget<TextField>(_field('变量值'))
              .controller!;
          await captureScriptLayout(tester, key, '$prefix-new-keyboard');
          await tapScriptControl(tester, find.text('保存变量'));
          await tester.pumpAndSettle();
          _expectImpactVisible(tester, '保存后将影响后续任务');
          await captureScriptLayout(tester, key, '$prefix-new-confirm');
          await tapScriptControl(tester, find.text('取消'));
          await tester.pumpAndSettle();
          expect(controller.text, _draft);
          expect(
            reads.every((uri) => !uri.queryParameters.containsKey('reveal')),
            isTrue,
          );
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '$prefix conflict keeps edited value and current review cancels',
        (tester) async {
          var details = 0;
          final writes = <Map<String, dynamic>>[];
          final api = _api((request) async {
            if (request.url.path == '/api/env/variables') return _page(request);
            if (request.method == 'GET') {
              expect(request.url.path, '/api/env/variable/$_name');
              expect(request.url.queryParameters['reveal'], '1');
              details++;
              return _json({
                'ok': true,
                'value': details == 1
                    ? 'initial-layout-value'
                    : 'server-layout-value',
                'version': details == 1 ? _version : _currentVersion,
              });
            }
            expect(request.method, 'POST');
            expect(request.url.path, '/api/env/mutate');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['action'], 'edit');
            expect(body['version'], _version);
            expect(body['original_key'], _name);
            expect(body['key'], _name);
            expect(body['value'], _draft);
            expect(body['request_id'], matches(RegExp(r'^[a-f0-9]{32}$')));
            writes.add(body);
            return _json({
              'ok': false,
              'saved': false,
              'resolved': true,
              'conflict': true,
              'msg': '变量已变化，未覆盖当前内容',
            }, 409);
          });
          addTearDown(api.close);
          final key = await _mount(tester, size, brightness, api);
          await _loaded(tester);
          await tapScriptControl(tester, find.text(_name));
          await _loaded(tester);
          expect(find.text('initial-layout-value'), findsNothing);
          await tapScriptControl(tester, find.byTooltip('显示变量值'));
          await _keyboard(tester, size);
          await revealScriptControl(tester, _field('变量值'));
          await focusScriptField(tester, _field('变量值'));
          await tester.enterText(_field('变量值'), _draft);
          final controller = tester
              .widget<TextField>(_field('变量值'))
              .controller!;
          await captureScriptLayout(tester, key, '$prefix-edit-keyboard');
          await tapScriptControl(tester, find.text('保存变量'));
          await tester.pumpAndSettle();
          await tapScriptControl(
            tester,
            find.widgetWithText(FilledButton, '确认'),
          );
          await _loaded(tester);
          await revealScriptControl(tester, find.text('核对当前内容'), delta: -100);
          await captureScriptLayout(tester, key, '$prefix-conflict');
          expect(controller.text, _draft);
          await tapScriptControl(tester, find.text('核对当前内容'));
          await pumpUntilFound(tester, find.text('server-layout-value'));
          await captureScriptLayout(tester, key, '$prefix-current');
          await _readCurrentValue(tester, 'server-layout-value');
          await captureScriptLayout(tester, key, '$prefix-current-end');
          expect(writes, hasLength(1));
          expect(details, 2);
          expect(controller.text, _draft);
          expectScriptDialogActionsReachable(tester, ['返回草稿', '保留草稿并继续']);
          await tapScriptControl(tester, find.text('返回草稿'));
          await tester.pumpAndSettle();
          expect(controller.text, _draft);
          expect(writes, hasLength(1));
          expect(details, 2);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('$prefix delete cancellation and lost response query', (
        tester,
      ) async {
        var writes = 0;
        var queries = 0;
        String? originalId;
        final api = _api((request) async {
          if (request.url.path == '/api/env/variables') return _page(request);
          if (request.method == 'POST') {
            expect(request.url.path, '/api/env/mutate');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['action'], 'delete');
            expect(body['original_key'], _name);
            expect(body['version'], _version);
            expect(
              body.keys,
              unorderedEquals([
                'action',
                'version',
                'request_id',
                'original_key',
              ]),
            );
            originalId = body['request_id'] as String;
            writes++;
            return http.Response('layout gateway unavailable', 502);
          }
          expect(request.method, 'GET');
          expect(request.url.path, '/api/env/requests/$originalId');
          queries++;
          return _json({
            'ok': true,
            'request_id': originalId,
            'state': 'completed',
            'saved': true,
            'changed_count': 1,
          });
        });
        addTearDown(api.close);
        final key = await _mount(tester, size, brightness, api);
        await _loaded(tester);
        await tapScriptControl(tester, find.byTooltip('$_name 操作'));
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('删除变量'));
        await _loaded(tester);
        await tapScriptControl(tester, find.text('删除变量'));
        await tester.pumpAndSettle();
        await revealScriptControl(tester, find.textContaining('后续任务不再继承'));
        await captureScriptLayout(tester, key, '$prefix-delete-confirm');
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect(writes, 0);
        await tapScriptControl(tester, find.text('删除变量'));
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.widgetWithText(FilledButton, '确认'));
        await pumpUntilFound(tester, find.text('查询原提交'));
        await captureScriptLayout(tester, key, '$prefix-delete-unknown');
        await tapScriptControl(tester, find.text('查询原提交'));
        await pumpUntilFound(tester, find.text('全局变量'));
        expect(writes, 1);
        expect(queries, 1);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        '$prefix whole text explicit read and replacement cancellation',
        (tester) async {
          var snapshots = 0;
          final api = _api((request) async {
            expect(request.method, 'GET');
            if (request.url.path == '/api/env/variables') return _page(request);
            expect(request.url.path, '/api/env/snapshot');
            expect(request.url.queryParameters['reveal'], '1');
            snapshots++;
            return _json({
              'ok': true,
              'env_text': '$_name=layout-value',
              'version': _version,
            });
          });
          addTearDown(api.close);
          final key = await _mount(tester, size, brightness, api);
          await _loaded(tester);
          await _operation(tester, '查看和替换全部变量');
          await captureScriptLayout(tester, key, '$prefix-reveal-confirm');
          expect(snapshots, 0);
          await tapScriptControl(
            tester,
            find.widgetWithText(FilledButton, '查看'),
          );
          await _loaded(tester);
          expect(snapshots, 1);
          expect(find.text('变量值已隐藏'), findsOneWidget);
          await tapScriptControl(tester, find.byTooltip('显示变量值'));
          await _keyboard(tester, size);
          await revealScriptControl(tester, _field('全部变量文本'));
          await focusScriptField(tester, _field('全部变量文本'));
          await tester.enterText(
            _field('全部变量文本'),
            'ARCHIVE_ENDPOINT=$_draft\nARCHIVE_MODE=verify',
          );
          await captureScriptLayout(tester, key, '$prefix-replace-keyboard');
          await tapScriptControl(tester, find.text('保存变量'));
          await tester.pumpAndSettle();
          _expectImpactVisible(tester, '未包含的变量会被删除');
          await captureScriptLayout(tester, key, '$prefix-replace-confirm');
          await tapScriptControl(tester, find.text('取消'));
          await tester.pumpAndSettle();
          expect(snapshots, 1);
          expect(
            tester.widget<TextField>(_field('全部变量文本')).controller!.text,
            'ARCHIVE_ENDPOINT=$_draft\nARCHIVE_MODE=verify',
          );
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('$prefix task source selection across pages and import', (
        tester,
      ) async {
        final sources = <Uri>[];
        final writes = <Map<String, dynamic>>[];
        final api = _api((request) async {
          if (request.url.path == '/api/env/variables') return _page(request);
          if (request.url.path == '/api/env/task-sources') {
            expect(request.method, 'GET');
            sources.add(request.url);
            return _page(request, sources: true);
          }
          expect(request.method, 'POST');
          expect(request.url.path, '/api/env/mutate');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['action'], 'import');
          expect(body['items'], [
            'task-1::ARCHIVE_ENDPOINT_1',
            'task-2::ARCHIVE_ENDPOINT_2',
          ]);
          expect(body['sources'], {
            'task-1::ARCHIVE_ENDPOINT_1': _version,
            'task-2::ARCHIVE_ENDPOINT_2': _version,
          });
          expect(body['version'], _version);
          expect(body['overwrite'], true);
          writes.add(body);
          return _json({
            'ok': true,
            'request_id': body['request_id'],
            'saved': true,
            'changed_count': 2,
          });
        });
        addTearDown(api.close);
        final key = await _mount(tester, size, brightness, api);
        await _loaded(tester);
        await _operation(tester, '从任务导入');
        await _loaded(tester);
        await captureScriptLayout(tester, key, '$prefix-import');
        await tapScriptControl(tester, find.text('ARCHIVE_ENDPOINT_1'));
        await tapScriptControl(tester, find.byTooltip('下一页'));
        await _loaded(tester);
        expect(sources.last.queryParameters['page'], '2');
        await tapScriptControl(tester, find.text('ARCHIVE_ENDPOINT_2'));
        await _keyboard(tester, size);
        await revealScriptControl(tester, _field('搜索任务或变量名'), delta: -100);
        await focusScriptField(tester, _field('搜索任务或变量名'));
        await tester.enterText(_field('搜索任务或变量名'), 'ARCHIVE');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await _loaded(tester);
        expect(sources.last.queryParameters['page'], '1');
        expect(sources.last.queryParameters['q'], 'ARCHIVE');
        await captureScriptLayout(tester, key, '$prefix-import-keyboard');
        _hideKeyboard(tester);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('覆盖已有同名变量'));
        await tapScriptControl(tester, find.text('导入所选变量'));
        await tester.pumpAndSettle();
        await revealScriptControl(tester, find.textContaining('覆盖已有同名变量。'));
        await captureScriptLayout(tester, key, '$prefix-import-confirm');
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect(writes, isEmpty);
        await tapScriptControl(tester, find.text('导入所选变量'));
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.widgetWithText(FilledButton, '确认'));
        await pumpUntilFound(tester, find.text('全局变量'));
        expect(writes, hasLength(1));
        expect(tester.takeException(), isNull);
      });
    }
  }
}

Future<void> _readCurrentValue(WidgetTester tester, String value) async {
  final dialog = find.byType(AlertDialog);
  final view = find.descendant(
    of: dialog,
    matching: find.byType(SingleChildScrollView),
  );
  expect(view, findsOneWidget);
  final editable = find.descendant(
    of: find.byWidgetPredicate(
      (widget) => widget is SelectableText && widget.data == value,
    ),
    matching: find.byType(EditableText),
  );
  final render = tester.state<EditableTextState>(editable).renderEditable;
  expect(
    tester.getSize(view).height + 1,
    greaterThanOrEqualTo(render.preferredLineHeight),
    reason: 'Current value needs at least one readable line above the keyboard',
  );
  final scrollable = find
      .descendant(of: view, matching: find.byType(Scrollable))
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  for (var attempt = 0; position.extentAfter > 1 && attempt < 40; attempt++) {
    expect(view.hitTestable(), findsOneWidget);
    await tester.drag(view, const Offset(0, -120));
    await tester.pump(const Duration(milliseconds: 50));
    for (
      var frame = 0;
      position.isScrollingNotifier.value && frame < 40;
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(position.isScrollingNotifier.value, isFalse);
  }
  expect(position.extentAfter, lessThanOrEqualTo(1));
  final lastGlyph = render.getBoxesForSelection(
    TextSelection(baseOffset: value.length - 1, extentOffset: value.length),
  );
  expect(lastGlyph, isNotEmpty);
  final viewport = tester
      .getRect(view)
      .intersect(
        Rect.fromLTWH(
          0,
          0,
          tester.view.physicalSize.width,
          tester.view.physicalSize.height - tester.view.viewInsets.bottom,
        ),
      );
  for (final box in lastGlyph) {
    final glyph = box.toRect().shift(render.localToGlobal(Offset.zero));
    expect(viewport.inflate(1).contains(glyph.topLeft), isTrue);
    expect(viewport.inflate(1).contains(glyph.bottomRight), isTrue);
  }
}

Future<GlobalKey> _mount(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  PanelApiClient api,
) => mountScriptLayout(
  tester,
  size,
  brightness,
  PanelGlobalEnvView(
    manager: PanelGlobalEnvManager(api),
    onUnauthorized: (_) async => fail('Unexpected unauthorized response'),
  ),
);

PanelApiClient _api(Future<http.Response> Function(http.Request) handler) =>
    PanelApiClient(
      baseUrl: 'https://panel.example',
      credentials: const PanelSessionCredentials(
        cookie: 'fls_native_session=env-layout',
        csrfToken: 'env-layout-csrf',
      ),
      client: panelMockClient((request) async {
        expect(request.headers['cookie'], 'fls_native_session=env-layout');
        if (request.method != 'GET') {
          expect(request.headers['x-csrf-token'], 'env-layout-csrf');
        }
        return handler(request);
      }),
    );

http.Response _page(http.Request request, {bool sources = false}) {
  final page = int.parse(request.url.queryParameters['page'] ?? '1');
  return _json({
    'ok': true,
    'version': _version,
    'page': page,
    'pages': 2,
    'total': 51,
    'items': [
      if (sources)
        {
          'id': 'task-$page::ARCHIVE_ENDPOINT_$page',
          'key': 'ARCHIVE_ENDPOINT_$page',
          'task_name': '$_task $page',
          'exists': true,
          'version': _version,
        }
      else
        {'key': _name, 'version': _version},
    ],
  });
}

http.Response _json(Map<String, Object?> value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _loaded(WidgetTester tester) async {
  await pumpUntil(
    tester,
    () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
  );
  await tester.pump(const Duration(milliseconds: 350));
}

void _expectImpactVisible(WidgetTester tester, String warning) {
  final text = find.textContaining(warning);
  for (final y in [-.95, .95]) {
    expect(text.hitTestable(at: Alignment(0, y)), findsOneWidget);
  }
}

Future<void> _keyboard(WidgetTester tester, Size size) async {
  tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

void _hideKeyboard(WidgetTester tester) =>
    tester.view.viewInsets = FakeViewPadding.zero;

Future<void> _operation(WidgetTester tester, String label) async {
  await tapScriptControl(tester, find.byTooltip('变量操作'));
  await tester.pumpAndSettle();
  await tapScriptControl(tester, find.text(label));
  await _loaded(tester);
}
