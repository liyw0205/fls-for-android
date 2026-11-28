import 'dart:io';
import 'dart:ui' as ui;

import 'package:fls_for_android/features/panel_dashboard_view.dart';
import 'package:fls_for_android/features/panel_workspace.dart';
import 'package:fls_for_android/main.dart';
import 'package:fls_for_android/models/panel_dashboard_snapshot.dart';
import 'package:fls_for_android/models/panel_task_summary.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _snapshot = PanelDashboardSnapshot.fromPayloads(
  runtime: {
    'ok': true,
    'current_time': '2026-11-29 18:32:10',
    'timezone': 'UTC+8',
    'panel_uptime': '3 天 4 小时',
    'system_cpu_percent': '21.4%',
    'panel_cpu_current': '1.2%',
    'panel_cpu_peak': '35.7%',
    'dashboard_version': 1,
    'resources': {
      'ram': {
        'total_bytes': 8589934592,
        'used_bytes': 5368709120,
        'available_bytes': 3221225472,
      },
      'disk': {
        'total_bytes': 68719476736,
        'used_bytes': 42949672960,
        'free_bytes': 23085449216,
      },
      'process_rss_bytes': 117440512,
      'load_average': '0.24 / 0.51 / 0.43',
      'cpu_peak_period': '2026-11-29 12:00 - 24:00',
    },
    'abnormal_history': [
      {
        'id': 'run-failed',
        'task_id': 'daily',
        'task_name': '每日数据同步与归档任务',
        'status': 'timeout',
        'start_at': '2026-11-29 18:20:01',
        'end_at': '2026-11-29 18:25:01',
        'duration_seconds': 300,
        'return_code': -9,
        'retry_attempt': 1,
        'max_retries': 3,
      },
      {
        'id': 'run-unknown',
        'task_id': '',
        'task_name': '面板重启前的任务',
        'status': 'unknown',
      },
    ],
  },
  scheduler: {
    'ok': true,
    'status': 'succeeded',
    'status_label': '已完成',
    'scheduled_count': 2,
    'error': '',
  },
  jobs: [
    {
      'id': '每日数据同步',
      'next_run_time': '2026-11-30 08:00:00',
      'trigger': 'cron[hour=8]',
    },
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fontPath = Platform.environment['FLS_UI_FONT'];
    if (fontPath == null) return;
    final bytes = ByteData.sublistView(await File(fontPath).readAsBytes());
    await (FontLoader('Roboto')..addFont(Future.value(bytes))).load();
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
      testWidgets(
        'native dashboard $size $brightness supports large text and incident navigation',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final key = GlobalKey();
          final opened = <String>[];
          var records = 0;
          var tasks = 0;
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
                home: PanelWorkspace(
                  panelName: 'FLS',
                  panelUrl: 'https://fls.example',
                  connected: true,
                  destination: PanelDestination.overview,
                  onDestinationSelected: (_) {},
                  actions: const [],
                  body: PanelDashboardView(
                    snapshot: _snapshot,
                    tasks: [
                      PanelTaskSummary.fromJson({
                        'id': 'daily',
                        'name': 'Daily',
                        'run_count': 37,
                        'enabled': true,
                      }),
                    ],
                    loading: false,
                    error: null,
                    onRefresh: () async {},
                    onOpenTasks: () => tasks++,
                    onOpenRecords: () => records++,
                    onOpenTask: (id, name) => opened.add(id),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final prefix = 'dashboard-${brightness.name}-${size.width.toInt()}';
          await _capture(tester, key, '$prefix-top');
          final scrollable = find.descendant(
            of: find.byType(PanelDashboardView),
            matching: find.byType(Scrollable),
          );
          await tester.scrollUntilVisible(
            find.text('任务总数'),
            120,
            scrollable: scrollable,
          );
          await tester.tap(find.text('任务总数'));
          expect(tasks, 1);
          await tester.scrollUntilVisible(
            find.text('RAM'),
            120,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          expect(find.text('62.5%'), findsWidgets);
          await _capture(tester, key, '$prefix-resources');
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('dashboard-incident-run-failed')),
            120,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          await _capture(tester, key, '$prefix-incidents');
          await tester.tap(
            find.byKey(const ValueKey('dashboard-incident-run-failed')),
          );
          await tester.pumpAndSettle();
          expect(find.text('异常详情'), findsOneWidget);
          expect(
            MediaQuery.textScalerOf(
              tester.element(find.text('异常详情')),
            ).scale(16),
            32,
          );
          await _capture(tester, key, '$prefix-detail');
          await tester.scrollUntilVisible(
            find.widgetWithText(FilledButton, '查看任务'),
            120,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.pumpAndSettle();
          await _capture(tester, key, '$prefix-detail-actions');
          await tester.tap(find.widgetWithText(FilledButton, '查看任务'));
          await tester.pumpAndSettle();
          expect(opened, ['daily']);
          await tester.scrollUntilVisible(
            find.text('查看记录'),
            -120,
            scrollable: scrollable,
          );
          await tester.tap(find.text('查看记录'));
          expect(records, 1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('legacy resources and empty incidents have explicit states', (
    tester,
  ) async {
    Future<void> show(Map<String, dynamic> runtime) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PanelDashboardView(
            snapshot: PanelDashboardSnapshot.fromPayloads(
              runtime: {'ok': true, ...runtime},
              scheduler: {'ok': true},
              jobs: const [],
            ),
            tasks: const [],
            loading: false,
            error: null,
            onRefresh: () async {},
            onOpenTasks: () {},
            onOpenRecords: () {},
            onOpenTask: (_, _) {},
          ),
        ),
      ),
    );
    await show({});
    await tester.scrollUntilVisible(find.text('当前面板未提供资源用量'), 150);
    expect(find.text('当前面板未提供资源用量'), findsOneWidget);
    expect(find.text('暂无异常记录'), findsNothing);
    await show({
      'dashboard_version': 1,
      'resources': <String, dynamic>{},
      'abnormal_history': [],
    });
    await tester.scrollUntilVisible(find.text('暂无异常记录'), 150);
    expect(find.text('不可用'), findsWidgets);
    expect(find.text('暂无异常记录'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });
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
