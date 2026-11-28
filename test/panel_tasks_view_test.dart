import 'dart:async';
import 'dart:convert';

import 'panel_test_http.dart';

import 'package:fls_for_android/features/panel_tasks_view.dart';
import 'package:fls_for_android/models/panel_server.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  const server = PanelServer(name: 'Home FLS', url: 'https://fls.example');
  const session = PanelSessionCredentials(
    cookie: 'fls_native_session=signed-session',
    csrfToken: 'csrf-session',
  );
  const tasks = [
    {
      'id': 'daily',
      'name': '每日签到',
      'command': 'python /scripts/daily.py',
      'cron': '0 8 * * *',
      'enabled': true,
      'running': false,
      'run_count': 3,
    },
    {
      'id': 'watcher',
      'name': '运行中的监控',
      'command': 'python /scripts/watch.py',
      'cron': '',
      'enabled': false,
      'running': true,
      'run_count': 1,
      'pid': 42,
    },
  ];

  for (final path in ['/api/status', '/api/dashboard/runtime']) {
    for (final status in [200, 401]) {
      testWidgets('late $path $status cannot change a replacement session', (
        tester,
      ) async {
        final credentials = _MemoryCredentials()..value = session;
        final delayed = Completer<http.Response>();
        addTearDown(() {
          if (!delayed.isCompleted) delayed.complete(utf8Response('{}', 503));
        });
        var hold = false;
        var held = false;
        final client = panelMockClient((request) async {
          if (request.url.path == '/api/auth/session') {
            return utf8Response(
              '{"ok":true,"authenticated":true,"requires_verification":false,"csrf_token":"csrf-new"}',
              200,
              headers: {
                'set-cookie': 'fls_native_session=new-session; HttpOnly',
              },
            );
          }
          final isOld = request.headers['cookie'] == session.cookie;
          if (hold && !held && isOld && request.url.path == path) {
            held = true;
            return delayed.future;
          }
          if (request.url.path == '/api/dashboard/runtime' && !isOld) {
            return utf8Response(
              '{"ok":true,"current_time":"new-session-time"}',
              200,
            );
          }
          return _dashboardResponse(request) ??
              _taskPageResponse(request, tasks) ??
              utf8Response(jsonEncode(tasks), 200);
        });
        await tester.pumpWidget(
          MaterialApp(
            home: PanelTasksView(
              server: server,
              credentialStore: credentials,
              client: client,
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('2026-11-25 12:00:00'));
        hold = true;
        await tester.tap(find.byTooltip('刷新概览'));
        await pumpUntil(tester, () => held);
        await tester.tap(find.byTooltip('面板选项'));
        await pumpUntilFound(tester, find.text('更换 Token'));
        await _waitForRouteTransition(tester, find.text('更换 Token'));
        await tester.tap(find.text('更换 Token'));
        await pumpUntilFound(tester, find.text('管理员 Token'));
        await _waitForRouteTransition(tester, find.text('管理员 Token'));
        await tester.enterText(find.byType(TextField), 'replacement-token');
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, '连接'));
        await pumpUntilFound(tester, find.text('new-session-time'));
        await tester.runAsync(() async {
          delayed.complete(
            status == 401
                ? utf8Response('{"ok":false,"msg":"old-session-expired"}', 401)
                : path == '/api/status'
                ? utf8Response('[]', 200)
                : utf8Response('{"ok":true,"current_time":"stale-time"}', 200),
          );
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pumpAndSettle();
        expect(find.text('new-session-time'), findsOneWidget);
        expect(find.text('stale-time'), findsNothing);
        expect(find.text('面板会话已过期，请重新连接'), findsNothing);
        expect(find.text('2'), findsOneWidget);
        expect(credentials.value?.cookie, 'fls_native_session=new-session');
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'background invalidates $path $status and foreground reloads',
        (tester) async {
          final credentials = _MemoryCredentials()..value = session;
          final delayed = Completer<http.Response>();
          addTearDown(() {
            if (!delayed.isCompleted) delayed.complete(utf8Response('{}', 503));
          });
          var hold = false;
          var held = false;
          var resumed = false;
          final client = panelMockClient((request) async {
            if (hold && !held && request.url.path == path) {
              held = true;
              return delayed.future;
            }
            if (resumed && request.url.path == '/api/dashboard/runtime') {
              return utf8Response(
                '{"ok":true,"current_time":"resumed-time"}',
                200,
              );
            }
            return _dashboardResponse(request) ??
                utf8Response(jsonEncode(tasks), 200);
          });
          await tester.pumpWidget(
            MaterialApp(
              home: PanelTasksView(
                server: server,
                credentialStore: credentials,
                client: client,
              ),
            ),
          );
          await pumpUntilFound(tester, find.text('2026-11-25 12:00:00'));
          hold = true;
          await tester.tap(find.byTooltip('刷新概览'));
          await pumpUntil(tester, () => held);
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
            await tester.pump();
          }
          expect(find.text('2026-11-25 12:00:00'), findsNothing);
          await tester.runAsync(() async {
            delayed.complete(
              status == 401
                  ? utf8Response('{"ok":false}', 401)
                  : path == '/api/status'
                  ? utf8Response('[]', 200)
                  : utf8Response(
                      '{"ok":true,"current_time":"stale-time"}',
                      200,
                    ),
            );
            await Future<void>.delayed(const Duration(milliseconds: 20));
          });
          await tester.pump();
          expect(credentials.value, session);
          expect(find.text('stale-time'), findsNothing);
          resumed = true;
          for (final state in [
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
            await tester.pump();
          }
          await pumpUntilFound(tester, find.text('resumed-time'));
          expect(find.text('2'), findsOneWidget);
          expect(find.text('面板会话已过期，请重新连接'), findsNothing);
          expect(credentials.value, session);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final status in [404, 401]) {
    testWidgets(
      'native service menu handles backend $status with the active session',
      (tester) async {
        final credentials = _MemoryCredentials()..value = session;
        final reads = <String>[];
        final client = panelMockClient((request) async {
          final dashboard = _dashboardResponse(request);
          if (dashboard != null) return dashboard;
          if (request.url.path == '/api/about/native/info') {
            reads.add(request.method);
            expect(request.headers['cookie'], session.cookie);
            return utf8Response(
              jsonEncode({'ok': false, 'msg': 'unavailable'}),
              status,
            );
          }
          final taskPage = _taskPageResponse(request, tasks);
          if (taskPage != null) return taskPage;
          return utf8Response(jsonEncode(tasks), 200);
        });
        await tester.pumpWidget(
          MaterialApp(
            home: PanelTasksView(
              server: server,
              credentialStore: credentials,
              client: client,
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('2026-11-25 12:00:00'));
        await tester.tap(find.text('管理'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('服务端维护').hitTestable(),
          120,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey('panel-management-list')),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.tap(find.text('服务端维护'));
        if (status == 404) {
          await pumpUntilFound(tester, find.text('当前面板尚不支持服务端维护，请升级 FLS 后重试'));
          expect(credentials.value, session);
        } else {
          await pumpUntilFound(tester, find.text('面板会话已过期，请重新连接'));
          await pumpUntil(
            tester,
            () =>
                credentials.value == null &&
                find.text('服务端维护').evaluate().isEmpty,
          );
          expect(find.text('服务端维护'), findsNothing);
          expect(credentials.value, isNull);
        }
        expect(reads, ['GET']);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('loads a saved session and filters real task summaries', (
    tester,
  ) async {
    final credentials = _MemoryCredentials()..value = session;
    final client = panelMockClient((request) async {
      expect(request.headers['cookie'], session.cookie);
      expect(request.headers['x-token'], isNull);
      final dashboard = _dashboardResponse(request);
      if (dashboard != null) return dashboard;
      final taskPage = _taskPageResponse(request, tasks);
      if (taskPage != null) return taskPage;
      return utf8Response(jsonEncode(tasks), 200);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: PanelTasksView(
          server: server,
          credentialStore: credentials,
          client: client,
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('2026-11-25 12:00:00'));

    expect(find.text('2026-11-25 12:00:00'), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
    expect(find.text('1 个任务已加入调度'), findsOneWidget);
    await tester.tap(find.text('任务'));
    await pumpUntilFound(tester, find.text('每日签到'));
    expect(find.text('每日签到'), findsOneWidget);
    expect(find.text('运行中的监控'), findsOneWidget);
    await tester.tap(find.text('运行中'));
    await pumpUntil(tester, () => find.text('每日签到').evaluate().isEmpty);
    expect(find.text('运行中的监控'), findsOneWidget);
    expect(find.text('每日签到'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens native collection list and member/available task views', (
    tester,
  ) async {
    final credentials = _MemoryCredentials()..value = session;
    final client = panelMockClient((request) async {
      final dashboard = _dashboardResponse(request);
      if (dashboard != null) return dashboard;
      if (request.url.path == '/api/status') {
        return utf8Response(jsonEncode(tasks), 200);
      }
      final taskPage = _taskPageResponse(request, tasks);
      if (taskPage != null) return taskPage;
      if (request.url.path == '/api/collections') {
        return utf8Response(
          '{"ok":true,"items":[{"id":"group-a","name":"每日合集","remark":"签到任务","member_count":1}],"page":1,"pages":1,"total":1}',
          200,
        );
      }
      if (request.url.path == '/api/collection/group-a') {
        if (request.url.queryParameters['view'] == 'available') {
          return utf8Response(
            '{"ok":true,"collection":{"id":"group-a","name":"每日合集","remark":"签到任务","member_count":1},"collection_version":"revision-a","view":"available","items":[{"id":"new-task","name":"可加入任务","command":"python task.py","cron":"","enabled":true,"running":false,"run_count":0,"collection_id":""}],"page":1,"pages":1,"total":1}',
            200,
          );
        }
        return utf8Response(
          '{"ok":true,"collection":{"id":"group-a","name":"每日合集","remark":"签到任务","member_count":1},"collection_version":"revision-a","view":"members","member_ids":["daily"],"items":[{"id":"daily","name":"已有任务","command":"python daily.py","cron":"","enabled":true,"running":false,"run_count":0,"collection_id":"group-a"}],"page":1,"pages":1,"total":1}',
          200,
        );
      }
      fail('Unexpected request: ${request.method} ${request.url}');
    });

    await tester.pumpWidget(
      MaterialApp(
        home: PanelTasksView(
          server: server,
          credentialStore: credentials,
          client: client,
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('2026-11-25 12:00:00'));
    await tester.tap(find.text('任务'));
    await pumpUntilFound(tester, find.text('每日签到'));
    await tester.tap(find.text('合集'));
    await pumpUntilFound(tester, find.text('每日合集'));
    await tester.tap(find.text('每日合集'));
    await pumpUntilFound(tester, find.text('已有任务'));
    await tester.tap(find.text('添加任务'));
    await pumpUntilFound(tester, find.text('可加入任务'));

    expect(tester.takeException(), isNull);
  });

  testWidgets('workspace lazily loads domains and retains task search', (
    tester,
  ) async {
    final credentials = _MemoryCredentials()..value = session;
    final reads = <String>[];
    final client = panelMockClient((request) async {
      reads.add(request.url.path);
      final dashboard = _dashboardResponse(request);
      if (dashboard != null) return dashboard;
      final taskPage = _taskPageResponse(request, tasks);
      if (taskPage != null) return taskPage;
      if (request.url.path == '/api/status') {
        return utf8Response(jsonEncode(tasks), 200);
      }
      if (request.url.path == '/api/scripts/tree') {
        return utf8Response(
          '{"ok":true,"path":"","parent":null,"items":[],"page":1,"pages":1,"total":0}',
          200,
        );
      }
      fail('Unexpected request: ${request.method} ${request.url}');
    });
    await tester.pumpWidget(
      MaterialApp(
        home: PanelTasksView(
          server: server,
          credentialStore: credentials,
          client: client,
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('2026-11-25 12:00:00'));
    expect(find.text('合集'), findsNothing);
    expect(find.text('fls.example'), findsOneWidget);
    await tester.tap(find.text('管理'));
    await tester.pumpAndSettle();
    expect(find.text('应用配置'), findsOneWidget);
    expect(reads.where((path) => path.startsWith('/api/scripts')), isEmpty);
    await tester.tap(find.text('任务'));
    await pumpUntilFound(tester, find.text('每日签到'));
    await tester.enterText(find.byType(TextField), '未提交搜索');
    final taskReads = reads.where((path) => path == '/api/tasks').length;
    await tester.tap(find.text('脚本'));
    await pumpUntilFound(tester, find.text('目录为空'));
    await pumpUntil(
      tester,
      () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
    );
    expect(find.byTooltip('上传与导入'), findsOneWidget);
    expect(find.byTooltip('从 URL 拉取'), findsOneWidget);
    expect(find.byTooltip('调试记录'), findsOneWidget);
    expect(
      reads.where((path) => path == '/api/online-scripts/catalog'),
      isEmpty,
    );
    await tester.tap(find.text('任务'));
    await tester.pumpAndSettle();
    expect(find.text('未提交搜索'), findsOneWidget);
    expect(reads.where((path) => path == '/api/tasks').length, taskReads);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stores only the verified server session after sign-in', (
    tester,
  ) async {
    final credentials = _MemoryCredentials();
    var statusRequested = false;
    final client = panelMockClient((request) async {
      if (request.url.path == '/api/auth/session') {
        expect(request.headers['x-token'], isNull);
        expect(jsonDecode(request.body), {
          'token': 'correct-token',
          'remember': true,
        });
        return utf8Response(
          '{"ok":true,"authenticated":true,"requires_verification":false,"csrf_token":"csrf-new"}',
          200,
          headers: {'set-cookie': 'fls_native_session=new-session; HttpOnly'},
        );
      }
      final dashboard = _dashboardResponse(request);
      if (dashboard != null) return dashboard;
      final taskPage = _taskPageResponse(request, tasks);
      if (taskPage != null) return taskPage;
      statusRequested = true;
      expect(request.headers['cookie'], 'fls_native_session=new-session');
      expect(request.headers['x-token'], isNull);
      return utf8Response(jsonEncode(tasks), 200);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: PanelTasksView(
          server: server,
          credentialStore: credentials,
          client: client,
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('连接面板'));
    expect(find.text('连接面板'), findsOneWidget);

    await tester.tap(find.text('连接面板'));
    await pumpUntilFound(tester, find.widgetWithText(FilledButton, '连接'));
    await _waitForRouteTransition(tester, find.text('管理员 Token'));
    await tester.enterText(find.byType(TextField), 'correct-token');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '连接'));
    await pumpUntilFound(tester, find.text('已完成'));

    expect(statusRequested, isTrue);
    expect(credentials.value?.cookie, 'fls_native_session=new-session');
    expect(credentials.value?.csrfToken, 'csrf-new');
    expect(credentials.value.toString(), isNot(contains('correct-token')));
    await tester.tap(find.text('任务'));
    await pumpUntilFound(tester, find.text('每日签到'));
    expect(find.text('每日签到'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final secondFactor in [false, true]) {
    testWidgets(
      'cancel ${secondFactor ? 'verification' : 'sign-in'} and reopen without retaining input',
      (tester) async {
        final credentials = _MemoryCredentials();
        final writes = <String>[];
        final client = panelMockClient((request) async {
          writes.add(request.url.path);
          if (request.url.path == '/api/auth/session') {
            return utf8Response(
              '{"ok":true,"authenticated":false,"requires_verification":true,"verification_type":"totp","csrf_token":"csrf-pending"}',
              202,
              headers: {
                'set-cookie': 'fls_native_session=pending-session; HttpOnly',
              },
            );
          }
          if (request.url.path == '/api/auth/logout') {
            return utf8Response('{"ok":true}', 200);
          }
          fail('Unexpected request: ${request.method} ${request.url}');
        });
        await tester.pumpWidget(
          MaterialApp(
            home: PanelTasksView(
              server: server,
              credentialStore: credentials,
              client: client,
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('连接面板'));
        await tester.tap(find.text('连接面板'));
        await pumpUntilFound(tester, find.text('管理员 Token'));
        await _waitForRouteTransition(tester, find.text('管理员 Token'));
        await tester.enterText(find.byType(TextField), 'discarded-token');
        await tester.pump();
        if (secondFactor) {
          await tester.tap(find.widgetWithText(FilledButton, '连接'));
          await pumpUntilFound(tester, find.text('输入身份验证器代码'));
          await _waitForRouteTransition(tester, find.text('TOTP 验证码'));
          await tester.enterText(find.byType(TextField), '123456');
          await tester.pump();
        }
        await tester.tap(find.text('取消'));
        await pumpUntilFound(tester, find.text('连接面板'));
        await tester.pumpAndSettle();
        expect(credentials.value, isNull);
        expect(
          writes,
          secondFactor ? ['/api/auth/session', '/api/auth/logout'] : isEmpty,
        );
        await tester.tap(find.text('连接面板'));
        await pumpUntilFound(tester, find.text('管理员 Token'));
        await _waitForRouteTransition(tester, find.text('管理员 Token'));
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '',
        );
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '连接'))
              .onPressed,
          isNull,
        );
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('native first setup recovers a dropped response through login', (
    tester,
  ) async {
    final credentials = _MemoryCredentials();
    var setupWrites = 0;
    var logins = 0;
    final client = panelMockClient((request) async {
      if (request.url.path == '/api/auth/setup') {
        if (request.method == 'GET') {
          return utf8Response(
            '{"ok":true,"configured":false,"setup_available":true,"csrf_token":"setup-csrf"}',
            200,
            headers: {'set-cookie': 'session=bootstrap; HttpOnly'},
          );
        }
        setupWrites++;
        expect(credentials.value, isNull);
        expect(request.headers['cookie'], 'session=bootstrap');
        expect(request.headers['x-csrf-token'], 'setup-csrf');
        throw http.ClientException('Dropped accepted setup response');
      }
      if (request.url.path == '/api/auth/session') {
        logins++;
        expect(request.headers['cookie'], isNull);
        expect(jsonDecode(request.body)['token'], 'original-token');
        return utf8Response(
          '{"ok":true,"authenticated":true,"requires_verification":false,"csrf_token":"csrf-new"}',
          200,
          headers: {'set-cookie': 'fls_native_session=new-session; HttpOnly'},
        );
      }
      expect(request.headers['cookie'], 'fls_native_session=new-session');
      return _dashboardResponse(request) ??
          _taskPageResponse(request, tasks) ??
          utf8Response(jsonEncode(tasks), 200);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: PanelTasksView(
          server: server,
          credentialStore: credentials,
          client: client,
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('首次设置'));
    await tester.tap(find.text('首次设置'));
    await pumpUntilFound(tester, find.text('保存并登录'));
    await tester.enterText(find.byType(TextFormField).at(0), 'original-token');
    await tester.enterText(find.byType(TextFormField).at(1), 'original-token');
    await tester.tap(find.text('保存并登录'));
    await pumpUntilFound(tester, find.text('使用原 Token 登录核对'));
    expect(credentials.value, isNull);
    await tester.tap(find.text('使用原 Token 登录核对'));
    await pumpUntilFound(tester, find.text('已完成'));
    expect(setupWrites, 1);
    expect(logins, 1);
    expect(credentials.value?.cookie, 'fls_native_session=new-session');
    expect(credentials.value?.csrfToken, 'csrf-new');
    expect(tester.takeException(), isNull);
  });

  testWidgets('requires second factor before saving credentials', (
    tester,
  ) async {
    final credentials = _MemoryCredentials();
    final client = panelMockClient((request) async {
      if (request.url.path.endsWith('/api/auth/session')) {
        return utf8Response(
          '{"ok":true,"authenticated":false,"requires_verification":true,"verification_type":"totp","csrf_token":"csrf-pending"}',
          202,
          headers: {
            'set-cookie': 'fls_native_session=pending-session; HttpOnly',
          },
        );
      }
      if (request.url.path.endsWith('/api/auth/verify')) {
        expect(request.headers['cookie'], 'fls_native_session=pending-session');
        expect(request.headers['x-csrf-token'], 'csrf-pending');
        expect(jsonDecode(request.body), {'code': '123456'});
        return utf8Response(
          '{"ok":true,"authenticated":true,"csrf_token":"csrf-verified"}',
          200,
        );
      }
      final dashboard = _dashboardResponse(request);
      if (dashboard != null) return dashboard;
      final taskPage = _taskPageResponse(request, tasks);
      if (taskPage != null) return taskPage;
      expect(request.url.path, '/api/status');
      return utf8Response(jsonEncode(tasks), 200);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: PanelTasksView(
          server: server,
          credentialStore: credentials,
          client: client,
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('连接面板'));
    await tester.tap(find.text('连接面板'));
    await pumpUntilFound(tester, find.widgetWithText(FilledButton, '连接'));
    await _waitForRouteTransition(tester, find.text('管理员 Token'));
    await tester.enterText(find.byType(TextField), 'correct-token');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '连接'));
    await pumpUntilFound(tester, find.text('输入身份验证器代码'));
    await _waitForRouteTransition(tester, find.text('TOTP 验证码'));

    expect(find.text('输入身份验证器代码'), findsOneWidget);
    expect(credentials.value, isNull);
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '验证'));
    await pumpUntilFound(tester, find.text('已完成'));

    expect(credentials.value?.cookie, 'fls_native_session=pending-session');
    expect(credentials.value?.csrfToken, 'csrf-verified');
    await tester.tap(find.text('任务'));
    await pumpUntilFound(tester, find.text('每日签到'));
    expect(find.text('每日签到'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('confirms task runs with a session and refreshes server state', (
    tester,
  ) async {
    final credentials = _MemoryCredentials()..value = session;
    var postCount = 0;
    final client = panelMockClient((request) async {
      expect(request.headers['cookie'], session.cookie);
      final dashboard = _dashboardResponse(request);
      if (dashboard != null) return dashboard;
      final taskPage = _taskPageResponse(request, tasks);
      if (taskPage != null) return taskPage;
      if (request.method == 'POST') {
        postCount++;
        expect(request.url.path, '/api/task/bulk-action');
        expect(request.headers['x-csrf-token'], session.csrfToken);
        expect(request.headers['x-token'], isNull);
        expect(jsonDecode(request.body), {
          'action': 'run',
          'task_ids': ['daily'],
          'request_id': isA<String>(),
        });
        return utf8Response(
          '{"ok":true,"action":"run","msg":"已提交","completed_ids":["daily"],"retry_ids":[],"unknown_ids":[]}',
          200,
        );
      }
      return utf8Response(jsonEncode(tasks), 200);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: PanelTasksView(
          server: server,
          credentialStore: credentials,
          client: client,
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('2026-11-25 12:00:00'));
    await tester.tap(find.text('任务'));
    await pumpUntilFound(tester, find.text('每日签到'));
    await tester.tap(find.byTooltip('任务操作').first);
    await pumpUntilFound(tester, find.text('立即运行'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('立即运行'));
    await pumpUntilFound(tester, find.text('立即运行'));
    await tester.tap(find.text('立即运行').last);
    await pumpUntil(tester, () => postCount == 1);

    expect(postCount, 1);
    expect(find.text('每日签到'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'queries uncertain bulk actions with the original request id without replay',
    (tester) async {
      final credentials = _MemoryCredentials()..value = session;
      final requestBodies = <Map<String, dynamic>>[];
      var queries = 0;
      final client = panelMockClient((request) async {
        final dashboard = _dashboardResponse(request);
        if (dashboard != null) return dashboard;
        final taskPage = _taskPageResponse(request, tasks);
        if (taskPage != null) return taskPage;
        if (request.url.path == '/api/status') {
          return utf8Response(jsonEncode(tasks), 200);
        }
        if (request.url.path.startsWith('/api/task/requests/')) {
          queries++;
          expect(
            request.url.path,
            '/api/task/requests/${requestBodies.single['request_id']}',
          );
          expect(request.headers['x-fls-installation'], '1' * 32);
          return utf8Response(
            jsonEncode({
              'ok': true,
              'receipt': {
                'kind': 'task',
                'request_id': requestBodies.single['request_id'],
                'action': 'disable',
                'state': 'recorded',
                'saved': true,
                'results': [
                  {'target_id': 'daily', 'status': 'succeeded'},
                ],
              },
            }),
            200,
          );
        }
        if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          requestBodies.add(body);
          if (requestBodies.length == 1) {
            throw http.ClientException('connection lost after submission');
          }
          return utf8Response(
            '{"ok":true,"action":"disable","msg":"已停用 2 个任务","completed_ids":["daily","watcher"],"retry_ids":[],"unknown_ids":[]}',
            200,
          );
        }
        fail('Unexpected request: ${request.method} ${request.url}');
      });

      await tester.pumpWidget(
        MaterialApp(
          home: PanelTasksView(
            server: server,
            credentialStore: credentials,
            client: client,
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('2026-11-25 12:00:00'));
      await tester.tap(find.text('任务'));
      await pumpUntilFound(tester, find.text('每日签到'));
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('批量操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('停用').last);
      await pumpUntil(tester, () => requestBodies.length == 1);
      await pumpUntilFound(tester, find.text('查询原请求'));

      await tester.tap(find.text('查询原请求'));
      await pumpUntilFound(tester, find.text('待核对'));
      await tester.tap(find.byTooltip('查询原请求'));
      await pumpUntilFound(tester, find.text('已读取最终回执'));

      expect(requestBodies[0]['action'], 'disable');
      expect(requestBodies[0]['task_ids'], ['daily', 'watcher']);
      expect(requestBodies, hasLength(1));
      expect(queries, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('opens native task details from the task list', (tester) async {
    final credentials = _MemoryCredentials()..value = session;
    final client = MockClient((request) async {
      final dashboard = _dashboardResponse(request);
      if (dashboard != null) return dashboard;
      if (request.url.path == '/api/status') {
        return utf8Response(jsonEncode(tasks), 200);
      }
      final taskPage = _taskPageResponse(request, tasks);
      if (taskPage != null) return taskPage;
      if (request.url.path == '/api/task/daily') {
        return utf8Response(
          jsonEncode({
            'ok': true,
            'task': {
              'id': 'daily',
              'name': '每日签到',
              'command': 'python /scripts/daily.py',
              'enabled': true,
              'env': {},
              'notify': {'mode': 'default', 'ids': []},
              'random_delay': {'mode': 'none', 'seconds': 0},
              'retry': {'attempts': 0, 'interval_seconds': 60},
            },
            'runtime': {'running': false, 'status': 'stopped'},
            'history': [],
          }),
          200,
        );
      }
      if (request.url.path == '/api/task/daily/log') {
        return utf8Response(
          '{"ok":true,"task_id":"daily","running":false,"lines":200,"log":"task log"}',
          200,
        );
      }
      return utf8Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: PanelTasksView(
          server: server,
          credentialStore: credentials,
          client: client,
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('2026-11-25 12:00:00'));
    await tester.tap(find.text('任务'));
    await pumpUntilFound(tester, find.text('每日签到'));
    await tester.tap(find.text('每日签到'));
    await pumpUntilFound(tester, find.text('python /scripts/daily.py'));
    await tester.scrollUntilVisible(
      find.text('暂无运行记录'),
      240,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );

    expect(find.text('python /scripts/daily.py'), findsOneWidget);
    expect(find.text('暂无运行记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens the native history and system log section', (
    tester,
  ) async {
    final credentials = _MemoryCredentials()..value = session;
    final client = MockClient((request) async {
      final dashboard = _dashboardResponse(request);
      if (dashboard != null) return dashboard;
      if (request.url.path == '/api/status') {
        return utf8Response(jsonEncode(tasks), 200);
      }
      final taskPage = _taskPageResponse(request, tasks);
      if (taskPage != null) return taskPage;
      if (request.url.path == '/api/history') {
        return utf8Response(
          '{"ok":true,"items":[{"id":"h1","task_id":"daily","task_name":"每日签到","command":"python daily.py","status":"success","start_at":"today","duration_seconds":2,"message":"ok"}],"page":1,"pages":1,"total":1}',
          200,
        );
      }
      if (request.url.path == '/api/logs') {
        return utf8Response(
          '{"ok":true,"items":[],"page":1,"pages":1,"total":0}',
          200,
        );
      }
      return utf8Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: PanelTasksView(
          server: server,
          credentialStore: credentials,
          client: client,
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('2026-11-25 12:00:00'));
    await tester.tap(find.text('记录'));
    await pumpUntilFound(tester, find.text('每日签到'));

    expect(find.text('运行历史'), findsOneWidget);
    expect(find.text('1 条记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

http.Response? _taskPageResponse(
  http.Request request,
  List<Map<String, Object>> tasks,
) {
  if (request.url.path != '/api/tasks') return null;
  final status = request.url.queryParameters['status'] ?? 'all';
  final filtered = tasks
      .where((task) {
        if (status == 'running' && task['running'] != true) return false;
        if (status == 'enabled' && task['enabled'] != true) return false;
        if (status == 'disabled' && task['enabled'] == true) return false;
        final query = request.url.queryParameters['q']?.toLowerCase() ?? '';
        if (query.isNotEmpty &&
            !'${task['name']} ${task['command']}'.toLowerCase().contains(
              query,
            )) {
          return false;
        }
        return true;
      })
      .toList(growable: false);
  return utf8Response(
    jsonEncode({
      'ok': true,
      'items': filtered,
      'page': 1,
      'pages': 1,
      'total': filtered.length,
    }),
    200,
  );
}

Future<void> _waitForRouteTransition(WidgetTester tester, Finder finder) =>
    pumpUntil(tester, () {
      final element = finder.evaluate().singleOrNull;
      if (element == null) return false;
      final route = ModalRoute.of(element);
      return route?.isCurrent == true &&
          route?.animation?.status == AnimationStatus.completed;
    });

http.Response? _dashboardResponse(http.Request request) {
  switch (request.url.path) {
    case '/api/about/native/installation':
      return utf8Response(
        jsonEncode({
          'ok': true,
          'installation': {'status': 'ready', 'installation_id': '1' * 32},
        }),
        200,
      );
    case '/api/dashboard/runtime':
      return utf8Response(
        jsonEncode({
          'ok': true,
          'current_time': '2026-11-25 12:00:00',
          'timezone': 'UTC+8',
          'panel_uptime': '1 小时',
          'system_cpu_percent': '12.0%',
          'panel_cpu_current': '1.0%',
          'panel_cpu_peak': '5.0%',
        }),
        200,
      );
    case '/api/scheduler/status':
      return utf8Response(
        '{"ok":true,"status":"succeeded","status_label":"已完成","task_count":2,"scheduled_count":1,"error":""}',
        200,
      );
    case '/api/scheduler/jobs':
      return utf8Response(
        '{"ok":true,"jobs":[{"id":"daily","next_run_time":"2026-11-26 08:00:00","trigger":"cron[hour=8]"}]}',
        200,
      );
  }
  return null;
}

class _MemoryCredentials implements PanelCredentialStore {
  PanelSessionCredentials? value;

  @override
  Future<void> delete(String panelUrl) async => value = null;

  @override
  Future<PanelSessionCredentials?> read(String panelUrl) async => value;

  @override
  Future<void> write(
    String panelUrl,
    PanelSessionCredentials credentials,
  ) async => value = credentials;
}
