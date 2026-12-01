import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_maintenance_view.dart';
import 'package:fls_for_android/features/panel_time_view.dart';
import 'package:fls_for_android/models/panel_time.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_maintenance_manager.dart';
import 'package:fls_for_android/services/panel_time_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_control_test.dart' show controlApi;
import 'panel_maintenance_test.dart' show maintenanceInfo;
import 'panel_test_http.dart';

Map<String, dynamic> timeInfo({bool supported = true}) {
  final value = maintenanceInfo();
  value['capabilities']['virtual_time'] = supported;
  return value;
}

Map<String, dynamic> timeSnapshot({
  String revision = 'a',
  int offset = 0,
  int delta = 60,
}) {
  final instant = DateTime.utc(2026, 11, 29, 12);
  final wall = instant.add(Duration(seconds: delta, hours: offset));
  return {
    'ok': true,
    'system_utc': instant.toIso8601String(),
    'panel_time':
        '${wall.toIso8601String().substring(0, 19)}${offset < 0 ? '-' : '+'}${offset.abs().toString().padLeft(2, '0')}:00',
    'timezone_offset_hours': offset,
    'panel_time_offset_seconds': delta,
    'revision': revision * 64,
  };
}

Map<String, dynamic> timeJob(
  String id, {
  String mode = 'reset',
  String revision = 'a',
  int offset = 0,
  String custom = '',
  String phase = 'completed',
  String status = 'completed',
  bool? saved = true,
  String apply = 'succeeded',
  bool active = false,
}) => {
  'ok': true,
  'job': {
    'request_id': id,
    'mode': mode,
    'input_revision': revision * 64,
    'timezone_offset_hours': offset,
    'custom_time': custom,
    'status': status,
    'phase': phase,
    'saved': saved,
    'apply_status': apply,
    'saved_revision': saved == true ? 'b' * 64 : '',
    'timezone_after': 0,
    'offset_after': 0,
    'owner_active': active,
    'error_code': '',
    'message': '',
    'created_at': 100,
    'updated_at': 100,
  },
};

Map<String, dynamic> timeHistory({
  List<dynamic> items = const [],
  int offset = 0,
  int? total,
}) => {
  'ok': true,
  'items': items,
  'offset': offset,
  'limit': 25,
  'total': total ?? items.length,
  'has_more': offset + 25 < (total ?? items.length),
};

http.Response response(Object body, [int code = 200]) =>
    utf8Response(jsonEncode(body), code);

Future<http.Response> reads(http.Request request) async {
  if (request.url.path.endsWith('/info')) return response(timeInfo());
  if (request.url.path.endsWith('/time')) return response(timeSnapshot());
  return response(timeHistory());
}

Future<void> pumpTimeLoaded(WidgetTester tester) async {
  await pumpUntilFound(tester, find.text('系统 UTC'));
  await pumpUntil(
    tester,
    () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'time DTO rejects normalized dates, invalid states and fabricated save results',
    () {
      expect(PanelTimeSnapshot.fromJson(timeSnapshot()).timezoneOffsetHours, 0);
      expect(validCustomTime('2026-02-30T12:00:00'), isFalse);
      expect(validCustomTime('0000-01-01T00:00:00'), isFalse);
      expect(validCustomTime('2026-11-29T12:34:56'), isTrue);
      for (final update in [
        {'timezone_offset_hours': true},
        {'panel_time_offset_seconds': '60'},
        {'revision': 'bad'},
        {'panel_time': '2026-11-29T12:01:00'},
        {'panel_time': '2026-11-29T12:01:00+08:00'},
      ]) {
        expect(
          () => PanelTimeSnapshot.fromJson({...timeSnapshot(), ...update}),
          throwsFormatException,
        );
      }
      final row = timeJob('a' * 32)['job'] as Map<String, dynamic>;
      for (final update in [
        {'saved': false},
        {'saved_revision': ''},
        {'apply_status': 'unknown'},
        {'phase': 'saving'},
        {'mode': 'other'},
        {'request_id': '../bad'},
        {'updated_at': 99},
        {'owner_active': 'yes'},
        {'mode': 'custom', 'custom_time': '2026-02-30T12:00:00'},
      ]) {
        expect(
          () => PanelTimeJob.fromJson({...row, ...update}),
          throwsFormatException,
        );
      }
      expect(
        PanelTimeJob.fromJson(
          timeJob(
            'a' * 32,
            phase: 'saving',
            status: 'unknown',
            saved: null,
            apply: 'not_started',
          )['job'],
        ).saved,
        isNull,
      );
    },
  );

  test(
    'all modes send precise inputs and a lost POST is never repeated',
    () async {
      for (final mode in [
        'beijing',
        'utc_offset',
        'custom',
        'reset',
        'apply',
      ]) {
        var posts = 0;
        late PanelTimeOperation operation;
        final api = controlApi((request) async {
          if (request.method != 'POST') {
            if (request.url.path.contains('/time-requests/')) {
              return response(
                timeJob(
                  operation.requestId,
                  mode: mode,
                  offset: operation.offset,
                  custom: operation.customTime,
                ),
              );
            }
            return reads(request);
          }
          posts++;
          expect(request.headers['x-csrf-token'], 'control-csrf');
          expect(jsonDecode(request.body), {
            'request_id': operation.requestId,
            'mode': mode,
            'expected_revision': 'a' * 64,
            'confirm': true,
            if (['utc_offset', 'custom'].contains(mode))
              'timezone_offset_hours': 0,
            if (mode == 'custom') 'custom_time': '2026-11-29T12:34:56',
          });
          return response({'ok': false, 'msg': 'lost response'}, 503);
        });
        final manager = PanelTimeManager(api);
        try {
          await manager.fetchCurrent();
          operation = manager.prepare(
            mode,
            offset: 0,
            customTime: mode == 'custom' ? '2026-11-29T12:34:56' : '',
          );
          await expectLater(
            manager.submit(operation),
            throwsA(isA<PanelApiException>()),
          );
          expect(operation.submitted, isTrue);
          await expectLater(manager.submit(operation), throwsStateError);
          await manager.fetchCurrent();
          expect(() => manager.prepare('reset'), throwsStateError);
          await manager.query(operation.requestId);
          expect(operation.result!.saved, isTrue);
          expect(posts, 1);
        } finally {
          api.close();
        }
      }
    },
  );

  test(
    'save succeeded with failed apply recovers only by a new confirmed apply operation',
    () async {
      final posts = <Map<String, dynamic>>[];
      final api = controlApi((request) async {
        if (request.method != 'POST') return reads(request);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        posts.add(body);
        return response(
          timeJob(
            body['request_id'] as String,
            mode: body['mode'] as String,
            apply: body['mode'] == 'apply' ? 'succeeded' : 'failed',
          ),
          202,
        );
      });
      addTearDown(api.close);
      final manager = PanelTimeManager(api);
      await manager.fetchCurrent();
      final first = manager.prepare('reset');
      expect((await manager.submit(first)).applyStatus, 'failed');
      expect(() => manager.prepare('apply'), throwsStateError);
      await manager.fetchCurrent();
      final second = manager.prepare('apply');
      expect((await manager.submit(second)).applyStatus, 'succeeded');
      expect(first.requestId, isNot(second.requestId));
      expect(posts.map((body) => body['mode']), ['reset', 'apply']);
      expect(
        posts.last.keys,
        unorderedEquals(['request_id', 'mode', 'expected_revision', 'confirm']),
      );
    },
  );

  test(
    'invalidated current and original responses cannot restore authority or recovery',
    () async {
      final current = Completer<http.Response>(),
          job = Completer<http.Response>();
      final api = controlApi((request) async {
        if (request.url.path.endsWith('/time')) return current.future;
        if (request.url.path.contains('/time-requests/')) return job.future;
        return reads(request);
      });
      addTearDown(api.close);
      final manager = PanelTimeManager(api);
      final pending = manager.fetchCurrent();
      await Future<void>.delayed(Duration.zero);
      manager.invalidate();
      current.complete(response(timeSnapshot()));
      await pending;
      expect(() => manager.prepare('reset'), throwsStateError);
      final query = manager.query('c' * 32);
      manager.invalidate();
      job.complete(response(timeJob('c' * 32)));
      await query;
      expect(manager.recovery.operations, isEmpty);
    },
  );

  test(
    'recovery is panel isolated and rejects mismatched receipts and history pagination',
    () async {
      final api = controlApi((request) async {
        if (request.url.path.contains('/time-requests/')) {
          return response(timeJob('d' * 32));
        }
        if (request.url.path.endsWith('/time-requests')) {
          return response(timeHistory(total: 2));
        }
        return reads(request);
      });
      addTearDown(api.close);
      expect(
        () => PanelTimeManager(
          api,
          recovery: PanelTimeRecovery('https://different.example'),
        ),
        throwsArgumentError,
      );
      final manager = PanelTimeManager(api);
      await expectLater(
        manager.query('a' * 32),
        throwsA(isA<PanelApiException>()),
      );
      expect(manager.recovery.operations, isEmpty);
      await expectLater(manager.history(), throwsA(isA<PanelApiException>()));
    },
  );

  testWidgets(
    'time mode confirmation sends once and exposes separate saved and apply results',
    (tester) async {
      var posts = 0;
      final api = controlApi((request) async {
        if (request.method != 'POST') return reads(request);
        posts++;
        final data = jsonDecode(request.body) as Map;
        return response(
          timeJob(
            data['request_id'] as String,
            mode: 'beijing',
            offset: 8,
            apply: 'failed',
          ),
          202,
        );
      });
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelTimeView(
            manager: PanelTimeManager(api),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpTimeLoaded(tester);
      await tester.tap(find.text('应用时间设置'));
      await tester.pumpAndSettle();
      expect(posts, 0);
      expect(find.textContaining('任务的后续运行时间可能改变'), findsOneWidget);
      await tester.tap(find.text('确认应用'));
      await pumpUntilFound(tester, find.text('配置保存：已确认'));
      expect(posts, 1);
      expect(find.text('配置保存：已确认'), findsOneWidget);
      expect(find.text('调度应用：失败'), findsOneWidget);
      expect(find.text('应用时间设置'), findsNothing);
    },
  );

  testWidgets(
    'background closes time confirmation without posting and hides records',
    (tester) async {
      var posts = 0;
      final api = controlApi((request) async {
        if (request.method == 'POST') posts++;
        return reads(request);
      });
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelTimeView(
            manager: PanelTimeManager(api),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpTimeLoaded(tester);
      await tester.tap(find.text('应用时间设置'));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(find.text('确认应用'), findsNothing);
      expect(find.text('面板时间'), findsOneWidget);
      expect(find.text('系统 UTC'), findsNothing);
      expect(posts, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpTimeLoaded(tester);
      expect(find.text('系统 UTC'), findsOneWidget);
    },
  );

  testWidgets('401 clears current time and old history before reconnecting', (
    tester,
  ) async {
    var expired = false, reconnects = 0;
    final api = controlApi(
      (request) async =>
          expired ? response({'ok': false}, 401) : reads(request),
    );
    addTearDown(api.close);
    await tester.pumpWidget(
      MaterialApp(
        home: PanelTimeView(
          manager: PanelTimeManager(api),
          onUnauthorized: (_) async {
            reconnects++;
          },
        ),
      ),
    );
    await pumpTimeLoaded(tester);
    expired = true;
    await tester.tap(find.byTooltip('重新读取面板时间'));
    await pumpUntilFound(tester, find.textContaining('会话已过期'));
    expect(reconnects, 1);
    expect(find.text('系统 UTC'), findsNothing);
    expect(find.textContaining('时间记录（'), findsNothing);
    expect(find.textContaining('会话已过期'), findsOneWidget);
  });

  testWidgets(
    'changing panels rejects old time response and closes the previous confirmation',
    (tester) async {
      final previous = controlApi(reads);
      final next = controlApi(reads, url: 'https://another.example/panel');
      addTearDown(previous.close);
      addTearDown(next.close);
      final first = PanelTimeManager(previous), second = PanelTimeManager(next);
      Future<void> show(PanelTimeManager manager) async {
        await tester.pumpWidget(
          MaterialApp(
            home: PanelTimeView(
              key: const ValueKey('time-view'),
              manager: manager,
              onUnauthorized: (_) async {},
            ),
          ),
        );
        await pumpTimeLoaded(tester);
      }

      await show(first);
      await tester.tap(find.text('应用时间设置'));
      await tester.pumpAndSettle();
      expect(find.text('确认应用'), findsOneWidget);
      await show(second);
      expect(find.text('确认应用'), findsNothing);
      expect(find.textContaining('another.example'), findsOneWidget);
      expect(() => first.prepare('reset'), throwsStateError);
    },
  );

  testWidgets(
    'custom mode offers timezone, date, time and seconds with exact confirmation',
    (tester) async {
      final api = controlApi(reads);
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelTimeView(
            manager: PanelTimeManager(api),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpTimeLoaded(tester);
      await tester.tap(find.byKey(const ValueKey('time-mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('自定义时间').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('time-offset')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byTooltip('选择日期'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byTooltip('选择时间'), findsOneWidget);
      expect(find.text('秒'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('应用时间设置'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('应用时间设置'));
      await tester.tap(find.text('应用时间设置'));
      await tester.pumpAndSettle();
      expect(find.textContaining('将面板时间设为'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('UTC+8'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('unsupported backend does not read time or offer writes', (
    tester,
  ) async {
    var reads = 0;
    final api = controlApi((request) async {
      reads++;
      expect(request.url.path.endsWith('/info'), isTrue);
      return response(timeInfo(supported: false));
    });
    addTearDown(api.close);
    await tester.pumpWidget(
      MaterialApp(
        home: PanelTimeView(
          manager: PanelTimeManager(api),
          onUnauthorized: (_) async {},
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('当前面板未提供原生时间管理'));
    expect(reads, 1);
    expect(find.text('当前面板未提供原生时间管理'), findsOneWidget);
    expect(find.text('应用时间设置'), findsNothing);
  });

  testWidgets(
    'maintenance shows the native time entry only for supported servers',
    (tester) async {
      final api = controlApi((request) async => response(timeInfo()));
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelMaintenanceView(
            manager: PanelMaintenanceManager(api),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('20261128.33 (188)'));
      await tester.scrollUntilVisible(
        find.text('面板时间'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('面板时间'), findsOneWidget);
    },
  );

  testWidgets(
    'narrow large-text time controls and confirmation remain scrollable',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = controlApi(reads);
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: PanelTimeView(
            manager: PanelTimeManager(api),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpTimeLoaded(tester);
      await tester.scrollUntilVisible(
        find.text('应用时间设置'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('应用时间设置'));
      await tester.tap(find.text('应用时间设置'));
      await tester.pumpAndSettle();
      expect(find.text('确认应用'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
