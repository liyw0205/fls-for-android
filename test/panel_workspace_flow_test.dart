import 'dart:convert';

import 'package:fls_for_android/features/panel_config_view.dart';
import 'package:fls_for_android/features/panel_management_view.dart';
import 'package:fls_for_android/features/panel_records_view.dart';
import 'package:fls_for_android/features/panel_tasks_view.dart';
import 'package:fls_for_android/features/panel_workspace.dart';
import 'package:fls_for_android/models/panel_server.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, actionReceiptResponse, requestId;
import 'panel_control_test.dart' show controlInfo;
import 'panel_notify_test.dart' show notifyPageFixture, notifySchemaFixture;
import 'panel_proxy_manager_test.dart' show proxyFixture, proxyPageFixture;
import 'panel_test_http.dart';
import 'panel_time_test.dart' show timeHistory, timeSnapshot;
import 'script_layout_support.dart';

const _session = PanelSessionCredentials(
  cookie: 'fls_native_session=workspace-flow',
  csrfToken: 'workspace-flow-csrf',
);
const _task = {
  'id': 'daily',
  'name': '导航任务',
  'command': 'python /scripts/demo.py',
  'cron': '0 8 * * *',
  'enabled': true,
  'running': false,
  'run_count': 1,
};
const _script = {
  'id': 'demo',
  'name': '全量导航校验脚本',
  'type': 'raw',
  'link_name': 'demo.py',
  'description': '核对实际原生详情、安装选项与返回路径。',
  'has_install': true,
};
const _content = 'print("workspace")\n';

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
      final prefix = 'workspace-flow-${brightness.name}-${size.width.toInt()}';
      testWidgets('$prefix follows native business routes and retains search', (
        tester,
      ) async {
        final credentials = _FlowCredentials();
        final requests = <http.Request>[];
        final client = panelMockClient((request) async {
          requests.add(request);
          expect(request.method, 'GET');
          expect(request.headers['cookie'], _session.cookie);
          expect(request.headers['x-token'], isNull);
          return _response(request);
        });
        addTearDown(client.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          PanelTasksView(
            server: const PanelServer(
              name: 'Workspace FLS',
              url: 'https://workspace.example',
            ),
            credentialStore: credentials,
            client: client,
          ),
        );
        int reads(String path) =>
            requests.where((request) => request.url.path == path).length;
        await pumpUntilFound(tester, find.text('workspace-time'));
        expect(find.text('workspace.example'), findsOneWidget);
        expect(reads('/api/scripts/tree'), 0);
        expect(reads('/api/online-scripts/catalog'), 0);
        await captureScriptLayout(tester, key, '$prefix-overview');

        await _select(tester, size, PanelDestination.tasks);
        await pumpUntil(
          tester,
          () =>
              reads('/api/tasks') == 1 &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty,
        );
        final taskSection = find.byKey(const ValueKey('task-sections'));
        await tester.enterText(
          find.descendant(of: taskSection, matching: find.byType(TextField)),
          '保留未提交搜索',
        );
        await tester.pumpAndSettle();
        final taskReadsBeforeDetail = reads('/api/tasks');
        expect(taskReadsBeforeDetail, 1);
        await _revealSectionControl(tester, taskSection, find.text('导航任务'));
        expect(find.text('导航任务').hitTestable(), findsOneWidget);
        await tester.tap(find.text('导航任务'));
        await tester.pump();
        await pumpUntilFound(tester, find.text('任务状态'));
        await revealScriptControl(tester, find.text('python /scripts/demo.py'));
        await pumpUntil(
          tester,
          () =>
              reads('/api/task/daily/log') == 1 &&
              find.byType(CircularProgressIndicator).evaluate().isEmpty,
        );
        expect(find.text('正在读取日志'), findsNothing);
        await captureScriptLayout(tester, key, '$prefix-task-detail');
        await _back(tester);
        await pumpUntil(
          tester,
          () => reads('/api/tasks') == taskReadsBeforeDetail + 1,
        );
        expect(find.text('保留未提交搜索'), findsOneWidget);
        final taskReads = reads('/api/tasks');
        expect(reads('/api/task/daily'), 1);
        expect(reads('/api/task/daily/log'), 1);
        expect(
          requests
              .where((request) => request.url.path == '/api/tasks')
              .map((request) => request.url.queryParameters['q']),
          everyElement(''),
          reason: 'Returning from details must not submit the search draft',
        );

        await _select(tester, size, PanelDestination.scripts);
        await pumpUntilFound(tester, find.text('demo.py'));
        expect(reads('/api/online-scripts/catalog'), 0);
        await tapScriptControl(tester, find.text('demo.py'));
        await pumpUntil(
          tester,
          () => tester
              .widgetList<TextField>(find.byType(TextField))
              .any((field) => field.controller?.text == _content),
        );
        expect(find.byTooltip('保存文件'), findsOneWidget);
        await captureScriptLayout(tester, key, '$prefix-file-editor');
        await _back(tester);
        await tapScriptControl(tester, find.text('在线脚本'));
        await pumpUntilFound(tester, find.text(_script['name'] as String));
        await tapScriptControl(tester, find.text(_script['name'] as String));
        await pumpUntilFound(tester, find.text('安装 / 更新'));
        await tapScriptControl(tester, find.text('安装 / 更新'));
        final continueInstall = find.widgetWithText(FilledButton, '继续安装');
        await pumpUntil(
          tester,
          () =>
              continueInstall.evaluate().length == 1 &&
              tester.widget<FilledButton>(continueInstall).onPressed != null,
        );
        await revealScriptControl(tester, find.text('继续安装'));
        await captureScriptLayout(tester, key, '$prefix-install-options');
        await _back(tester);
        await pumpUntilFound(tester, find.text('安装 / 更新'));
        await _back(tester);
        await pumpUntilFound(tester, find.text(_script['name'] as String));
        final catalogReads = reads('/api/online-scripts/catalog');

        await _select(tester, size, PanelDestination.records);
        await pumpUntil(
          tester,
          () =>
              reads('/api/history') == 1 &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty,
        );
        await _revealSectionControl(
          tester,
          find.byType(PanelRecordsView),
          find.text('工作区任务记录'),
        );
        await captureScriptLayout(tester, key, '$prefix-records');
        await _select(tester, size, PanelDestination.manage);
        await _revealSectionControl(
          tester,
          find.byType(PanelManagementView),
          find.text('原操作记录'),
        );
        await tapScriptControl(tester, find.text('原操作记录'));
        await pumpUntilFound(tester, find.text('暂无操作记录'));
        await captureScriptLayout(tester, key, '$prefix-recovery');
        await _back(tester);
        expect(find.text('workspace.example'), findsOneWidget);

        await _select(tester, size, PanelDestination.tasks);
        expect(find.text('保留未提交搜索'), findsOneWidget);
        expect(reads('/api/tasks'), taskReads);
        await _select(tester, size, PanelDestination.scripts);
        expect(find.text(_script['name'] as String), findsOneWidget);
        expect(reads('/api/online-scripts/catalog'), catalogReads);
        expect(reads('/api/scripts/tree'), 1);
        expect(reads('/api/scripts/file'), 1);
        expect(reads('/api/online-scripts/install-options/demo'), 1);
        expect(requests.every((request) => request.method == 'GET'), isTrue);
        expect(
          (await tester.runAsync(
            () => const SharedPanelActionStore().load(
              'https://workspace.example',
            ),
          ))!,
          isEmpty,
        );
        expect(credentials.value, same(_session));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('$prefix returns from all native management routes', (
        tester,
      ) async {
        const panel = 'https://workspace.example';
        const store = SharedPanelActionStore();
        final record = actionRecord(panel: panel);
        await tester.runAsync(() => store.add(record));
        final credentials = _FlowCredentials();
        final requests = <http.Request>[];
        final client = panelMockClient((request) async {
          requests.add(request);
          expect(request.method, 'GET');
          expect(request.headers['cookie'], _session.cookie);
          expect(request.headers['x-token'], isNull);
          expect(request.url.queryParameters.containsKey('reveal'), isFalse);
          return _managementResponse(request);
        });
        addTearDown(client.close);
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          PanelTasksView(
            server: const PanelServer(name: 'Workspace FLS', url: panel),
            credentialStore: credentials,
            client: client,
          ),
        );
        int reads(String path) =>
            requests.where((request) => request.url.path == path).length;
        Future<void> capture(String name) =>
            captureScriptLayout(tester, key, '$prefix-management-$name');
        Future<void> loaded(String path, {int count = 1}) => pumpUntil(
          tester,
          () =>
              reads(path) == count &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty &&
              find.byType(CircularProgressIndicator).evaluate().isEmpty,
        );
        Future<double> open(String label) async {
          await _revealSectionControl(
            tester,
            find.byType(PanelManagementView),
            find.text(label),
          );
          await revealScriptControl(tester, find.text(label));
          final offset = _managementPosition(tester);
          await tapScriptControl(tester, find.text(label));
          await tester.pump(const Duration(milliseconds: 350));
          return offset;
        }

        Future<void> close(double offset) async {
          await _back(tester);
          await pumpUntilFound(tester, find.byType(PanelManagementView));
          expect(_managementPosition(tester), closeTo(offset, 0.1));
          expect(find.text('workspace.example'), findsOneWidget);
        }

        await pumpUntilFound(tester, find.text('workspace-time'));
        await _select(tester, size, PanelDestination.tasks);
        await loaded('/api/tasks');
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('task-sections')),
            matching: find.byType(TextField),
          ),
          '管理返回后保留搜索',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await _select(tester, size, PanelDestination.manage);

        var offset = await open('全局变量');
        await loaded('/api/env/variables');
        await revealScriptControl(tester, find.text('WORKSPACE_ENDPOINT'));
        await revealScriptControl(tester, _field('搜索变量名'), delta: -100);
        await tester.enterText(_field('搜索变量名'), '未提交变量筛选');
        FocusManager.instance.primaryFocus?.unfocus();
        await capture('environment');
        await close(offset);

        offset = await open('应用配置');
        await loaded('/api/config/settings');
        await _revealConfigField(tester, '面板端口');
        await tester.enterText(_field('面板端口'), '5701');
        await _revealConfigField(tester, '新登录 Token');
        expect(
          tester.widget<TextField>(_field('新登录 Token')).obscureText,
          isTrue,
        );
        await tester.enterText(_field('新登录 Token'), 'workspace-draft-token');
        FocusManager.instance.primaryFocus?.unfocus();
        await tapScriptControl(tester, find.text('保存配置'));
        await pumpUntilFound(tester, find.text('确认保存配置'));
        await capture('config-cancel');
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        await _revealConfigField(tester, '面板端口', delta: -200);
        expect(
          tester.widget<TextField>(_field('面板端口')).controller!.text,
          '5701',
        );
        await close(offset);
        offset = await open('应用配置');
        await loaded('/api/config/settings', count: 2);
        expect(
          tester.widget<TextField>(_field('面板端口')).controller!.text,
          '5700',
        );
        await _revealConfigField(tester, '新登录 Token');
        expect(
          tester.widget<TextField>(_field('新登录 Token')).controller!.text,
          '',
        );
        expect(
          tester.widget<TextField>(_field('新登录 Token')).obscureText,
          isTrue,
        );
        await capture('config-reopened');
        await close(offset);

        offset = await open('依赖与运行器');
        await loaded('/api/deps/packages');
        await revealScriptControl(tester, find.text('workspace-adapter'));
        await capture('dependencies');
        expect(reads('/api/runtime/status'), 0);
        await revealScriptControl(tester, find.text('运行器'), delta: -100);
        await tapScriptControl(tester, find.text('运行器'));
        await loaded('/api/runtime/status');
        await revealScriptControl(tester, find.text('Python'));
        await capture('runtimes');
        await close(offset);

        offset = await open('代理管理');
        await loaded('/api/proxy/settings');
        await revealScriptControl(tester, find.text('Workspace proxy'));
        await capture('proxies');
        expect(reads('/api/proxy/checks'), 0);
        await tapScriptControl(tester, find.byTooltip('检测历史'));
        await pumpUntilFound(tester, find.text('暂无检测记录'));
        await capture('proxy-history');
        await _back(tester);
        await pumpUntilFound(tester, find.text('Workspace proxy'));
        await close(offset);

        offset = await open('通知渠道');
        await loaded('/api/notify/settings');
        await revealScriptControl(tester, find.text('Alpha'));
        await capture('notifications');
        expect(reads('/api/notify/deliveries'), 0);
        await tapScriptControl(tester, find.byTooltip('通知投递历史'));
        await pumpUntilFound(tester, find.text('暂无投递记录'));
        await revealScriptControl(tester, find.text('暂无投递记录'));
        await capture('notify-history');
        await _back(tester);
        await pumpUntilFound(tester, find.text('Alpha'));
        await close(offset);

        offset = await open('备份恢复');
        await pumpUntil(
          tester,
          () =>
              reads('/api/backup/native/restores') == 1 &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty,
        );
        await revealScriptControl(tester, find.text('workspace-backup.tar.gz'));
        await capture('backup');
        expect(reads('/api/status'), 1);
        await close(offset);
        await pumpUntil(tester, () => reads('/api/status') == 2);

        offset = await open('服务端维护');
        await pumpUntilFound(tester, find.text('启动时版本'));
        await capture('maintenance');
        await tapScriptControl(tester, find.text('面板控制'));
        await pumpUntilFound(tester, find.text('暂无控制请求'));
        await revealScriptControl(tester, find.text('暂无控制请求'));
        await capture('control');
        await _back(tester);
        await loaded('/api/about/native/info', count: 3);
        await tapScriptControl(tester, find.text('面板时间'));
        await loaded('/api/about/native/time-requests');
        await revealScriptControl(tester, find.text('系统 UTC'));
        await capture('time');
        await _back(tester);
        await loaded('/api/about/native/info', count: 5);
        await close(offset);

        offset = await open('原操作记录');
        await pumpUntilFound(tester, find.text('待核对'));
        expect(reads('/api/task/requests/$requestId'), 0);
        await capture('recovery-pending');
        await tapScriptControl(tester, find.byTooltip('查询原请求'));
        await pumpUntilFound(tester, find.text('已读取最终回执'));
        await revealScriptControl(tester, find.text('task-a · 已完成'));
        await capture('recovery');
        await close(offset);
        await capture('returned');

        await _select(tester, size, PanelDestination.tasks);
        expect(find.text('管理返回后保留搜索'), findsOneWidget);
        final counts = <String, int>{};
        for (final request in requests) {
          counts.update(
            request.url.path,
            (value) => value + 1,
            ifAbsent: () => 1,
          );
        }
        expect(counts, {
          '/api/status': 2,
          '/api/dashboard/runtime': 1,
          '/api/scheduler/status': 1,
          '/api/scheduler/jobs': 1,
          '/api/tasks': 1,
          '/api/env/variables': 1,
          '/api/config/settings': 2,
          '/api/deps/packages': 1,
          '/api/runtime/status': 1,
          '/api/proxy/settings': 1,
          '/api/proxy/checks': 1,
          '/api/notify/settings/schema': 1,
          '/api/notify/settings': 1,
          '/api/notify/deliveries': 1,
          '/api/backup/native/capabilities': 1,
          '/api/backup/native/files': 1,
          '/api/backup/native/jobs': 1,
          '/api/backup/native/restore-maintenance': 1,
          '/api/backup/native/restores': 1,
          '/api/about/native/info': 5,
          '/api/about/native/time': 1,
          '/api/about/native/time-requests': 1,
          '/api/about/native/installation': 1,
          '/api/task/requests/$requestId': 1,
        });
        expect(
          requests
              .where(
                (request) => const {
                  '/api/tasks',
                  '/api/env/variables',
                }.contains(request.url.path),
              )
              .map((request) => request.url.queryParameters['q']),
          everyElement(''),
        );
        final records = (await tester.runAsync(() => store.load(panel)))!;
        expect(records, hasLength(1));
        expect(records.single.toJson(), record.toJson());
        expect(credentials.value, same(_session));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is TextField &&
      (widget.decoration?.labelText == label ||
          widget.key == ValueKey('config-field-$label')),
);

double _managementPosition(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(
        of: find.byKey(const ValueKey('panel-management-list')),
        matching: find.byType(Scrollable),
      ),
    )
    .position
    .pixels;

Future<void> _revealConfigField(
  WidgetTester tester,
  String label, {
  double delta = 200,
}) async {
  final target = _field(label);
  await tester.scrollUntilVisible(
    target,
    delta,
    maxScrolls: 100,
    scrollable: find
        .descendant(
          of: find.byType(PanelConfigView),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        )
        .first,
  );
  await revealScriptControl(tester, target);
}

Future<void> _back(WidgetTester tester) async {
  final back = find.byType(BackButton).hitTestable();
  await pumpUntil(tester, () {
    if (back.evaluate().length != 1) return false;
    final route = ModalRoute.of(tester.element(back));
    return route?.isCurrent == true && (route?.animation?.isCompleted ?? true);
  });
  expect(back, findsOneWidget);
  await tester.tap(back);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _revealSectionControl(
  WidgetTester tester,
  Finder section,
  Finder target,
) async {
  await tester.scrollUntilVisible(
    target.hitTestable(),
    120,
    scrollable: find
        .descendant(
          of: section,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        )
        .first,
  );
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _select(
  WidgetTester tester,
  Size size,
  PanelDestination destination,
) async {
  final target = find.text(destination.label);
  if (size.width >= 840) {
    final sidebar = find.descendant(
      of: find.byType(ListView).first,
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      target.hitTestable(),
      destination.index <= 1 ? -120 : 120,
      scrollable: sidebar,
    );
  }
  await tapScriptControl(tester, target);
}

http.Response _managementResponse(http.Request request) {
  if (request.url.path == '/api/task/requests/$requestId') {
    expect(request.headers['x-fls-installation'], '1' * 32);
    return actionReceiptResponse();
  }
  final info = controlInfo();
  info['capabilities']['virtual_time'] = true;
  final payload = switch (request.url.path) {
    '/api/env/variables' => {
      ..._page([
        {'key': 'WORKSPACE_ENDPOINT', 'version': 'a' * 64},
      ]),
      'version': 'a' * 64,
    },
    '/api/config/settings' => {
      'ok': true,
      'settings': {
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
      'revision': 'a' * 64,
      'schema': <String, Object?>{},
      'credentials': {
        'token_configured': true,
        'token_managed_by_environment': false,
        'totp_configured': false,
        'security_verify_enabled': false,
        'security_verify_type': 'code',
      },
      'apply': {'status': 'succeeded', 'message': '', 'error_count': 0},
    },
    '/api/deps/packages' => _page([
      {'name': 'workspace-adapter', 'version': '1.0.0'},
    ]),
    '/api/runtime/status' => {
      'ok': true,
      'items': [
        {
          'key': 'python',
          'name': 'Python',
          'suffix': '.py',
          'status': 'available',
          'version': 'Python 3.12.11',
          'installable': false,
        },
      ],
    },
    '/api/proxy/settings' => proxyPageFixture(
      proxyFixture(name: 'Workspace proxy'),
    ),
    '/api/proxy/checks' => _page([]),
    '/api/notify/settings/schema' => notifySchemaFixture(),
    '/api/notify/settings' => notifyPageFixture(),
    '/api/notify/deliveries' => _page([]),
    '/api/backup/native/capabilities' => {
      'ok': true,
      'items': ['data', 'scripts'],
      'formats': ['zip'],
      'upload_limit_bytes': 10,
      'extracted_limit_bytes': 20,
      'entry_limit': 30,
      'preflight_enabled': true,
      'restore_enabled': true,
    },
    '/api/backup/native/files' => _page([
      {
        'name': 'workspace-backup.tar.gz',
        'version': 'f' * 64,
        'size_bytes': 2048,
        'modified_at': '2026-12-02 18:00:00',
      },
    ]),
    '/api/backup/native/jobs' => _page([]),
    '/api/backup/native/restore-maintenance' => {
      'ok': true,
      'maintenance': null,
    },
    '/api/backup/native/restores' => timeHistory(),
    '/api/about/native/info' => info,
    '/api/about/native/time' => timeSnapshot(),
    '/api/about/native/time-requests' => timeHistory(),
    _ => null,
  };
  return payload == null
      ? _response(request)
      : utf8Response(jsonEncode(payload), 200);
}

http.Response _response(http.Request request) {
  final payload = switch (request.url.path) {
    '/api/about/native/installation' => {
      'ok': true,
      'installation': {'status': 'ready', 'installation_id': '1' * 32},
    },
    '/api/dashboard/runtime' => {'ok': true, 'current_time': 'workspace-time'},
    '/api/scheduler/status' => {
      'ok': true,
      'status': 'succeeded',
      'status_label': '已完成',
      'task_count': 1,
      'scheduled_count': 1,
      'error': '',
    },
    '/api/scheduler/jobs' => {
      'ok': true,
      'jobs': [
        {
          'id': 'daily',
          'next_run_time': '2026-12-03 08:00:00',
          'trigger': 'cron[hour=8]',
        },
      ],
    },
    '/api/status' => [_task],
    '/api/tasks' => _page([_task]),
    '/api/task/daily' => {
      'ok': true,
      'task': {
        ..._task,
        'env': <String, dynamic>{},
        'notify': {'mode': 'default', 'ids': []},
        'random_delay': {'mode': 'none', 'seconds': 0},
        'retry': {'attempts': 0, 'interval_seconds': 60},
      },
      'runtime': {'running': false, 'status': 'stopped'},
      'history': [],
    },
    '/api/task/daily/log' => {
      'ok': true,
      'task_id': 'daily',
      'running': false,
      'lines': 200,
      'log': 'workspace log',
    },
    '/api/scripts/tree' => {
      ..._page([
        {
          'name': 'demo.py',
          'path': 'demo.py',
          'kind': 'file',
          'size_bytes': _content.length,
          'modified_at': 'now',
        },
      ]),
      'path': '',
      'parent': null,
    },
    '/api/scripts/file' => {
      'ok': true,
      'file': {
        'path': 'demo.py',
        'name': 'demo.py',
        'content': _content,
        'revision': 'a' * 64,
        'size_bytes': _content.length,
        'modified_at': 'now',
      },
    },
    '/api/online-scripts/catalog' => _page([_script]),
    '/api/online-scripts/detail/demo' => {'ok': true, 'item': _script},
    '/api/online-scripts/install-options/demo' => {
      ..._page([]),
      'script_id': 'demo',
      'proxies': [],
    },
    '/api/history' => _page([
      {
        'id': 'h1',
        'task_id': 'daily',
        'task_name': '工作区任务记录',
        'command': _task['command'],
        'status': 'success',
        'start_at': '2026-12-02 08:00:00',
        'duration_seconds': 2,
        'message': 'ok',
      },
    ]),
    '/api/logs' => _page([]),
    _ => throw StateError('Unexpected workspace request: ${request.url}'),
  };
  return utf8Response(jsonEncode(payload), 200);
}

Map<String, dynamic> _page(List<Object?> items) => {
  'ok': true,
  'items': items,
  'page': 1,
  'pages': 1,
  'total': items.length,
};

class _FlowCredentials implements PanelCredentialStore {
  PanelSessionCredentials? value = _session;

  @override
  Future<PanelSessionCredentials?> read(String panelUrl) async => value;

  @override
  Future<void> write(
    String panelUrl,
    PanelSessionCredentials credentials,
  ) async => value = credentials;

  @override
  Future<void> delete(String panelUrl) async => value = null;
}
