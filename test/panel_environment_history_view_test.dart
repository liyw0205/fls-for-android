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

const _parent = 'history-retry-parent';
const _child = 'history-retry-child';

void main() {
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
        await tester.pageBack();
        await pumpUntilFound(tester, find.text('retry-install-log'));
        await tester.pageBack();
        await pumpUntilFound(tester, find.text('运行环境'));
        await tester.pumpAndSettle();
        expect(filters, ['', mode.kind, mode.kind]);
        expect(
          calls.where((path) => path.startsWith('/api/deps/install-log/')),
          ['/api/deps/install-log/$_child', '/api/deps/install-log/$_parent'],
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

Future<void> _mountHistory(WidgetTester tester, PanelApiClient api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: PanelRuntimeDepsView(
        manager: PanelRuntimeDepsManager(api),
        onUnauthorized: (_) async => fail('unexpected unauthorized callback'),
      ),
    ),
  );
  await pumpUntilFound(tester, find.text('暂无已安装依赖'));
  await tapScriptControl(tester, find.text('历史'));
  await pumpUntilFound(tester, find.textContaining('history-demo'));
}
