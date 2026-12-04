import 'dart:convert';

import 'package:fls_for_android/features/panel_runtime_deps_view.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_runtime_deps_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_test_http.dart';
import 'script_layout_support.dart';

const _parent =
    'history-retry-parent-with-preserved-worker-id-and-install-evidence';
const _child =
    'history-retry-child-with-preserved-worker-id-and-install-evidence';

void main() {
  setUpAll(loadScriptLayoutFonts);
  for (final mode in [
    (kind: 'dependency', operation: 'install'),
    (kind: 'dependency', operation: 'uninstall'),
    (kind: 'runtime', operation: 'install'),
  ]) {
    testWidgets(
      '${mode.kind} ${mode.operation} follows verified retry history',
      (tester) async {
        final calls = <String>[];
        final filters = <String>[];
        final parent = _job(kind: mode.kind, operation: mode.operation);
        final child = _job(
          id: _child,
          kind: mode.kind,
          operation: mode.operation,
        );
        final api = _api((request) {
          expect(request.method, 'GET');
          calls.add(request.url.path);
          if (request.url.path == '/api/deps/packages') return _packages;
          if (request.url.path == '/api/deps/install-history') {
            filters.add(request.url.queryParameters['kind']!);
            return {
              'ok': true,
              'items': [parent],
            };
          }
          expect(request.url.path, startsWith('/api/deps/install-log/'));
          expect(request.url.queryParameters['lines'], '600');
          if (request.url.path.endsWith('/$_child')) return child;
          expect(request.url.path, '/api/deps/install-log/$_parent');
          return parent;
        });
        addTearDown(api.close);
        await _mountHistory(tester, api);
        await tapScriptControl(
          tester,
          find.text(mode.kind == 'runtime' ? '运行器' : '依赖').last,
        );
        await pumpUntil(tester, () => filters.last == mode.kind);
        await tester.pumpAndSettle();
        expect(find.text('后续重试'), findsOneWidget);
        await tapScriptControl(tester, find.text('后续重试'));
        await pumpUntilFound(tester, find.text('retry-install-log'));
        expect(find.text('原安装'), findsOneWidget);
        await tapScriptControl(tester, find.text('原安装'));
        await pumpUntilFound(tester, find.text('original-install-log'));
        expect(find.text('后续重试'), findsOneWidget);
        await tester.pumpAndSettle();
        await tester.pageBack();
        await pumpUntilFound(tester, find.text('retry-install-log'));
        await tester.pumpAndSettle();
        await tester.pageBack();
        await pumpUntilFound(tester, find.text('运行环境'));
        await tester.pumpAndSettle();
        expect(filters, ['', mode.kind, mode.kind]);
        expect(
          calls.where((path) => path.startsWith('/api/deps/install-log/')),
          [
            '/api/deps/install-log/$_child',
            '/api/deps/install-log/$_parent',
            '/api/deps/install-log/$_child',
          ],
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final legacy in [false, true]) {
    testWidgets('unverified retry history remains readable legacy=$legacy', (
      tester,
    ) async {
      const diagnostic = '关联记录缺失或不匹配，不能安全恢复此重试链。';
      final job = _job();
      if (legacy) {
        job.remove('retry_relations');
        job.remove('retry_relation_diagnostic');
      } else {
        job['retry_relations'] = <Object>[];
        job['retry_relation_diagnostic'] = diagnostic;
        job['diagnostic'] = diagnostic;
      }
      final api = _api((request) {
        expect(request.method, 'GET');
        if (request.url.path == '/api/deps/packages') return _packages;
        if (request.url.path == '/api/deps/install-history') {
          return {
            'ok': true,
            'items': [job],
          };
        }
        expect(request.url.path, '/api/deps/install-log/$_parent');
        return job;
      });
      addTearDown(api.close);
      await _mountHistory(tester, api);
      expect(find.text('后续重试'), findsNothing);
      await tapScriptControl(tester, find.textContaining('history-demo'));
      await pumpUntilFound(tester, find.text('original-install-log'));
      expect(find.text('原安装'), findsNothing);
      expect(find.text('后续重试'), findsNothing);
      expect(find.text('明确重试'), findsNothing);
      if (!legacy) expect(find.text(diagnostic), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(360, 640),
      const Size(900, 360),
      const Size(1280, 720),
    ]) {
      final prefix =
          'environment-history-${brightness.name}-${size.width.toInt()}';
      testWidgets('$prefix relation navigation and long diagnostics', (
        tester,
      ) async {
        const diagnostic =
            '关联记录缺失或不匹配，不能安全恢复此重试链。请保留原日志并核对面板上的安装历史，不能把后续重试的当前状态当作原作业结果。';
        var broken = false;
        final api = _api((request) {
          expect(request.method, 'GET');
          if (request.url.path == '/api/deps/packages') return _packages;
          if (request.url.path == '/api/deps/install-history') {
            final row = _job();
            if (broken) {
              row['retry_relations'] = <Object>[];
              row['retry_relation_diagnostic'] = diagnostic;
            }
            return {
              'ok': true,
              'items': [row],
            };
          }
          expect(request.url.path, '/api/deps/install-log/$_child');
          return _job(id: _child);
        });
        addTearDown(api.close);
        final key = (await _mountHistory(
          tester,
          api,
          size: size,
          brightness: brightness,
        ))!;
        await revealScriptControl(tester, find.text('后续重试'));
        expectScriptTextUnclipped(tester, find.text('后续重试'));
        await captureScriptLayout(tester, key, '$prefix-history');
        await tapScriptControl(tester, find.text('后续重试'));
        await pumpUntilFound(tester, find.text('原安装'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<PanelInstallJobView>(find.byType(PanelInstallJobView))
              .installId,
          _child,
        );
        final detailList = find.descendant(
          of: find.byType(PanelInstallJobView),
          matching: find.byType(ListView),
        );
        final detailScroll = find
            .descendant(of: detailList, matching: find.byType(Scrollable))
            .first;
        expect(
          tester.state<ScrollableState>(detailScroll).position.pixels,
          0,
          reason: 'Opening a history relation must start at the top of detail',
        );
        await _revealJobControl(
          tester,
          find.text('retry-install-log'),
          captureKey: key,
          captureName: '$prefix-scroll-failure',
        );
        expect(find.text('retry-install-log'), findsOneWidget);
        final log = tester
            .state<EditableTextState>(find.text('retry-install-log'))
            .renderEditable;
        final boxes = log.getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: 'retry-install-log'.length,
          ),
        );
        expect(boxes, isNotEmpty);
        final logBounds = (Offset.zero & log.size).inflate(1);
        for (final box in boxes) {
          expect(logBounds.contains(box.toRect().topLeft), isTrue);
          expect(logBounds.contains(box.toRect().bottomRight), isTrue);
        }
        await captureScriptLayout(tester, key, '$prefix-child-log');
        await _revealJobControl(
          tester,
          find.text('原安装'),
          delta: -100,
          captureKey: key,
          captureName: '$prefix-relation-scroll-failure',
        );
        expectScriptTextUnclipped(tester, find.text('原安装'));
        await captureScriptLayout(tester, key, '$prefix-child');
        broken = true;
        await tester.pageBack();
        await tester.pumpAndSettle();
        await pumpUntilFound(tester, find.text(diagnostic));
        await revealScriptControl(tester, find.text(diagnostic));
        expectScriptTextUnclipped(tester, find.text(diagnostic));
        expect(find.text('后续重试'), findsNothing);
        await captureScriptLayout(tester, key, '$prefix-diagnostic');
        expect(tester.takeException(), isNull);
      });
    }
  }
}

Future<void> _revealJobControl(
  WidgetTester tester,
  Finder target, {
  double delta = 100,
  GlobalKey? captureKey,
  String? captureName,
}) async {
  final job = find.byType(PanelInstallJobView);
  expect(job, findsOneWidget);
  final list = find.descendant(of: job, matching: find.byType(ListView));
  expect(list, findsOneWidget);
  // The outer list builds the log; the nested log scroll cannot reveal it.
  final scrollable = find
      .descendant(of: list, matching: find.byType(Scrollable))
      .first;
  expect(
    tester.widget<Scrollable>(scrollable).axisDirection,
    AxisDirection.down,
  );
  if (target.evaluate().isEmpty) {
    final position = tester.state<ScrollableState>(scrollable).position;
    final initialOffset = position.pixels;
    try {
      await tester.scrollUntilVisible(target, delta, scrollable: scrollable);
    } on StateError {
      final positions = tester
          .stateList<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)),
          )
          .map(
            (state) => {
              'axis': state.widget.axisDirection.name,
              'offset': state.position.pixels,
              'max': state.position.maxScrollExtent,
              'viewport': state.position.viewportDimension,
            },
          )
          .toList();
      final evidence = {
        'target': target.describeMatch(Plurality.one),
        'delta': delta,
        'initial_offset': initialOffset,
        'positions': positions,
        'offstage_log_count': find
            .text('retry-install-log', skipOffstage: false)
            .evaluate()
            .length,
        'visible_log_count': find.text('retry-install-log').evaluate().length,
        'selectable_logs': tester
            .widgetList<SelectableText>(
              find.descendant(
                of: job,
                matching: find.byType(SelectableText, skipOffstage: false),
              ),
            )
            .map((text) => text.data)
            .toList(),
      };
      debugPrint('history-scroll-evidence ${jsonEncode(evidence)}');
      if (captureKey != null && captureName != null) {
        await captureScriptLayout(tester, captureKey, captureName);
      }
      rethrow;
    }
  }
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pump(const Duration(milliseconds: 350));
}

const _packages = <String, Object?>{
  'ok': true,
  'items': <Object>[],
  'page': 1,
  'pages': 1,
  'total': 0,
};

Map<String, Object?> _job({
  String id = _parent,
  String kind = 'dependency',
  String operation = 'install',
}) {
  final isParent = id == _parent;
  return {
    'ok': true,
    'id': id,
    'kind': kind,
    'operation': operation,
    'package': 'history-demo',
    'status': 'failed',
    'status_label': '已失败',
    'running': false,
    'returncode': 1,
    'error': '',
    'log': isParent ? 'original-install-log' : 'retry-install-log',
    'retry_available': !isParent,
    'recovery_available': !isParent,
    'retry_of': isParent ? '' : _parent,
    'retried_by': isParent ? _child : '',
    'retry_relation_diagnostic': '',
    'retry_relations': [
      {
        'relation': isParent ? 'retried_by' : 'retry_of',
        'label': isParent ? '后续重试' : '原安装',
        'id': isParent ? _child : _parent,
        'status': 'failed',
        'status_label': '已失败',
        'returncode': 1,
        'error': '',
        'log_url': 'https://unused.example/never-opened',
      },
    ],
  };
}

PanelApiClient _api(
  Map<String, Object?> Function(http.Request request) handle,
) => PanelApiClient(
  baseUrl: 'https://panel.example',
  credentials: const PanelSessionCredentials(
    cookie: 'fls_native_session=environment-history',
    csrfToken: 'environment-history-csrf',
  ),
  client: panelMockClient(
    (request) async => utf8Response(jsonEncode(handle(request)), 200),
  ),
);

Future<GlobalKey?> _mountHistory(
  WidgetTester tester,
  PanelApiClient api, {
  Size? size,
  Brightness brightness = Brightness.light,
}) async {
  final home = PanelRuntimeDepsView(
    manager: PanelRuntimeDepsManager(api),
    onUnauthorized: (_) async => fail('unexpected unauthorized callback'),
  );
  GlobalKey? key;
  if (size == null) {
    await tester.pumpWidget(MaterialApp(home: home));
  } else {
    key = await mountScriptLayout(tester, size, brightness, home);
  }
  await tapScriptControl(tester, find.text('历史'));
  await pumpUntilFound(tester, find.byType(SliverList, skipOffstage: false));
  if (size != null) _expectHistorySelectorsFit(tester, size);
  await revealScriptControl(tester, find.textContaining('history-demo'));
  await pumpUntilFound(tester, find.textContaining('history-demo'));
  return key;
}

void _expectHistorySelectorsFit(WidgetTester tester, Size size) {
  final viewport = Offset.zero & size;
  for (final label in ['依赖', '运行器', '历史', '全部']) {
    final matches = find.text(label).evaluate();
    expect(matches, isNotEmpty, reason: 'Missing selector label: $label');
    for (final element in matches) {
      final box = element.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      expect(
        viewport.contains(rect.topLeft) && viewport.contains(rect.bottomRight),
        isTrue,
        reason: 'Selector label $label is outside the viewport: $rect',
      );
    }
  }
}
