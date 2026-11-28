import 'panel_test_http.dart';
import 'package:fls_for_android/models/panel_dashboard_snapshot.dart';

import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_dashboard_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

void main() {
  test(
    'loads dashboard runtime and scheduler contracts through the session',
    () async {
      final paths = <String>{};
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        credentials: const PanelSessionCredentials(
          cookie: 'session=dashboard-session',
          csrfToken: 'dashboard-csrf',
        ),
        client: MockClient((request) async {
          paths.add(request.url.path);
          expect(request.headers['cookie'], 'session=dashboard-session');
          expect(request.headers['x-token'], isNull);
          return switch (request.url.path) {
            '/api/dashboard/runtime' => utf8Response(
              '{"ok":true,"current_time":"2026-11-25 12:00:00","timezone":"UTC+8","panel_uptime":"1 小时","system_cpu_percent":"12.0%","panel_cpu_current":"1.0%","panel_cpu_peak":"5.0%"}',
              200,
            ),
            '/api/scheduler/status' => utf8Response(
              '{"ok":true,"status":"succeeded","status_label":"已完成","task_count":4,"scheduled_count":2,"error":""}',
              200,
            ),
            '/api/scheduler/jobs' => utf8Response(
              '{"ok":true,"jobs":[{"id":"daily","next_run_time":"2026-11-26 08:00:00","trigger":"cron[hour=8]"}]}',
              200,
            ),
            _ => utf8Response('{}', 404),
          };
        }),
      );
      addTearDown(api.close);

      final dashboard = await PanelDashboardManager(api).fetch();

      expect(paths, {
        '/api/dashboard/runtime',
        '/api/scheduler/status',
        '/api/scheduler/jobs',
      });
      expect(dashboard.currentTime, '2026-11-25 12:00:00');
      expect(dashboard.schedulerStatusLabel, '已完成');
      expect(dashboard.schedulerTaskCount, 4);
      expect(dashboard.scheduledCount, 2);
      expect(dashboard.jobs.single.id, 'daily');
      expect(dashboard.jobs.single.nextRunTime, '2026-11-26 08:00:00');
      expect(dashboard.resources, isNull);
      expect(dashboard.incidents, isNull);
    },
  );

  PanelDashboardSnapshot decode(Map<String, dynamic> fields) =>
      PanelDashboardSnapshot.fromPayloads(
        runtime: {'ok': true, ...fields},
        scheduler: {'ok': true},
        jobs: const [],
      );

  test('extended overview preserves real zero and disk reserved space', () {
    final snapshot = decode({
      'dashboard_version': 1,
      'resources': {
        'ram': {'total_bytes': 1000, 'used_bytes': 1000, 'available_bytes': 0},
        'disk': {'total_bytes': 10000, 'used_bytes': 4000, 'free_bytes': 5000},
        'process_rss_bytes': 123,
        'load_average': '1 / 2 / 3',
        'cpu_peak_period': '2026-11-29 00:00 - 12:00',
      },
      'abnormal_history': [
        {
          'id': 'failed-1',
          'task_id': 'daily',
          'task_name': '失败任务',
          'status': 'timeout',
          'return_code': -9,
        },
        {'id': 'failed-2', 'task_id': '', 'status': 'unknown'},
      ],
    });
    expect(snapshot.resources!.ram!.remainingBytes, 0);
    expect(snapshot.resources!.ram!.fraction, 1);
    expect(snapshot.resources!.disk!.remainingBytes, 5000);
    expect(snapshot.resources!.disk!.fraction, 0.4);
    expect(snapshot.resources!.processRssBytes, 123);
    expect(snapshot.incidents!.first.statusLabel, '运行超时');
    expect(snapshot.incidents!.first.returnCode, -9);
    expect(snapshot.incidents!.last.taskId, isEmpty);
    expect(snapshot.incidents!.last.returnCode, isNull);
  });

  test('missing or malformed resource samples remain unavailable', () {
    for (final usage in [
      null,
      {
        'total_bytes': 0,
        'used_bytes': 0,
        'available_bytes': 0,
        'free_bytes': 0,
      },
      {
        'total_bytes': 100,
        'used_bytes': -1,
        'available_bytes': 101,
        'free_bytes': 101,
      },
      {
        'total_bytes': 100,
        'used_bytes': 90,
        'available_bytes': 50,
        'free_bytes': 50,
      },
      {
        'total_bytes': 100,
        'used_bytes': 1.5,
        'available_bytes': 98.5,
        'free_bytes': 98.5,
      },
      {
        'total_bytes': true,
        'used_bytes': 0,
        'available_bytes': 0,
        'free_bytes': 0,
      },
    ]) {
      final snapshot = decode({
        'dashboard_version': 1,
        'resources': {'ram': usage, 'disk': usage, 'process_rss_bytes': 0},
        'abnormal_history': [],
      });
      expect(snapshot.resources!.ram, isNull);
      expect(snapshot.resources!.disk, isNull);
      expect(snapshot.resources!.processRssBytes, isNull);
      expect(snapshot.incidents, isEmpty);
    }
  });

  test('extended history rejects malformed or unbounded responses', () {
    for (final history in [
      null,
      {},
      [null],
      [
        {'id': '', 'status': 'unknown'},
      ],
      [
        {'id': 'x', 'status': 'success'},
      ],
      List.filled(9, {'id': 'x', 'status': 'failed'}),
    ]) {
      expect(
        () => decode({
          'dashboard_version': 1,
          'resources': {},
          'abnormal_history': history,
        }),
        throwsFormatException,
      );
    }
    expect(
      () => decode({'dashboard_version': 1, 'abnormal_history': []}),
      throwsFormatException,
    );
    expect(
      decode({'dashboard_version': 2, 'abnormal_history': 'future'}).incidents,
      isNull,
    );
  });
}
