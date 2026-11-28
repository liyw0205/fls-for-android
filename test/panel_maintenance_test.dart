import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_maintenance_view.dart';
import 'package:fls_for_android/models/panel_maintenance.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_maintenance_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_test_http.dart';

Map<String, dynamic> maintenanceInfo({String subject = 'Service commit'}) => {
  'ok': true,
  'api_version': 1,
  'runtime': {
    'worker_id': 'a' * 32,
    'started_at': '2026-11-28T10:00:00+00:00',
    'python_version': '3.12.0',
    'startup_version': '20261128.33',
    'startup_version_code': 188,
  },
  'source': {
    'status': 'ready',
    'message': '',
    'current': {
      'sha': 'b' * 40,
      'date': '2026-11-28T11:00:00+00:00',
      'subject': subject,
    },
    'commits': [
      {
        'sha': 'b' * 40,
        'date': '2026-11-28T11:00:00+00:00',
        'subject': subject,
      },
    ],
    'history_limit': 10,
  },
  'capabilities': {
    'source_info': true,
    'source_history': true,
    'source_refresh': false,
    'source_update': false,
    'panel_control': false,
    'virtual_time': false,
  },
};

void main() {
  test(
    'instance identity distinguishes managed startup from worker metadata',
    () {
      final payload = maintenanceInfo();
      expect(
        PanelMaintenanceInfo.fromJson(payload).instance.status,
        'unsupported',
      );
      payload['instance'] = {
        'status': 'managed',
        'instance_id': 'c' * 32,
        'boot_id': 'd' * 32,
        'started_at': '2026-11-29T01:00:00+00:00',
      };
      final identity = PanelMaintenanceInfo.fromJson(payload).instance;
      expect(identity.managed, isTrue);
      expect(identity.instanceId, 'c' * 32);
      expect(identity.bootId, 'd' * 32);
      final cases = <void Function(Map<String, dynamic>)>[
        (row) => row['status'] = 'restarted',
        (row) => row['instance_id'] = '../instance',
        (row) => row['boot_id'] = 'a' * 31,
        (row) => row['started_at'] = '2026-11-29T01:00:00',
        (row) => row['status'] = 'unavailable',
        (row) => row.remove('boot_id'),
        (row) => row['extra'] = 'unrecognized',
      ];
      for (final mutate in cases) {
        final row = Map<String, dynamic>.from(payload['instance'] as Map);
        mutate(row);
        expect(
          () => PanelInstanceIdentity.fromJson(row),
          throwsFormatException,
        );
      }
      for (final status in ['unmanaged', 'unavailable']) {
        expect(
          PanelInstanceIdentity.fromJson({
            'status': status,
            'instance_id': null,
            'boot_id': null,
            'started_at': null,
          }).managed,
          isFalse,
        );
      }
    },
  );

  const session = PanelSessionCredentials(
    cookie: 'fls_native_session=maintenance',
    csrfToken: 'maintenance-csrf',
  );

  PanelApiClient api(Future<http.Response> Function(http.Request) handler) =>
      PanelApiClient(
        baseUrl: 'https://panel.example/prefix',
        credentials: session,
        client: panelMockClient(handler),
      );

  testWidgets('renders actual boot identity separately from worker time', (
    tester,
  ) async {
    final payload = maintenanceInfo();
    payload['instance'] = {
      'status': 'managed',
      'instance_id': 'c' * 32,
      'boot_id': 'd' * 32,
      'started_at': '2026-11-29T01:00:00+00:00',
    };
    final client = api((request) async {
      expect(request.method, 'GET');
      return utf8Response(jsonEncode(payload), 200);
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: PanelMaintenanceView(
          manager: PanelMaintenanceManager(client),
          onUnauthorized: (_) async {},
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('面板启动时间'));
    expect(find.text('服务进程创建时间'), findsOneWidget);
    expect(find.text('c' * 32), findsOneWidget);
    expect(find.text('d' * 32), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
    'reads maintenance through authenticated GET and validates every bound',
    () async {
      final client = api((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/prefix/api/about/native/info');
        expect(request.headers['cookie'], session.cookie);
        expect(request.headers['x-token'], isNull);
        return utf8Response(jsonEncode(maintenanceInfo()), 200);
      });
      addTearDown(client.close);
      final info = await PanelMaintenanceManager(client).fetchInfo();
      expect(info.startupVersion, '20261128.33');
      expect(info.current!.shortSha, 'b' * 12);
      expect(info.commits, hasLength(1));
      final cases = <void Function(Map<String, dynamic>)>[
        (data) => data['api_version'] = 2,
        (data) => data['runtime']['worker_id'] = '../worker',
        (data) => data['runtime']['startup_version_code'] = true,
        (data) => data['runtime']['startup_version'] = '',
        (data) => data['runtime']['started_at'] = '2026-11-28T10:00:00',
        (data) => data['source']['current']['sha'] = 'HEAD',
        (data) => data['source']['current']['subject'] = 'x' * 257,
        (data) => data['source']['current']['subject'] = 'hidden\ntext',
        (data) => data['source']['history_limit'] = 100,
        (data) => data['source']['commits'] = List.filled(
          11,
          data['source']['current'],
        ),
        (data) => data['source']['commits'] = List.filled(
          2,
          data['source']['current'],
        ),
        (data) => data['source']['current'] = null,
        (data) => data['source']['status'] = 'guessed-status',
        (data) => data['source']['status'] = 'unavailable',
        (data) => data['capabilities']['source_update'] = 'yes',
      ];
      for (final mutate in cases) {
        final data =
            jsonDecode(jsonEncode(maintenanceInfo())) as Map<String, dynamic>;
        mutate(data);
        expect(
          () => PanelMaintenanceInfo.fromJson(data),
          throwsFormatException,
        );
      }
    },
  );

  testWidgets(
    'shows native metadata and clears previous success on reload failure',
    (tester) async {
      var reads = 0;
      final client = api((request) async {
        expect(request.method, 'GET');
        reads++;
        return reads == 1
            ? utf8Response(jsonEncode(maintenanceInfo()), 200)
            : utf8Response(jsonEncode({'ok': false, 'msg': '服务端暂不可用'}), 503);
      });
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelMaintenanceView(
            manager: PanelMaintenanceManager(client),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('20261128.33 (188)'));
      expect(find.text('当前源码'), findsOneWidget);
      expect(find.text('Service commit'), findsWidgets);
      await tester.tap(find.byTooltip('重新读取服务端信息'));
      await pumpUntilFound(tester, find.text('服务端暂不可用'));
      expect(find.text('20261128.33 (188)'), findsNothing);
      expect(find.text('Service commit'), findsNothing);
      expect(reads, 2);
    },
  );

  testWidgets(
    'old backend is explicit and never launches a Web or update request',
    (tester) async {
      var reads = 0;
      final client = api((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/prefix/api/about/native/info');
        reads++;
        return utf8Response('{}', 404);
      });
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelMaintenanceView(
            manager: PanelMaintenanceManager(client),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('当前面板尚不支持服务端维护，请升级 FLS 后重试'));
      expect(reads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('missing Git shows deployed runtime and an empty local history', (
    tester,
  ) async {
    final data = maintenanceInfo();
    data['source'] = {
      'status': 'git_missing',
      'message': '服务端未安装 Git',
      'current': null,
      'commits': [],
      'history_limit': 10,
    };
    final client = api((_) async => utf8Response(jsonEncode(data), 200));
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: PanelMaintenanceView(
          manager: PanelMaintenanceManager(client),
          onUnauthorized: (_) async {},
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('服务端未安装 Git'));
    expect(find.text('20261128.33 (188)'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('暂无本地更新记录'), 200);
    expect(find.text('暂无本地更新记录'), findsOneWidget);
  });

  testWidgets(
    'background removes expanded content and rejects a pending old response',
    (tester) async {
      var reads = 0;
      final pending = Completer<http.Response>();
      final client = api((_) async {
        reads++;
        if (reads == 2) return pending.future;
        return utf8Response(
          jsonEncode(
            maintenanceInfo(
              subject: reads == 1 ? 'Old source' : 'Fresh source',
            ),
          ),
          200,
        );
      });
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelMaintenanceView(
            manager: PanelMaintenanceManager(client),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('Old source'));
      await tester.tap(find.text('Old source').first);
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsOneWidget);
      await tester.tap(find.byTooltip('重新读取服务端信息'));
      await pumpUntil(tester, () => reads == 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(find.byType(SelectableText), findsNothing);
      pending.complete(
        utf8Response(
          jsonEncode(maintenanceInfo(subject: 'Stale response')),
          200,
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      expect(find.text('Stale response'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpUntilFound(tester, find.text('Fresh source'));
      expect(reads, 3);
    },
  );

  testWidgets('new panel ignores old panel unauthorized response', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final first = api((_) => pending.future);
    final second = api(
      (_) async => utf8Response(jsonEncode(maintenanceInfo()), 200),
    );
    addTearDown(first.close);
    addTearDown(second.close);
    var expired = 0;
    Widget page(PanelApiClient client) => MaterialApp(
      home: PanelMaintenanceView(
        key: const ValueKey('maintenance'),
        manager: PanelMaintenanceManager(client),
        onUnauthorized: (_) async {
          expired++;
        },
      ),
    );
    await tester.pumpWidget(page(first));
    await tester.pumpWidget(page(second));
    await pumpUntilFound(tester, find.text('20261128.33 (188)'));
    pending.complete(
      utf8Response(jsonEncode({'ok': false, 'msg': 'old expired'}), 401),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(expired, 0);
    expect(find.text('20261128.33 (188)'), findsOneWidget);
  });

  testWidgets('current unauthorized response expires session once', (
    tester,
  ) async {
    var expired = 0;
    final client = api(
      (_) async =>
          utf8Response(jsonEncode({'ok': false, 'msg': 'expired'}), 401),
    );
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: PanelMaintenanceView(
          manager: PanelMaintenanceManager(client),
          onUnauthorized: (_) async {
            expired++;
          },
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('面板会话已过期，请重新连接'));
    expect(expired, 1);
  });

  testWidgets('narrow large text remains scrollable with complete hashes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = api(
      (_) async => utf8Response(
        jsonEncode(maintenanceInfo(subject: '较长的源码更新记录 ' * 12)),
        200,
      ),
    );
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: PanelMaintenanceView(
          manager: PanelMaintenanceManager(client),
          onUnauthorized: (_) async {},
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('20261128.33 (188)'));
    final arrow = find.descendant(
      of: find.byKey(const ValueKey('maintenance-current-source')),
      matching: find.byIcon(Icons.expand_more),
    );
    await tester.scrollUntilVisible(
      arrow.hitTestable(),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(arrow.hitTestable(), findsOneWidget);
    final title = find.descendant(
      of: find.byKey(const ValueKey('maintenance-current-source')),
      matching: find.text('较长的源码更新记录 ' * 12),
    );
    expect(tester.widget<Text>(title).maxLines, 2);
    await tester.tap(arrow.hitTestable());
    await tester.pumpAndSettle();
    final hash = find.descendant(
      of: find.byKey(const ValueKey('maintenance-current-source')),
      matching: find.byType(SelectableText),
    );
    await tester.scrollUntilVisible(
      hash,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.widget<SelectableText>(hash).data, 'b' * 40);
    expect(
      tester.widgetList<Text>(title).any((text) => text.maxLines == null),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}
