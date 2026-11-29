import 'dart:convert';

import 'package:fls_for_android/features/panel_notify_deliveries_view.dart';
import 'package:fls_for_android/features/panel_notify_view.dart';
import 'package:fls_for_android/models/panel_notify.dart';
import 'package:fls_for_android/models/panel_notify_delivery.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_notify_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_notify_deliveries_test.dart' show deliveryFixture, requestFixture;
import 'panel_notify_test.dart' show notifyItemFixture, notifySchemaFixture;
import 'panel_proxy_manager_test.dart' show proxySession;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

const _name = '区域归档与每日脚本核对通知';
const _otherName = '另一区域的脚本异常汇总通知';
const _draft = '区域归档通知的本地修改草稿';
const _webhook = '自定义 Webhook';
const _body = '区域归档的第一行正文\n每日脚本核对的第二行正文';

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
      final prefix = 'notify-${brightness.name}-${size.width.toInt()}';

      testWidgets('$prefix list, full channel filter, search and new cancel', (
        tester,
      ) async {
        final fixture = _Fixture();
        final key = await _mount(tester, size, brightness, fixture);
        await _ready(tester);
        await captureScriptLayout(tester, key, '$prefix-list');
        expectScriptSingleLineLabel(tester, find.text('通知渠道'));
        await _tap(tester, find.byTooltip('下一页'));
        await _ready(tester);
        expect(fixture.settings.last.url.queryParameters['page'], '2');
        await _choose(
          tester,
          _dropdown('渠道类型'),
          _webhook,
          capture: () =>
              captureScriptLayout(tester, key, '$prefix-filter-menu'),
        );
        await _ready(tester);
        await captureScriptLayout(tester, key, '$prefix-selected-channel');
        _expectSelected(tester, _dropdown('渠道类型'), _webhook);
        expect(fixture.settings.last.url.queryParameters['channel'], 'webhook');
        expect(fixture.settings.last.url.queryParameters['page'], '1');
        await _choose(tester, _dropdown('状态'), '已启用');
        await _ready(tester);
        expect(fixture.settings.last.url.queryParameters['enabled'], '1');
        await _edit(tester, size, '搜索通知', '归档核对');
        await captureScriptLayout(tester, key, '$prefix-search-keyboard');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        _hideKeyboard(tester);
        await _ready(tester);
        expect(fixture.settings.last.url.queryParameters['q'], '归档核对');
        await _tap(tester, find.byTooltip('新增通知'));
        await _ready(tester);
        await _edit(tester, size, '通知名称', _draft);
        _hideKeyboard(tester);
        await tester.pumpAndSettle();
        await _tap(tester, find.byTooltip('Back'));
        await _dialog(tester);
        await captureScriptLayout(tester, key, '$prefix-leave-confirm');
        await _tap(tester, find.text('取消'));
        await _ready(tester);
        expect(
          tester.widget<TextField>(_field('通知名称')).controller!.text,
          _draft,
        );
        expect(fixture.posts, isEmpty);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        '$prefix schema secrets, multiline, enum, boolean and integer',
        (tester) async {
          final fixture = _Fixture();
          final key = await _mount(tester, size, brightness, fixture);
          await _openEditor(tester);
          await _reveal(tester, _dropdown('渠道类型'));
          await captureScriptLayout(tester, key, '$prefix-editor-channel');
          _expectSelected(tester, _dropdown('渠道类型'), _webhook);
          await _choose(tester, _intent('WEBHOOK_URL', 'keep'), '替换');
          await _edit(
            tester,
            size,
            '请求 URL',
            'https://fixture.example.invalid/notify',
          );
          expect(
            tester.widget<TextField>(_field('请求 URL')).obscureText,
            isTrue,
          );
          await captureScriptLayout(tester, key, '$prefix-secret-keyboard');
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await _choose(tester, _intent('WEBHOOK_BODY', 'keep'), '替换');
          await _reveal(tester, _field('请求体'));
          await _tap(
            tester,
            find.descendant(
              of: _field('请求体'),
              matching: find.byTooltip('显示输入'),
            ),
          );
          await _edit(tester, size, '请求体', _body);
          expect(tester.widget<TextField>(_field('请求体')).maxLines, 4);
          await captureScriptLayout(tester, key, '$prefix-body-keyboard');
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await _choose(tester, _dropdown('请求方法'), 'PATCH');
          await _choose(tester, _dropdown('渠道类型'), 'Telegram Bot', modal: true);
          await _dialog(tester);
          await _tap(tester, find.text('取消'));
          await _ready(tester);
          await _reveal(tester, _field('请求体'));
          expect(
            tester.widget<TextField>(_field('请求体')).controller!.text,
            _body,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();
          expect(_field('请求体'), findsNothing);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await _ready(tester);
          await _reveal(tester, _field('请求体'));
          expect(tester.widget<TextField>(_field('请求体')).obscureText, isTrue);
          await _choose(tester, _intent('WEBHOOK_BODY', 'replace'), '清空');
          expect(_field('请求体'), findsNothing);
          await _choose(tester, _dropdown('渠道类型'), 'SMTP 邮件', modal: true);
          await _dialog(tester);
          await _tap(tester, find.text('更换渠道'));
          await _ready(tester);
          await _choose(tester, _dropdown('是否 SSL'), '是');
          await _edit(tester, size, '发件人名称', '区域归档通知');
          await captureScriptLayout(tester, key, '$prefix-smtp-keyboard');
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await _choose(tester, _dropdown('渠道类型'), 'Gotify', modal: true);
          await _dialog(tester);
          await _tap(tester, find.text('更换渠道'));
          await _ready(tester);
          await _edit(tester, size, '优先级', '-2');
          expect(
            tester.widget<TextField>(_field('优先级')).keyboardType,
            const TextInputType.numberWithOptions(signed: true),
          );
          await captureScriptLayout(tester, key, '$prefix-integer-keyboard');
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await _tap(tester, find.text('保存通知'));
          await _dialog(tester);
          await captureScriptLayout(tester, key, '$prefix-save-confirm');
          expectScriptTextUnclipped(
            tester,
            find.textContaining('Gotify · 已启用'),
          );
          await _tap(tester, find.text('取消'));
          await _ready(tester);
          expect(fixture.posts, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '$prefix conflict review keeps draft and merges current version',
        (tester) async {
          final fixture = _Fixture();
          fixture.onPost = (request) {
            final body = jsonDecode(request.body) as Map;
            expect(request.url.path, '/api/notify/settings');
            expect(body['action'], 'edit');
            expect(body['item_id'], 'n');
            expect(body['settings'], {'name': _draft});
            expect(body['values'], isEmpty);
            expect(body['credentials'], isEmpty);
            if (fixture.posts.length == 1) {
              expect(body['version'], 'a' * 64);
              fixture.item = {
                ...fixture.item,
                'version': 'c' * 64,
                'values': {'WEBHOOK_METHOD': 'PATCH'},
              };
              return _json({
                'ok': false,
                'saved': false,
                'resolved': true,
                'conflict': true,
                'msg': '通知配置已变化，请核对当前渠道后合并本地草稿',
              }, 409);
            }
            expect(body['version'], 'c' * 64);
            return _saved(body['request_id'] as String);
          };
          final key = await _mount(tester, size, brightness, fixture);
          await _openEditor(tester);
          await _edit(tester, size, '通知名称', _draft);
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await _save(tester);
          await _ready(tester);
          await captureScriptLayout(tester, key, '$prefix-conflict');
          await _tap(tester, find.text('核对并合并'));
          await _dialog(tester);
          await captureScriptLayout(tester, key, '$prefix-current');
          expectScriptTextUnclipped(tester, find.textContaining('请求方法：PATCH'));
          await _tap(tester, find.text('取消'));
          await _ready(tester);
          expect(fixture.posts, hasLength(1));
          await _tap(tester, find.text('核对并合并'));
          await _dialog(tester);
          await _tap(tester, find.text('合并本地改动'));
          await _ready(tester);
          await _reveal(tester, _dropdown('请求方法'));
          _expectSelected(tester, _dropdown('请求方法'), 'PATCH');
          await captureScriptLayout(tester, key, '$prefix-merged');
          await _save(tester);
          await pumpUntil(tester, () => find.text('编辑通知').evaluate().isEmpty);
          await _ready(tester);
          expect(find.byTooltip('新增通知'), findsOneWidget);
          expect(fixture.posts, hasLength(2));
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('$prefix defaults span pages and conflict requires review', (
        tester,
      ) async {
        final fixture = _Fixture();
        fixture.onPost = (request) {
          final body = jsonDecode(request.body) as Map;
          expect(body['action'], 'default');
          expect(body['default_ids'], ['b', 'n']);
          if (fixture.posts.length == 1) {
            expect(body['version'], 'd' * 64);
            fixture.defaultsVersion = 'e' * 64;
            return _json({
              'ok': false,
              'saved': false,
              'resolved': true,
              'conflict': true,
              'msg': '默认通知选择已变化，请读取当前选择后重新核对',
            }, 409);
          }
          expect(body['version'], 'e' * 64);
          return _saved(body['request_id'] as String);
        };
        final key = await _mount(tester, size, brightness, fixture);
        await _ready(tester);
        await _tap(tester, find.byTooltip('选择默认通知'));
        await _ready(tester);
        await captureScriptLayout(tester, key, '$prefix-defaults-first');
        await _tap(tester, find.byTooltip('下一页'));
        await _ready(tester);
        await _tap(tester, find.text(_otherName));
        final disabled = find.widgetWithText(CheckboxListTile, '已停用的区域汇总通知');
        await _reveal(tester, disabled);
        expect(tester.widget<CheckboxListTile>(disabled).onChanged, isNull);
        await captureScriptLayout(tester, key, '$prefix-defaults-second');
        await _tap(tester, find.text('保存默认渠道'));
        await _dialog(tester);
        await _tap(tester, find.text('取消'));
        await _ready(tester);
        expect(fixture.posts, isEmpty);
        await _save(tester, defaults: true);
        await _ready(tester);
        await _tap(tester, find.text('核对默认选择'));
        await _dialog(tester);
        await captureScriptLayout(tester, key, '$prefix-defaults-review');
        expectScriptTextUnclipped(tester, find.textContaining('本地选择 2 个渠道'));
        await _tap(tester, find.text('取消'));
        await _ready(tester);
        expect(fixture.posts, hasLength(1));
        await _tap(tester, find.text('核对默认选择'));
        await _dialog(tester);
        await _tap(tester, find.text('保留本地选择'));
        await _ready(tester);
        await _save(tester, defaults: true);
        await _ready(tester);
        expect(fixture.posts, hasLength(2));
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        '$prefix lost save returns to list and queries original ID only',
        (tester) async {
          final fixture = _Fixture();
          fixture.onPost = (request) {
            fixture.pendingId =
                (jsonDecode(request.body) as Map)['request_id'] as String;
            throw http.ClientException('fixture lost response');
          };
          final key = await _mount(tester, size, brightness, fixture);
          await _openEditor(tester);
          await _edit(tester, size, '通知名称', _draft);
          _hideKeyboard(tester);
          await tester.pumpAndSettle();
          await _save(tester);
          await _ready(tester);
          await captureScriptLayout(tester, key, '$prefix-save-unknown');
          expect(find.text('保存通知'), findsNothing);
          await _tap(tester, find.text('查询原通知提交'));
          await _ready(tester);
          expect(fixture.configQueries, hasLength(1));
          await _tap(tester, find.byTooltip('Back'));
          await _dialog(tester);
          await _tap(tester, find.text('离开'));
          await _ready(tester);
          await _reveal(tester, find.text('查询原通知提交'));
          await captureScriptLayout(tester, key, '$prefix-list-recovery');
          expect(
            tester
                .widget<IconButton>(
                  find.byWidgetPredicate(
                    (w) => w is IconButton && w.tooltip == '新增通知',
                  ),
                )
                .onPressed,
            isNull,
          );
          fixture.resolved = true;
          await _tap(tester, find.text('查询原通知提交'));
          await _ready(tester);
          await _reveal(tester, find.text('原通知操作已完成，此后配置有变化'));
          expect(fixture.configQueries, hasLength(2));
          expect(
            fixture.configQueries.every(
              (r) => r.url.path.endsWith('/${fixture.pendingId}'),
            ),
            isTrue,
          );
          expect(fixture.posts, hasLength(1));
          expect(fixture.recovery.requestId, isNull);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '$prefix history, original request and body hide after background',
        (tester) async {
          final fixture = _Fixture();
          fixture.recovery.deliveryRequests.add('f' * 32);
          final key = await _mount(
            tester,
            size,
            brightness,
            fixture,
            history: true,
          );
          await _ready(tester);
          await captureScriptLayout(tester, key, '$prefix-history');
          await _tap(tester, find.byTooltip('下一页'));
          await _ready(tester);
          expect(fixture.history.last.url.queryParameters['page'], '2');
          await _choose(tester, _dropdown('投递状态'), '结果未知');
          await _ready(tester);
          expect(fixture.history.last.url.queryParameters['status'], 'unknown');
          expect(fixture.history.last.url.queryParameters['page'], '1');
          await _choose(tester, _dropdown('渠道类型'), _webhook);
          await _ready(tester);
          await captureScriptLayout(tester, key, '$prefix-history-channel');
          _expectSelected(tester, _dropdown('渠道类型'), _webhook);
          await _tap(tester, find.text('查询原投递'));
          await _ready(tester);
          await captureScriptLayout(tester, key, '$prefix-original-request');
          expect(
            fixture.deliveryQueries.single.url.path,
            '/api/notify/delivery-requests/${'f' * 32}',
          );
          await _tap(tester, find.text('查看投递正文'));
          await _ready(tester);
          await _reveal(tester, find.text(_body));
          await captureScriptLayout(tester, key, '$prefix-revealed-body');
          final editable = find.descendant(
            of: find.byWidgetPredicate(
              (widget) => widget is SelectableText && widget.data == _body,
            ),
            matching: find.byType(EditableText),
          );
          final rendered = tester
              .state<EditableTextState>(editable)
              .renderEditable;
          final boxes = rendered.getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: _body.length),
          );
          expect(boxes, isNotEmpty);
          expect(
            boxes.every(
              (box) => (Offset.zero & rendered.size)
                  .inflate(1)
                  .contains(box.toRect().center),
            ),
            isTrue,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();
          expect(find.text(_body), findsNothing);
          final detailReads = fixture.requests
              .where((request) => request.url.path.endsWith('/${'d' * 32}'))
              .length;
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await pumpUntil(
            tester,
            () =>
                fixture.requests
                    .where(
                      (request) => request.url.path.endsWith('/${'d' * 32}'),
                    )
                    .length >
                detailReads,
          );
          await _ready(tester);
          await captureScriptLayout(tester, key, '$prefix-body-resumed');
          expect(fixture.deliveryReadErrors, isEmpty);
          expect(find.text(_body), findsNothing);
          await _reveal(tester, find.text('查看投递正文'));
          expect(find.text('查看投递正文'), findsOneWidget);
          expect(fixture.posts, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '$prefix test cancel and retry picker keyboard paging cancel',
        (tester) async {
          final fixture = _Fixture();
          final key = await _mount(tester, size, brightness, fixture);
          await _ready(tester);
          await _tap(tester, find.byTooltip('通知操作').first);
          await tester.pumpAndSettle();
          await _tap(tester, find.text('发送测试通知'));
          await _dialog(tester);
          await captureScriptLayout(tester, key, '$prefix-test-confirm');
          expectScriptTextUnclipped(
            tester,
            find.textContaining('保存配置本身不会发送通知'),
          );
          await _tap(tester, find.text('取消'));
          await _ready(tester);
          await _tap(tester, find.byTooltip('通知投递历史'));
          await _ready(tester);
          await _tap(tester, find.text(_name));
          await _ready(tester);
          await _tap(tester, find.text('重新选择渠道并投递'));
          await _dialog(tester);
          await captureScriptLayout(tester, key, '$prefix-picker');
          await _pickerReady(tester);
          await _edit(tester, size, '搜索已启用渠道', '归档');
          await captureScriptLayout(tester, key, '$prefix-picker-keyboard');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          _hideKeyboard(tester);
          await _pickerReady(tester);
          expect(fixture.settings.last.url.queryParameters['q'], '归档');
          expect(fixture.settings.last.url.queryParameters['enabled'], '1');
          await _tap(tester, find.byTooltip('下一页渠道'));
          await _pickerReady(tester);
          expect(fixture.settings.last.url.queryParameters['page'], '2');
          await _tap(tester, find.text(_otherName));
          await _dialog(tester);
          await captureScriptLayout(tester, key, '$prefix-retry-confirm');
          expectScriptTextUnclipped(tester, find.textContaining('将只发送截断后的内容'));
          await _tap(tester, find.text('取消'));
          await _ready(tester);
          expect(fixture.posts, isEmpty);
          await _tap(tester, find.text('重新选择渠道并投递'));
          await _pickerReady(tester);
          await _tap(tester, find.text('取消'));
          await _ready(tester);
          expect(fixture.posts, isEmpty);
          expect(fixture.recovery.deliveryRequests, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

class _Fixture {
  final recovery = PanelNotifyRecovery();
  final requests = <http.Request>[];
  final deliveryReadErrors = <String>[];
  Map<String, Object?> item = {
    ...notifyItemFixture(name: _name),
    'reference_count': 48,
  };
  String defaultsVersion = 'd' * 64;
  String? pendingId;
  bool resolved = false;
  http.Response Function(http.Request)? onPost;
  Iterable<http.Request> get posts => requests.where((r) => r.method == 'POST');
  List<http.Request> get settings => requests
      .where((r) => r.method == 'GET' && r.url.path.endsWith('/settings'))
      .toList();
  List<http.Request> get history =>
      requests.where((r) => r.url.path.endsWith('/deliveries')).toList();
  List<http.Request> get configQueries =>
      requests.where((r) => r.url.path.contains('/notify/requests/')).toList();
  List<http.Request> get deliveryQueries => requests
      .where((r) => r.url.path.contains('/delivery-requests/'))
      .toList();

  late final api = PanelApiClient(
    baseUrl: 'https://panel.example',
    credentials: proxySession,
    client: panelMockClient((request) async {
      requests.add(request);
      // Lifecycle HTTP callbacks can resume while tester.pump is guarded.
      expectSync(request.headers['cookie'], proxySession.cookie);
      if (request.method == 'POST') {
        expectSync(request.headers['x-csrf-token'], proxySession.csrfToken);
        expectSync(
          onPost,
          isNotNull,
          reason: 'No write or send is authorized in this flow',
        );
        return onPost!(request);
      }
      expectSync(request.method, 'GET');
      final path = request.url.path;
      if (path.endsWith('/schema')) return _json(_schema());
      if (path.endsWith('/defaults')) {
        return _json({
          'ok': true,
          'default_ids': ['n'],
          'version': defaultsVersion,
        });
      }
      if (path.endsWith('/settings/n')) {
        return _json({'ok': true, 'item': item});
      }
      if (path.endsWith('/settings')) {
        final page = int.parse(request.url.queryParameters['page']!);
        expectSync(request.url.queryParameters['limit'], '50');
        return _json({
          'ok': true,
          'items': [
            if (page == 1)
              item
            else
              notifyItemFixture(id: 'b', name: _otherName),
            if (page == 2 && request.url.queryParameters['enabled'] != '1')
              {
                ...notifyItemFixture(id: 'off', name: '已停用的区域汇总通知'),
                'enabled': false,
              },
          ],
          'page': page,
          'pages': 2,
          'total': 51,
        });
      }
      if (path.contains('/notify/requests/')) {
        expectSync(path, '/api/notify/requests/$pendingId');
        return _json({
          'ok': true,
          'request_id': pendingId,
          'saved': resolved ? true : null,
          'resolved': resolved,
          'state': resolved ? 'completed' : 'unknown',
          'retry_allowed': false,
          'current_matches': false,
        });
      }
      if (path.contains('/delivery-requests/')) {
        return _json(requestFixture(path.split('/').last));
      }
      final delivery = {
        ...deliveryFixture(
          truncated: true,
          reveal: request.url.queryParameters['reveal'] == '1',
        ),
        'item_name': _name,
        if (request.url.queryParameters['reveal'] == '1') 'content': _body,
      };
      if (path.endsWith('/deliveries')) {
        expectSync(request.url.queryParameters['limit'], '25');
        return _json({
          'ok': true,
          'items': [delivery],
          'page': int.parse(request.url.queryParameters['page']!),
          'pages': 2,
          'total': 26,
        });
      }
      expectSync(path, '/api/notify/deliveries/${'d' * 32}');
      return _json({'ok': true, 'item': delivery});
    }),
  );
}

Map<String, Object?> _schema() => {
  ...notifySchemaFixture(),
  'channels': [
    ...(notifySchemaFixture()['channels'] as List),
    {
      'id': 'smtp',
      'name': 'SMTP 邮件',
      'fields': [
        _schemaField(
          'SMTP_SSL',
          '是否 SSL',
          'boolean',
          options: ['true', 'false'],
        ),
        _schemaField('SMTP_NAME', '发件人名称', 'text'),
      ],
    },
    {
      'id': 'gotify',
      'name': 'Gotify',
      'fields': [_schemaField('GOTIFY_PRIORITY', '优先级', 'integer')],
    },
  ],
};

Map<String, Object?> _schemaField(
  String key,
  String label,
  String kind, {
  List<String> options = const [],
}) => {
  'key': key,
  'label': label,
  'kind': kind,
  'sensitive': false,
  'multiline': false,
  'max_length': 500,
  'options': options,
};

http.Response _json(Object value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);
http.Response _saved(String id) =>
    _json({'ok': true, 'request_id': id, 'saved': true, 'resolved': true});

Future<GlobalKey> _mount(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  _Fixture fixture, {
  bool history = false,
}) {
  addTearDown(fixture.api.close);
  final manager = _ObservedNotifyManager(fixture);
  return mountScriptLayout(
    tester,
    size,
    brightness,
    history
        ? PanelNotifyDeliveriesView(
            manager: manager,
            recovery: fixture.recovery,
            onUnauthorized: (_) async =>
                fail('Unexpected unauthorized response'),
          )
        : PanelNotifyView(
            manager: manager,
            recovery: fixture.recovery,
            onUnauthorized: (_) async =>
                fail('Unexpected unauthorized response'),
          ),
  );
}

class _ObservedNotifyManager extends PanelNotifyManager {
  _ObservedNotifyManager(this.fixture) : super(fixture.api);

  final _Fixture fixture;

  @override
  Future<NotifyDelivery> delivery(String id, {bool reveal = false}) async {
    try {
      return await super.delivery(id, reveal: reveal);
    } catch (error, stack) {
      fixture.deliveryReadErrors.add('$error\n$stack');
      rethrow;
    }
  }
}

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);
Finder _dropdown(String label) => find.byWidgetPredicate(
  (w) =>
      w is DropdownButtonFormField<String> && w.decoration.labelText == label,
);
Finder _intent(String key, String action) =>
    find.byKey(ValueKey('intent-$key-$action'));
Finder _scrollable() {
  final dialog = find.byType(AlertDialog);
  final list = dialog.evaluate().isEmpty
      ? find.byType(ListView).first
      : find.descendant(of: dialog, matching: find.byType(ListView)).first;
  return find.descendant(of: list, matching: find.byType(Scrollable)).first;
}

Future<void> _reveal(WidgetTester tester, Finder control) async {
  if (control.evaluate().isEmpty) {
    final position = tester.state<ScrollableState>(_scrollable()).position;
    position.jumpTo(position.minScrollExtent);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.scrollUntilVisible(control, 100, scrollable: _scrollable());
  }
  await revealScriptControl(tester, control);
}

Future<void> _tap(WidgetTester tester, Finder control) async {
  await _reveal(tester, control);
  expect(control.hitTestable(), findsOneWidget);
  await tester.tap(control);
  await tester.pump();
}

Future<void> _ready(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 350));
  await pumpUntil(tester, () {
    if (find.byType(AlertDialog).evaluate().isNotEmpty) return false;
    if (find.text('编辑通知').evaluate().isNotEmpty ||
        find.text('新增通知').evaluate().isNotEmpty) {
      return tester
          .widgetList<FilledButton>(find.byType(FilledButton))
          .any((button) => button.onPressed != null);
    }
    final buttons = tester
        .widgetList<IconButton>(
          find.byWidgetPredicate(
            (w) =>
                w is IconButton &&
                const {'刷新通知', '刷新投递历史', '查询投递结果'}.contains(w.tooltip),
          ),
        )
        .toList();
    return buttons.isNotEmpty &&
        buttons.every((button) => button.onPressed != null);
  });
  await tester.pumpAndSettle();
}

Future<void> _dialog(WidgetTester tester) async {
  await pumpUntilFound(tester, find.byType(AlertDialog));
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _pickerReady(WidgetTester tester) async {
  await _dialog(tester);
  await pumpUntil(tester, () {
    final tiles = tester
        .widgetList<ListTile>(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(ListTile),
          ),
        )
        .toList();
    return tiles.isNotEmpty && tiles.every((tile) => tile.enabled);
  });
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _openEditor(WidgetTester tester) async {
  await _ready(tester);
  await _tap(tester, find.text(_name));
  await _ready(tester);
}

Future<void> _choose(
  WidgetTester tester,
  Finder field,
  String value, {
  bool modal = false,
  Future<void> Function()? capture,
}) async {
  await _tap(tester, field);
  await tester.pumpAndSettle();
  await capture?.call();
  expectScriptTextUnclipped(tester, find.text(value).last);
  await _tap(tester, find.text(value).last);
  if (modal) {
    await tester.pump(const Duration(milliseconds: 350));
  } else {
    await _ready(tester);
  }
}

void _expectSelected(WidgetTester tester, Finder field, String value) {
  final text = find.descendant(of: field, matching: find.text(value));
  expectScriptTextUnclipped(tester, text);
  final bounds = tester.getRect(field);
  final label = tester.getRect(text);
  expect(label.top, greaterThanOrEqualTo(bounds.top));
  expect(label.bottom, lessThanOrEqualTo(bounds.bottom));
}

Future<void> _edit(
  WidgetTester tester,
  Size size,
  String label,
  String value,
) async {
  await _reveal(tester, _field(label));
  tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
  await tester.pump(const Duration(milliseconds: 350));
  await _reveal(tester, _field(label));
  await focusScriptField(tester, _field(label));
  await tester.enterText(_field(label), value);
  if (find.byType(AlertDialog).evaluate().isEmpty) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 350));
  }
  expectScriptFieldTextVisible(tester, _field(label), value);
}

void _hideKeyboard(WidgetTester tester) {
  FocusManager.instance.primaryFocus?.unfocus();
  tester.view.viewInsets = FakeViewPadding.zero;
}

Future<void> _save(WidgetTester tester, {bool defaults = false}) async {
  await _tap(tester, find.text(defaults ? '保存默认渠道' : '保存通知'));
  await _dialog(tester);
  await _tap(tester, find.text('确认保存'));
}
