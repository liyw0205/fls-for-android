import 'dart:convert';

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

import 'panel_test_http.dart';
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
    }
  }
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
