import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fls_for_android/features/panel_collections_view.dart';
import 'package:fls_for_android/features/panel_task_detail_view.dart';
import 'package:fls_for_android/features/panel_task_editor_view.dart';
import 'package:fls_for_android/features/panel_tasks_view.dart';
import 'package:fls_for_android/main.dart';
import 'package:fls_for_android/models/panel_server.dart';
import 'package:fls_for_android/models/panel_task_draft.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_tasks_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_test_http.dart';
import 'panel_action_recovery_test.dart'
    show installationId, installationResponse;
import 'panel_task_save_recovery_test.dart' show taskSaveReceipt;

const _name = '每日数据同步与归档任务：跨区域备份和运行结果核对';
const _groupName = '生产数据归档与每日签到的长名称合集';
const _proxyName = '用于同步和下载的备用代理连接';
const _remark = '每天同步多个区域的数据，完成后核对归档结果并保留运行记录。';
const _session = PanelSessionCredentials(
  cookie: 'fls_native_session=layout-session',
  csrfToken: 'layout-csrf',
);
final _task = <String, dynamic>{
  'id': 'daily',
  'name': _name,
  'remark': _remark,
  'command': 'python scripts/archive_and_verify.py --region=all --verbose',
  'cron': '0 8 * * *',
  'config_path': 'conf/production/archive-and-verification.yml',
  'collection_id': 'group-1',
  'proxy_id': 'proxy-1',
  'enabled': true,
  'running': false,
  'pinned': true,
  'run_count': 12483,
  'updated_at': '2026-11-29 09:00:00',
  'env': {'ARCHIVE_ACCESS_TOKEN': 'synthetic-secret'},
  'notify': {
    'mode': 'custom',
    'ids': ['notify-1', 'missing-channel'],
  },
  'random_delay': {'mode': 'custom', 'seconds': 12},
  'retry': {'attempts': 2, 'interval_seconds': 60},
};
final _group = <String, dynamic>{
  'id': 'group-1',
  'name': _groupName,
  'remark': _remark,
  'member_count': 1,
};
final _options = <String, dynamic>{
  'ok': true,
  'collections': [
    {'id': 'group-1', 'name': _groupName},
  ],
  'proxies': [
    {'id': 'proxy-1', 'name': _proxyName, 'type': 'HTTP / HTTPS / SOCKS5'},
  ],
  'notifications': [
    {'id': 'notify-1', 'name': '每日归档结果和运行状态的通知渠道'},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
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
      final prefix = 'tasks-${brightness.name}-${size.width.toInt()}';
      testWidgets('$prefix editor options, validation and keyboard save', (
        tester,
      ) async {
        final writes = <Map<String, dynamic>>[];
        final api = _api((request) async {
          if (request.method == 'GET') {
            expect(request.url.path, '/api/tasks/form-options');
            return _json(_options);
          }
          expect(request.method, 'PUT');
          expect(request.url.path, '/api/tasks/daily');
          expect(request.headers['x-csrf-token'], _session.csrfToken);
          writes.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _json({'ok': true, 'saved': true});
        });
        addTearDown(api.close);
        final key = await _mount(
          tester,
          size,
          brightness,
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).push<bool>(
                    MaterialPageRoute<bool>(
                      builder: (_) => PanelTaskEditorView(
                        manager: PanelTasksManager(api),
                        taskId: 'daily',
                        initial: PanelTaskDraft.fromTask(_task),
                        onUnauthorized: (_) async => fail('Unexpected 401'),
                      ),
                    ),
                  ),
                  child: const Text('打开任务表单'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开任务表单'));
        await pumpUntilFound(tester, find.text('任务名称'));
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-editor-top');
        final scrollable = _pageScroll(PanelTaskEditorView);
        await _reveal(tester, find.text('所属合集'), scrollable);
        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-editor-collection');
        await tester.tap(find.text(_groupName).last);
        await tester.pumpAndSettle();
        await _reveal(tester, find.text('代理'), scrollable);
        await tester.tap(find.byType(DropdownButtonFormField<String>).last);
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-editor-proxy');
        await tester.tap(find.text('$_proxyName · HTTP / HTTPS / SOCKS5').last);
        await tester.pumpAndSettle();
        await _reveal(tester, find.byTooltip('Delete'), scrollable);
        await tester.tap(find.byTooltip('Delete'));
        await tester.pumpAndSettle();
        final attempts = _field('次数（0-5）');
        final interval = _field('间隔秒数');
        await _reveal(tester, attempts, scrollable);
        await tester.enterText(attempts, '6');
        await _reveal(tester, interval, scrollable);
        await tester.enterText(interval, '4');
        await tester.tap(find.text('保存任务'));
        await tester.pumpAndSettle();
        expect(writes, isEmpty);
        for (final error in ['请输入 0 到 5 之间的整数', '请输入 5 到 3600 之间的整数']) {
          await _reveal(tester, find.text(error), scrollable);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(error),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: error);
        }
        await _capture(tester, key, '$prefix-editor-validation');
        await _reveal(tester, attempts, scrollable);
        await tester.enterText(attempts, '3');
        await _reveal(tester, interval, scrollable);
        await tester.enterText(interval, '45');
        await _reveal(tester, _field('变量值'), scrollable);
        expect(tester.widget<TextField>(_field('变量值')).obscureText, isTrue);
        await tester.enterText(_field('变量值'), 'new-synthetic-secret');
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pumpAndSettle();
        final save = find.widgetWithText(FilledButton, '保存任务');
        expect(
          tester.getRect(save).bottom,
          lessThanOrEqualTo(size.height * 2 / 3 + 1),
          reason: 'Save must remain above the keyboard',
        );
        await _capture(tester, key, '$prefix-editor-keyboard');
        await tester.tap(save);
        await pumpUntilFound(tester, find.text('打开任务表单'));
        expect(writes, hasLength(1));
        expect(writes.single['expected_updated_at'], _task['updated_at']);
        final task = writes.single['task'] as Map<String, dynamic>;
        expect(task['collection_id'], 'group-1');
        expect(task['proxy_id'], 'proxy-1');
        expect(task['notify'], {
          'mode': 'custom',
          'ids': ['notify-1'],
        });
        expect(task['random_delay'], {'mode': 'custom', 'seconds': 12});
        expect(task['retry'], {'attempts': 3, 'interval_seconds': 45});
        expect(task['env'], {'ARCHIVE_ACCESS_TOKEN': 'new-synthetic-secret'});
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix random delay labels and mode submission', (
        tester,
      ) async {
        final writes = <Map<String, dynamic>>[];
        var optionReads = 0;
        var capabilityReads = 0;
        final api = _api((request) async {
          if (request.method == 'GET') {
            if (request.url.path == '/api/task-save/capabilities') {
              capabilityReads++;
              return _json({'ok': true, 'task_save_receipts': 1});
            }
            if (request.url.path == '/api/about/native/installation') {
              return installationResponse();
            }
            expect(request.url.path, '/api/tasks/form-options');
            optionReads++;
            return _json(_options);
          }
          expect(request.method, 'PUT');
          expect(request.url.path, '/api/tasks/daily');
          expect(request.headers['x-csrf-token'], _session.csrfToken);
          expect(request.headers['x-fls-installation'], installationId);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['record_result'], true);
          expect(body['request_id'], matches(RegExp(r'^[a-f0-9]{32}$')));
          expect(
            writes.map((write) => write['request_id']),
            isNot(contains(body['request_id'])),
          );
          expect(body['expected_updated_at'], _task['updated_at']);
          writes.add(body);
          return _json({
            'ok': true,
            'saved': true,
            'receipt': taskSaveReceipt(
              action: 'edit',
              id: body['request_id'] as String,
            ),
          });
        }, actionStore: const SharedPanelActionStore());
        addTearDown(api.close);
        final key = await _mount(
          tester,
          size,
          brightness,
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).push<bool>(
                    MaterialPageRoute<bool>(
                      builder: (_) => PanelTaskEditorView(
                        manager: PanelTasksManager(api),
                        taskId: 'daily',
                        initial: PanelTaskDraft.fromTask({
                          ..._task,
                          'notify': {'mode': 'none', 'ids': <String>[]},
                        }),
                        onUnauthorized: (_) async => fail('Unexpected 401'),
                      ),
                    ),
                  ),
                  child: const Text('打开延迟表单'),
                ),
              ),
            ),
          ),
        );
        final delay = find.byWidgetPredicate(
          (widget) =>
              widget is SegmentedButton<String> &&
              widget.segments.any(
                (segment) =>
                    segment.value == 'default' &&
                    segment.label is Text &&
                    (segment.label! as Text).data == '全局',
              ),
        );
        for (final mode in const ['none', 'default', 'custom']) {
          final previousWrites = writes.length;
          await tester.tap(find.text('打开延迟表单'));
          await pumpUntilFound(tester, _field('任务名称'));
          expect(optionReads, previousWrites + 1);
          await tester.pumpAndSettle();
          final scrollable = _pageScroll(PanelTaskEditorView);
          await _reveal(tester, delay, scrollable);
          if (mode == 'none') {
            await _capture(tester, key, '$prefix-delay-labels');
          }
          final control = tester.widget<SegmentedButton<String>>(delay);
          expect(control.selected, {'custom'});
          for (final segment in control.segments) {
            final label = segment.label! as Text;
            final labelFinder = find.descendant(
              of: delay,
              matching: find.byWidget(label),
            );
            expect(labelFinder.hitTestable(), findsOneWidget);
            final paragraph = tester.renderObject<RenderParagraph>(
              find.descendant(of: labelFinder, matching: find.byType(RichText)),
            );
            final boxes = paragraph.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: label.data!.length),
            );
            expect(boxes, isNotEmpty);
            expect(
              boxes.map((box) => box.top).toSet(),
              hasLength(1),
              reason: '${label.data} must stay on one line at $prefix',
            );
            expect(paragraph.didExceedMaxLines, isFalse);
            expect(
              boxes.every((box) => box.right <= paragraph.size.width + 1),
              isTrue,
              reason: '${label.data} must remain fully visible at $prefix',
            );
            if (segment.value == 'custom') {
              expect(label.semanticsLabel ?? label.data, contains('自定义'));
            }
          }
          final seconds = _field('随机延迟上限（秒）');
          await _reveal(tester, seconds, scrollable);
          expect(tester.widget<TextField>(seconds).controller!.text, '12');
          await tester.enterText(seconds, '19');
          await _reveal(tester, delay, scrollable, delta: -120);
          final target = control.segments.singleWhere(
            (segment) => segment.value == mode,
          );
          final choice = find.descendant(
            of: delay,
            matching: find.byWidget(target.label!),
          );
          expect(choice.hitTestable(), findsOneWidget);
          await tester.tap(choice);
          await tester.pumpAndSettle();
          expect(tester.widget<SegmentedButton<String>>(delay).selected, {
            mode,
          });
          expect(writes, hasLength(previousWrites));
          if (mode == 'custom') {
            await _reveal(tester, seconds, scrollable);
            expect(tester.widget<TextField>(seconds).controller!.text, '19');
            for (final invalid in const ['0', '121']) {
              await tester.enterText(seconds, invalid);
              await tester.tap(find.text('保存任务'));
              await tester.pumpAndSettle();
              expect(writes, hasLength(previousWrites));
              await _reveal(tester, find.text('请输入 1 到 120 之间的整数'), scrollable);
            }
            await tester.enterText(seconds, '19');
            await tester.pumpAndSettle();
          } else {
            expect(seconds, findsNothing);
          }
          await _reveal(tester, delay, scrollable, delta: -120);
          await _capture(tester, key, '$prefix-delay-$mode');
          await tester.tap(find.text('保存任务'));
          await pumpUntilFound(tester, find.text('打开延迟表单'));
          await tester.pumpAndSettle();
          expect(writes, hasLength(previousWrites + 1));
          final task = writes.last['task'] as Map<String, dynamic>;
          expect(task['random_delay'], {
            'mode': mode,
            'seconds': mode == 'custom' ? 19 : 0,
          });
          expect(task['retry'], _task['retry']);
          expect(task['collection_id'], _task['collection_id']);
          expect(task['proxy_id'], _task['proxy_id']);
          expect(tester.takeException(), isNull);
        }
        expect(optionReads, 3);
        expect(capabilityReads, 3);
      });

      testWidgets('$prefix task detail keeps all sections reachable', (
        tester,
      ) async {
        var reads = 0;
        final api = _api((request) async {
          expect(request.method, 'GET');
          reads++;
          if (request.url.path == '/api/task/daily/log') {
            return _json({
              'ok': true,
              'log': List.generate(
                12,
                (i) => '[$i] Archive verified',
              ).join('\n'),
            });
          }
          expect(request.url.path, '/api/task/daily');
          return _json({
            'ok': true,
            'task': _task,
            'runtime': {'running': false, 'status': 'stopped'},
            'history': [
              {
                'id': 'history-1',
                'start_at': '2026-11-29 08:00:00',
                'status': 'timeout',
                'duration_seconds': 300,
                'return_code': -9,
                'message': _remark,
              },
            ],
          });
        });
        addTearDown(api.close);
        final key = await _mount(
          tester,
          size,
          brightness,
          PanelTaskDetailView(
            manager: PanelTasksManager(api),
            taskId: 'daily',
            taskName: _name,
            onUnauthorized: (_) async => fail('Unexpected 401'),
          ),
        );
        await pumpUntilFound(tester, find.text('任务状态'));
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-detail-top');
        final scrollable = _pageScroll(PanelTaskDetailView);
        await _reveal(tester, find.text('编辑配置内容'), scrollable);
        expect(find.text('synthetic-secret'), findsNothing);
        await _capture(tester, key, '$prefix-detail-settings');
        await _reveal(tester, find.text('任务变量（1）'), scrollable);
        await tester.tap(find.text('任务变量（1）'));
        await tester.pumpAndSettle();
        await _reveal(tester, find.byTooltip('显示变量值'), scrollable);
        expect(find.text('已隐藏'), findsOneWidget);
        await _capture(tester, key, '$prefix-detail-environment');
        await tester.tap(find.byTooltip('显示变量值'));
        await tester.pump();
        expect(find.text('synthetic-secret'), findsOneWidget);
        await tester.tap(find.byTooltip('隐藏变量值'));
        await tester.pump();
        expect(find.text('synthetic-secret'), findsNothing);
        await _reveal(tester, find.byTooltip('刷新任务日志'), scrollable);
        await _capture(tester, key, '$prefix-detail-log');
        await tester.tap(find.byTooltip('刷新任务日志'));
        await pumpUntil(tester, () => reads == 3);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix collections support dialogs and member selection', (
        tester,
      ) async {
        final writes = <String>[];
        var availableReads = 0;
        final api = _api((request) async {
          if (request.method != 'GET') {
            expect(request.url.path, '/api/collection/add-task/group-1');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['task_ids'], ['daily']);
            expect(body['expected_collections'], {'daily': ''});
            expect(body['request_id'], matches(RegExp(r'^[a-f0-9]{32}$')));
            writes.add(request.url.path);
            return _json({'ok': true});
          }
          if (request.url.path == '/api/collections') {
            return _json({
              'ok': true,
              'items': [_group],
              'page': 1,
              'pages': 1,
              'total': 1,
            });
          }
          expect(request.url.path, '/api/collection/group-1');
          final view = request.url.queryParameters['view'] ?? 'members';
          if (view == 'available') availableReads++;
          return _json({
            'ok': true,
            'collection': _group,
            'collection_version': 'revision-1',
            'view': view,
            'member_ids': ['daily'],
            'items': [
              {..._task, if (view == 'available') 'collection_id': ''},
            ],
            'page': 1,
            'pages': 1,
            'total': 1,
          });
        });
        addTearDown(api.close);
        final key = await _mount(
          tester,
          size,
          brightness,
          Scaffold(
            body: PanelCollectionsView(
              manager: PanelTasksManager(api),
              onUnauthorized: (_) async => fail('Unexpected 401'),
            ),
          ),
        );
        await pumpUntilFound(tester, find.text(_groupName));
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-collections');
        await tester.tap(find.text(_groupName));
        await pumpUntilFound(tester, find.byTooltip('编辑合集'));
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-collection-detail');
        await tester.tap(find.byTooltip('编辑合集'));
        await tester.pumpAndSettle();
        expect(
          MediaQuery.textScalerOf(tester.element(find.text('编辑合集'))).scale(16),
          32,
        );
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pumpAndSettle();
        await _tapDialogField(tester, '合集名称');
        await tester.enterText(_field('合集名称'), '取消后不保存');
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-collection-edit-keyboard');
        await _tapDialogField(tester, '备注');
        await tester.enterText(_field('备注'), '取消后丢弃的备注');
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-collection-remark-keyboard');
        _expectDialogAction(tester, find.widgetWithText(TextButton, '取消'));
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(writes, isEmpty);
        await tester.tap(find.byTooltip('编辑合集'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(_field('合集名称')).controller!.text,
          _groupName,
        );
        expect(
          tester.widget<TextField>(_field('备注')).controller!.text,
          _remark,
        );
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        expect(writes, isEmpty);
        await tester.tap(find.byTooltip('删除合集'));
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-collection-delete');
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(writes, isEmpty);
        final scrollable = _verticalScroll();
        await _reveal(tester, find.text('添加任务'), scrollable, delta: -120);
        await tester.tap(find.text('添加任务'));
        await pumpUntil(tester, () => availableReads > 0);
        await _reveal(tester, find.byType(CheckboxListTile), scrollable);
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pump();
        await _reveal(tester, find.text('加入 1 个任务'), scrollable);
        await _capture(tester, key, '$prefix-collection-add');
        await tester.tap(find.text('加入 1 个任务'));
        await pumpUntil(tester, () => writes.length == 1);
        await pumpUntilFound(tester, find.text('选择任务'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix collection create and edit save above keyboard', (
        tester,
      ) async {
        final writes = <Map<String, dynamic>>[];
        Map<String, dynamic>? saved;
        final api = _api((request) async {
          if (request.method == 'POST') {
            expect(request.url.path, '/api/collection/save');
            expect(request.headers['x-csrf-token'], _session.csrfToken);
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['request_id'], matches(RegExp(r'^[a-f0-9]{32}$')));
            if (writes.isEmpty) {
              expect(body['collection_id'], '');
              expect(body.containsKey('collection_version'), isFalse);
              expect(body['name'], _groupName);
              expect(body['remark'], _remark);
            } else {
              expect(writes, hasLength(1));
              expect(body['collection_id'], 'group-1');
              expect(body['collection_version'], 'revision-1');
              expect(body['request_id'], isNot(writes.first['request_id']));
              expect(body['name'], '更新后的合集');
              expect(body['remark'], '更新后的备注');
            }
            writes.add(body);
            saved = {
              'id': 'group-1',
              'name': body['name'],
              'remark': body['remark'],
              'member_count': 0,
            };
            return _json({'ok': true, 'collection_id': 'group-1'});
          }
          expect(request.method, 'GET');
          if (request.url.path == '/api/collections') {
            return _json({
              'ok': true,
              'items': [?saved],
              'page': 1,
              'pages': 1,
              'total': saved == null ? 0 : 1,
            });
          }
          expect(request.url.path, '/api/collection/group-1');
          return _json({
            'ok': true,
            'collection': saved,
            'collection_version': 'revision-${writes.length}',
            'view': 'members',
            'member_ids': <String>[],
            'items': <Map<String, dynamic>>[],
            'page': 1,
            'pages': 1,
            'total': 0,
          });
        });
        addTearDown(api.close);
        final key = await _mount(
          tester,
          size,
          brightness,
          Scaffold(
            body: PanelCollectionsView(
              manager: PanelTasksManager(api),
              onUnauthorized: (_) async => fail('Unexpected 401'),
            ),
          ),
        );
        await pumpUntilFound(tester, find.byTooltip('新建合集'));
        await tester.tap(find.byTooltip('新建合集'));
        await tester.pumpAndSettle();
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pumpAndSettle();
        final save = find.widgetWithText(FilledButton, '保存');
        expect(tester.widget<FilledButton>(save).onPressed, isNull);
        await _tapDialogField(tester, '合集名称');
        await tester.enterText(_field('合集名称'), '   ');
        await tester.pump();
        expect(tester.widget<FilledButton>(save).onPressed, isNull);
        expect(writes, isEmpty);
        await tester.enterText(_field('合集名称'), '  $_groupName  ');
        await _tapDialogField(tester, '备注');
        await tester.enterText(_field('备注'), '  $_remark  ');
        await tester.pumpAndSettle();
        _expectDialogAction(tester, save);
        await _capture(tester, key, '$prefix-collection-create-keyboard');
        await tester.tap(save);
        await pumpUntilFound(tester, find.byTooltip('编辑合集'));
        await tester.pumpAndSettle();
        expect(writes, hasLength(1));
        await tester.tap(find.byTooltip('编辑合集'));
        await tester.pumpAndSettle();
        await _tapDialogField(tester, '合集名称');
        expect(
          tester.widget<TextField>(_field('合集名称')).controller!.text,
          _groupName,
        );
        await tester.enterText(_field('合集名称'), '  更新后的合集  ');
        await _tapDialogField(tester, '备注');
        expect(
          tester.widget<TextField>(_field('备注')).controller!.text,
          _remark,
        );
        await tester.enterText(_field('备注'), '  更新后的备注  ');
        await tester.pumpAndSettle();
        _expectDialogAction(tester, save);
        await _capture(tester, key, '$prefix-collection-save-keyboard');
        await tester.tap(save);
        await pumpUntilFound(tester, find.text('更新后的合集'));
        await tester.pumpAndSettle();
        expect(writes, hasLength(2));
        expect(find.text('更新后的备注'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix task list filters, menus and bulk cancellation', (
        tester,
      ) async {
        final queries = <Map<String, String>>[];
        var optionReads = 0;
        final client = panelMockClient((request) async {
          expect(request.method, 'GET', reason: 'Cancel must never submit');
          switch (request.url.path) {
            case '/api/status':
              return utf8Response(jsonEncode([_task]), 200);
            case '/api/tasks':
              queries.add(request.url.queryParameters);
              return _json({
                'ok': true,
                'items': [_task],
                'page': 1,
                'pages': 2,
                'total': 51,
              });
            case '/api/dashboard/runtime':
            case '/api/scheduler/status':
              return _json({'ok': true});
            case '/api/scheduler/jobs':
              return _json({'ok': true, 'jobs': []});
            case '/api/tasks/form-options':
              optionReads++;
              return _json(_options);
            default:
              fail('Unexpected read: ${request.url}');
          }
        });
        final key = await _mount(
          tester,
          size,
          brightness,
          PanelTasksView(
            server: const PanelServer(name: 'FLS', url: 'https://fls.example'),
            client: client,
            credentialStore: _MemoryCredentials(),
          ),
        );
        await pumpUntilFound(tester, find.text('任务'));
        expect(find.byTooltip('新建任务'), findsNothing);
        await tester.tap(find.text('任务'));
        await pumpUntil(tester, () => queries.isNotEmpty);
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-list');
        expect(find.byTooltip('新建任务').hitTestable(), findsOneWidget);
        expect(find.byType(FloatingActionButton), findsNothing);
        final count = tester.renderObject<RenderParagraph>(find.text('51 项'));
        final countBoxes = count.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 4),
        );
        expect(countBoxes, isNotEmpty);
        expect(countBoxes.map((box) => box.top).toSet(), hasLength(1));
        for (final visualLabel in const ['全部', '运行', '启用', '停用']) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(visualLabel),
              matching: find.byType(RichText),
            ),
          );
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: visualLabel.length),
          );
          expect(boxes, isNotEmpty);
          expect(boxes.map((box) => box.top).toSet(), hasLength(1));
          expect(
            boxes.every((box) => box.right <= paragraph.size.width + 1),
            isTrue,
            reason: '$visualLabel must fit on one line at $prefix',
          );
        }
        for (final label in const ['筛选运行中的任务', '筛选已启用的任务', '筛选已停用的任务']) {
          expect(find.bySemanticsLabel(label), findsOneWidget);
        }
        final scrollable = find
            .descendant(
              of: find.byKey(const ValueKey('task-sections')),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Scrollable &&
                    widget.axisDirection == AxisDirection.down,
              ),
            )
            .first;
        await _reveal(tester, find.text('启用'), scrollable, delta: -120);
        await tester.tap(find.text('启用'));
        await pumpUntil(tester, () => queries.last['status'] == 'enabled');
        await tester.pumpAndSettle();
        await _reveal(tester, find.byTooltip('任务排序'), scrollable);
        await tester.tap(find.byTooltip('任务排序'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('最近运行').last);
        await pumpUntil(tester, () => queries.last['sort'] == 'recent_run');
        await _reveal(tester, find.byTooltip('任务操作'), scrollable);
        await tester.tap(find.byTooltip('任务操作'));
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-task-menu');
        await tester.tap(find.text('删除任务'));
        await tester.pumpAndSettle();
        await _capture(tester, key, '$prefix-task-delete');
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        await _reveal(tester, find.text(_name), scrollable);
        await tester.longPress(find.text(_name));
        await tester.pumpAndSettle();
        await _reveal(tester, find.byTooltip('批量操作'), scrollable, delta: -120);
        await tester.tap(find.byTooltip('批量操作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        await _reveal(tester, find.byTooltip('下一页'), scrollable);
        await tester.tap(find.byTooltip('下一页'));
        await pumpUntil(tester, () => queries.last['page'] == '2');
        await tester.pumpAndSettle();
        final queryCount = queries.length;
        final currentQuery = Map<String, String>.of(queries.last);
        for (var attempt = 0; attempt < 2; attempt++) {
          final create = find.byTooltip('新建任务');
          expect(create.hitTestable(), findsOneWidget);
          await tester.tap(create);
          await pumpUntilFound(tester, _field('任务名称'));
          expect(optionReads, attempt + 1);
          await tester.pumpAndSettle();
          expect(find.byType(PanelTaskEditorView), findsOneWidget);
          final name = _field('任务名称');
          await _reveal(tester, name, _pageScroll(PanelTaskEditorView));
          expect(tester.widget<TextField>(name).controller!.text, isEmpty);
          if (attempt == 0) {
            await tester.enterText(name, '尚未保存的新任务');
            await tester.pumpAndSettle();
            await _capture(tester, key, '$prefix-create-draft');
          }
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(find.byType(PanelTaskEditorView), findsNothing);
          expect(find.byTooltip('新建任务').hitTestable(), findsOneWidget);
          expect(queries, hasLength(queryCount));
          expect(queries.last, currentQuery);
        }
        await _capture(tester, key, '$prefix-create-return');
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'removing an environment row preserves the next value and masking',
    (tester) async {
      final api = _api((request) async {
        expect(request.method, 'GET');
        return _json(_options);
      });
      addTearDown(api.close);
      await _mount(
        tester,
        const Size(360, 640),
        Brightness.light,
        PanelTaskEditorView(
          manager: PanelTasksManager(api),
          initial: PanelTaskDraft.fromTask({
            ..._task,
            'env': {'FIRST': 'first-value', 'SECOND': 'second-value'},
          }),
          onUnauthorized: (_) async => fail('Unexpected 401'),
        ),
      );
      await pumpUntilFound(tester, find.text('任务名称'));
      final scrollable = _pageScroll(PanelTaskEditorView);
      final firstName = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.controller?.text == 'FIRST',
      );
      await _reveal(tester, firstName, scrollable);
      await tester.tap(
        find.descendant(
          of: find.ancestor(
            of: firstName,
            matching: find.byType(TextFormField),
          ),
          matching: find.byTooltip('删除变量'),
        ),
      );
      await tester.pumpAndSettle();
      await _reveal(tester, _field('变量值'), scrollable);
      expect(
        tester.widget<TextField>(_field('变量名')).controller!.text,
        'SECOND',
      );
      expect(
        tester.widget<TextField>(_field('变量值')).controller!.text,
        'second-value',
      );
      expect(tester.widget<TextField>(_field('变量值')).obscureText, isTrue);
      await tester.enterText(_field('变量值'), 'edited-second-value');
      await tester.tap(find.byTooltip('显示变量值'));
      await tester.pump();
      expect(find.text('edited-second-value'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

PanelApiClient _api(
  Future<http.Response> Function(http.Request) handler, {
  PanelActionStore? actionStore,
}) => PanelApiClient(
  baseUrl: 'https://fls.example',
  credentials: _session,
  actionStore: actionStore,
  client: panelMockClient(handler),
);

http.Response _json(Map<String, dynamic> value) =>
    utf8Response(jsonEncode(value), 200);

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Finder _pageScroll(Type type) => find
    .descendant(of: find.byType(type), matching: find.byType(Scrollable))
    .first;

Finder _verticalScroll() => find
    .byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    )
    .first;

Future<void> _tapDialogField(WidgetTester tester, String label) async {
  final field = _field(label);
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(editable);
  await tester.pumpAndSettle();
  final scroller = find
      .ancestor(of: field, matching: find.byType(SingleChildScrollView))
      .first;
  final view = tester.view;
  final keyboardTop =
      (view.physicalSize.height - view.viewInsets.bottom) /
      view.devicePixelRatio;
  final visible = tester
      .getRect(scroller)
      .intersect(
        Rect.fromLTWH(
          0,
          0,
          view.physicalSize.width / view.devicePixelRatio,
          keyboardTop,
        ),
      );
  final visibleEditable = visible.intersect(tester.getRect(editable));
  expect(
    visibleEditable.height,
    greaterThanOrEqualTo(32),
    reason: '$label must show at least one line above the keyboard',
  );
  expect(visibleEditable.width, greaterThanOrEqualTo(32));
  // A multiline field can be taller than the viewport; tap its visible part.
  final tapPoint = visibleEditable.center;
  expect(
    tester.hitTestOnBinding(tapPoint).path.map((entry) => entry.target),
    contains(tester.renderObject(editable)),
    reason: '$label must receive taps in its visible area',
  );
  await tester.tapAt(tapPoint);
  await tester.pumpAndSettle();
  expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
}

void _expectDialogAction(WidgetTester tester, Finder action) {
  expect(action.hitTestable(), findsOneWidget);
  final view = tester.view;
  expect(
    tester.getRect(action).bottom,
    lessThanOrEqualTo(
      (view.physicalSize.height - view.viewInsets.bottom) /
              view.devicePixelRatio +
          1,
    ),
  );
}

Future<void> _reveal(
  WidgetTester tester,
  Finder target,
  Finder scrollable, {
  double delta = 120,
}) async {
  if (target.hitTestable().evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, delta, scrollable: scrollable);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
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

class _MemoryCredentials implements PanelCredentialStore {
  @override
  Future<PanelSessionCredentials?> read(String panelUrl) async => _session;

  @override
  Future<void> write(String panelUrl, PanelSessionCredentials value) async =>
      fail('Layout tests must not replace credentials');

  @override
  Future<void> delete(String panelUrl) async =>
      fail('Layout tests must not delete credentials');
}
