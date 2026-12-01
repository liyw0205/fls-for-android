import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_control_view.dart';
import 'package:fls_for_android/models/panel_control.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_control_manager.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationResponse;
import 'panel_maintenance_test.dart' show maintenanceInfo;
import 'panel_test_http.dart';

Map<String, dynamic> controlInfo({String boot = 'b', bool supported = true}) {
  final info = maintenanceInfo();
  info['instance'] = {
    'status': 'managed',
    'instance_id': 'c' * 32,
    'boot_id': boot * 32,
    'started_at': '2026-11-29T01:00:00+00:00',
  };
  info['capabilities']['panel_control'] = supported;
  return info;
}

Map<String, dynamic> controlReceipt(
  String id, {
  String action = 'restart',
  String phase = 'accepted',
  String status = 'accepted',
  String boot = 'b',
  bool active = false,
}) => {
  'ok': true,
  'operation': {
    'request_id': id,
    'action': action,
    'expected_instance_id': 'c' * 32,
    'expected_boot_id': boot * 32,
    'phase': phase,
    'status': status,
    'dispatcher_active': active,
    'created_at': 100,
    'updated_at': 100,
    'error_code': '',
    'message': '',
    'observed_boot_id': status == 'restart_observed' ? 'd' * 32 : null,
  },
};

PanelApiClient controlApi(
  Future<http.Response> Function(http.Request) handler, {
  String url = 'https://panel.example/prefix',
}) => PanelApiClient(
  baseUrl: url,
  credentials: const PanelSessionCredentials(
    cookie: 'fls_native_session=control',
    csrfToken: 'control-csrf',
  ),
  actionStore: const SharedPanelActionStore(),
  client: panelMockClient((request) async {
    if (request.url.path.endsWith('/installation')) {
      return installationResponse();
    }
    return handler(request);
  }),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'control DTO rejects fabricated restart and incompatible action evidence',
    () {
      final id = 'a' * 32;
      expect(
        PanelControlResult.fromJson(controlReceipt(id)['operation']).label,
        '已受理',
      );
      final valid = controlReceipt(
        id,
        phase: 'start_returned',
        status: 'restart_observed',
      );
      expect(
        PanelControlResult.fromJson(valid['operation']).observedBootId,
        'd' * 32,
      );
      final cases = <void Function(Map<String, dynamic>)>[
        (row) => row['request_id'] = '../invalid',
        (row) => row['expected_boot_id'] = true,
        (row) => row['phase'] = 'completed',
        (row) => row['action'] = 'kill',
        (row) => row['observed_boot_id'] = 'b' * 32,
        (row) => row['observed_boot_id'] = null,
        (row) => row['phase'] = 'armed',
        (row) => row['action'] = 'stop',
        (row) => row['updated_at'] = 99,
        (row) => row['created_at'] = true,
        (row) => row['message'] = 'x' * 257,
        (row) => row['dispatcher_active'] = 'yes',
      ];
      for (final mutate in cases) {
        final row = Map<String, dynamic>.from(valid['operation'] as Map);
        mutate(row);
        expect(() => PanelControlResult.fromJson(row), throwsFormatException);
      }
      expect(
        PanelControlResult.fromJson(
          controlReceipt(
            id,
            action: 'stop',
            phase: 'owner_released',
            status: 'dispatched',
          )['operation'],
        ).label,
        '已派发，等待核对',
      );
    },
  );

  test(
    'lost POST keeps original ID, cannot be submitted again and recovers by GET',
    () async {
      var posts = 0, queries = 0;
      late String id;
      final api = controlApi((request) async {
        expect(request.headers['cookie'], 'fls_native_session=control');
        if (request.url.path.endsWith('/info')) {
          return utf8Response(jsonEncode(controlInfo()), 200);
        }
        if (request.method == 'POST') {
          posts++;
          expect(request.headers['x-csrf-token'], 'control-csrf');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body, {
            'request_id': id,
            'action': 'restart',
            'expected_instance_id': 'c' * 32,
            'expected_boot_id': 'b' * 32,
            'confirm': true,
          });
          return utf8Response('{"ok":false,"msg":"response lost"}', 503);
        }
        queries++;
        expect(
          request.url.path,
          '/prefix/api/about/native/control-requests/$id',
        );
        return utf8Response(
          jsonEncode(
            controlReceipt(
              id,
              phase: 'armed',
              status: 'dispatched',
              active: true,
            ),
          ),
          200,
        );
      });
      addTearDown(api.close);
      final manager = PanelControlManager(api);
      await manager.fetchInfo();
      final operation = manager.prepare('restart');
      id = operation.requestId;
      await expectLater(
        manager.submit(operation),
        throwsA(isA<PanelApiException>()),
      );
      expect(operation.submitted, isTrue);
      await expectLater(manager.submit(operation), throwsStateError);
      await manager.fetchInfo();
      expect(() => manager.prepare('stop'), throwsStateError);
      expect((await manager.query(id)).status, 'dispatched');
      expect(operation.result!.dispatcherActive, isTrue);
      expect(posts, 1);
      expect(queries, 1);
    },
  );

  test(
    'old info and receipt responses cannot restore invalidated authority or recovery',
    () async {
      final info = Completer<http.Response>();
      final receipt = Completer<http.Response>();
      var infoReads = 0;
      final api = controlApi((request) async {
        if (request.url.path.endsWith('/info')) {
          return ++infoReads == 1
              ? info.future
              : utf8Response(jsonEncode(controlInfo()), 200);
        }
        return receipt.future;
      });
      addTearDown(api.close);
      final manager = PanelControlManager(api);
      final oldInfo = manager.fetchInfo();
      manager.invalidate();
      info.complete(utf8Response(jsonEncode(controlInfo()), 200));
      await oldInfo;
      expect(() => manager.prepare('restart'), throwsStateError);
      await manager.fetchInfo();
      final operation = manager.prepare('restart');
      final pending = manager.query(operation.requestId);
      manager.invalidate();
      receipt.complete(
        utf8Response(jsonEncode(controlReceipt(operation.requestId)), 200),
      );
      await pending;
      expect(operation.result, isNull);
    },
  );

  test(
    'manual original ID joins panel recovery and mismatched evidence is rejected',
    () async {
      var mismatch = false;
      final id = 'a' * 32;
      final api = controlApi((request) async {
        if (request.url.path.endsWith('/info')) {
          return utf8Response(jsonEncode(controlInfo()), 200);
        }
        return utf8Response(
          jsonEncode(controlReceipt(id, action: mismatch ? 'stop' : 'restart')),
          200,
        );
      });
      addTearDown(api.close);
      final recovery = PanelControlRecovery(api.panelId);
      final manager = PanelControlManager(api, recovery: recovery);
      await manager.query(id);
      expect(recovery.operations.single.submitted, isTrue);
      await manager.fetchInfo();
      expect(() => manager.prepare('stop'), throwsStateError);
      mismatch = true;
      await expectLater(manager.query(id), throwsA(isA<PanelApiException>()));
      expect(recovery.operations.single.result!.action, 'restart');
      final other = controlApi(
        (_) async => utf8Response('{}', 500),
        url: 'https://other.example',
      );
      addTearDown(other.close);
      expect(
        () => PanelControlManager(other, recovery: recovery),
        throwsArgumentError,
      );
    },
  );

  test(
    'unsupported deployments never prepare control and a newer boot must be reread',
    () async {
      var supported = false;
      var boot = 'b';
      final api = controlApi(
        (_) async => utf8Response(
          jsonEncode(controlInfo(boot: boot, supported: supported)),
          200,
        ),
      );
      addTearDown(api.close);
      final manager = PanelControlManager(api);
      await manager.fetchInfo();
      expect(() => manager.prepare('restart'), throwsStateError);
      supported = true;
      await manager.fetchInfo();
      final operation = manager.prepare('restart');
      boot = 'd';
      await manager.fetchInfo();
      await expectLater(manager.submit(operation), throwsStateError);
      expect(operation.submitted, isFalse);
    },
  );

  testWidgets(
    'confirmation shows target and cancellation sends no control POST',
    (tester) async {
      var posts = 0;
      final api = controlApi((request) async {
        if (request.method == 'POST') posts++;
        return utf8Response(jsonEncode(controlInfo()), 200);
      });
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelControlView(
            manager: PanelControlManager(api),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('重启面板'));
      await tester.tap(find.text('重启面板'));
      await tester.pumpAndSettle();
      expect(find.text('重启此面板？'), findsOneWidget);
      expect(find.text(api.panelId), findsWidgets);
      expect(find.text('c' * 32), findsWidgets);
      expect(find.text('b' * 32), findsWidgets);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(posts, 0);
    },
  );

  testWidgets(
    'lost control response retains the ID and recovery never repeats POST',
    (tester) async {
      var posts = 0, queries = 0;
      late String id;
      final api = controlApi((request) async {
        if (request.url.path.endsWith('/info')) {
          return utf8Response(jsonEncode(controlInfo()), 200);
        }
        if (request.method == 'POST') {
          posts++;
          id = (jsonDecode(request.body) as Map)['request_id'] as String;
          return utf8Response('{"ok":false,"msg":"结果未确认，请查询原请求"}', 503);
        }
        queries++;
        return utf8Response(
          jsonEncode(
            controlReceipt(
              id,
              phase: 'start_returned',
              status: 'restart_observed',
            ),
          ),
          200,
        );
      });
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelControlView(
            manager: PanelControlManager(api),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('重启面板'));
      await tester.tap(find.text('重启面板'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认重启'));
      await pumpUntilFound(tester, find.text('重启 · 结果未确认'));
      expect(find.text(id), findsOneWidget);
      expect(posts, 1);
      await pumpUntil(
        tester,
        () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
      );
      await tester.tap(find.text('重启 · 结果未确认'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('核对此控制请求'));
      await tester.pump();
      final check = find.byTooltip('核对此控制请求').hitTestable();
      expect(check, findsOneWidget);
      expect(queries, 0);
      await tester.tap(check);
      await tester.pump();
      expect(
        queries,
        1,
        reason: 'the explicit click must query before polling',
      );
      await pumpUntilFound(tester, find.text('重启 · 已观察到面板新启动'));
      expect(posts, 1);
      expect(queries, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final state in [AppLifecycleState.inactive, AppLifecycleState.paused]) {
    testWidgets(
      '${state.name} revokes confirmation and only a fresh read reenables commands',
      (tester) async {
        var posts = 0, reads = 0;
        final api = controlApi((request) async {
          if (request.method == 'POST') posts++;
          reads++;
          return utf8Response(jsonEncode(controlInfo()), 200);
        });
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelControlView(
              manager: PanelControlManager(api),
              onUnauthorized: (_) async {},
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('停止面板'));
        await tester.tap(find.text('停止面板'));
        await tester.pumpAndSettle();
        final route = ModalRoute.of(tester.element(find.byType(AlertDialog)))!;
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pumpAndSettle();
        expect(route.isActive, isFalse);
        if (state == AppLifecycleState.inactive) {
          expect(find.text('确认停止'), findsNothing);
          expect(find.text('b' * 32), findsNothing);
        } else {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
        }
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await pumpUntilFound(tester, find.text('停止面板'));
        expect(find.byType(AlertDialog), findsNothing);
        expect(posts, 0);
        expect(reads, 2);
      },
    );
  }

  testWidgets(
    'selected panel replacement revokes an open control confirmation',
    (tester) async {
      var posts = 0;
      final api = controlApi((request) async {
        if (request.method == 'POST') posts++;
        return utf8Response(jsonEncode(controlInfo()), 200);
      });
      final next = controlApi(
        (_) async => utf8Response(jsonEncode(controlInfo(boot: 'e')), 200),
        url: 'https://next.example',
      );
      addTearDown(api.close);
      addTearDown(next.close);
      Widget view(PanelControlManager manager) => MaterialApp(
        home: PanelControlView(
          key: const ValueKey('control'),
          manager: manager,
          onUnauthorized: (_) async {},
        ),
      );
      await tester.pumpWidget(view(PanelControlManager(api)));
      await pumpUntilFound(tester, find.text('重启面板'));
      await tester.tap(find.text('重启面板'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.pumpWidget(view(PanelControlManager(next)));
      await pumpUntilFound(tester, find.text('e' * 32));
      expect(find.byType(AlertDialog), findsNothing);
      expect(posts, 0);
    },
  );

  testWidgets(
    'current 401 removes control authority and hides records until reconnect',
    (tester) async {
      var expired = 0;
      final api = controlApi((request) async {
        if (request.url.path.endsWith('/info')) {
          return utf8Response(jsonEncode(controlInfo()), 200);
        }
        return utf8Response('{"ok":false,"msg":"expired"}', 401);
      });
      addTearDown(api.close);
      final manager = PanelControlManager(api);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelControlView(
            manager: manager,
            onUnauthorized: (_) async {
              expired++;
            },
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('重启面板'));
      await tester.tap(find.text('重启面板'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认重启'));
      await pumpUntilFound(tester, find.text('面板会话已过期，请重新连接'));
      expect(expired, 1);
      expect(find.text('重启面板'), findsNothing);
      expect(find.text('控制记录'), findsNothing);
      expect(manager.recovery.operations.single.submitted, isTrue);
      expect(() => manager.prepare('stop'), throwsStateError);
    },
  );

  testWidgets(
    'old panel response and 401 cannot replace the selected panel or expire it',
    (tester) async {
      final old = Completer<http.Response>();
      final api = controlApi((_) => old.future);
      final next = controlApi(
        (_) async => utf8Response(jsonEncode(controlInfo(boot: 'e')), 200),
        url: 'https://next.example',
      );
      addTearDown(api.close);
      addTearDown(next.close);
      var expired = 0;
      Widget view(PanelControlManager manager) => MaterialApp(
        home: PanelControlView(
          key: const ValueKey('control'),
          manager: manager,
          onUnauthorized: (_) async {
            expired++;
          },
        ),
      );
      await tester.pumpWidget(view(PanelControlManager(api)));
      await tester.pumpWidget(view(PanelControlManager(next)));
      await pumpUntilFound(tester, find.text('e' * 32));
      old.complete(utf8Response('{"ok":false}', 401));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(expired, 0);
      expect(find.text('e' * 32), findsOneWidget);
      expect(find.text(api.panelId), findsNothing);
    },
  );

  testWidgets(
    'unsupported control fits narrow large-text layout without exposing commands',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = controlApi(
        (_) async =>
            utf8Response(jsonEncode(controlInfo(supported: false)), 200),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: PanelControlView(
            manager: PanelControlManager(api),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('本次启动'));
      await tester.scrollUntilVisible(
        find.text('当前部署不支持原生面板控制'),
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pump();
      expect(find.text('当前部署不支持原生面板控制'), findsOneWidget);
      expect(find.text('重启面板'), findsNothing);
      expect(find.text('停止面板'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
