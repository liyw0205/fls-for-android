import 'dart:async';

import 'package:fls_for_android/features/panel_runtime_deps_view.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_runtime_deps_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationResponse;
import 'panel_environment_recovery_test.dart'
    show environmentCapabilities, environmentJson;
import 'panel_environment_recovery_view_test.dart' show environmentJob;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

Finder _packageField() => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == '依赖包名',
);

http.Response _packages() => environmentJson({
  'ok': true,
  'items': [
    {'name': 'fixture-package', 'version': '1.0'},
  ],
  'page': 1,
  'pages': 1,
  'total': 1,
});

http.Response _runtimes() => environmentJson({
  'ok': true,
  'items': [
    {
      'key': 'node',
      'name': 'Node.js',
      'suffix': '.js',
      'status': 'missing',
      'installable': true,
    },
  ],
});

Future<void> _submitHome(WidgetTester tester, String action) async {
  if (action == 'runtime') {
    await tapScriptControl(tester, find.text('运行器'));
    await pumpUntilFound(tester, find.byTooltip('安装Node.js'));
    await tapScriptControl(tester, find.byTooltip('安装Node.js'));
  } else if (action == 'uninstall') {
    await tapScriptControl(tester, find.byTooltip('卸载 fixture-package'));
    await tester.pump(const Duration(milliseconds: 350));
    await tapScriptControl(tester, find.text('卸载'));
  } else {
    await tester.enterText(_packageField(), 'fixture-package');
    await tapScriptControl(tester, find.text('安装依赖'));
  }
}

void _expectHomeEnabled(WidgetTester tester, String action) {
  if (action == 'runtime') {
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == '安装Node.js',
            ),
          )
          .onPressed,
      isNotNull,
    );
  } else if (action == 'uninstall') {
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton &&
                  widget.tooltip == '卸载 fixture-package',
            ),
          )
          .onPressed,
      isNotNull,
    );
  } else {
    expect(tester.widget<TextField>(_packageField()).enabled, true);
  }
}

const _openLabels = {
  'uninstall': '卸载 fixture-package',
  'cancel': '取消作业',
  'retry': '明确重试',
  'confirm_stopped': '确认进程已停止',
};
const _consentLabels = {
  'uninstall': '卸载',
  'cancel': '请求取消',
  'retry': '确认重试',
  'confirm_stopped': '我已确认进程停止',
};

Widget _page(PanelRuntimeDepsManager manager, String action) =>
    action == 'uninstall'
    ? PanelRuntimeDepsView(
        key: const ValueKey('environment-home'),
        manager: manager,
        onUnauthorized: (_) async {},
      )
    : PanelInstallJobView(
        key: const ValueKey('environment-job'),
        manager: manager,
        installId: 'a' * 32,
        onUnauthorized: (_) async {},
      );

void _background(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

Future<void> _resume(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in ['install', 'uninstall', 'runtime']) {
    for (final failure in ['capability', 'malformed', 'storage']) {
      testWidgets('$action $failure before POST keeps the form usable', (
        tester,
      ) async {
        var blocked = true, writes = 0, originalReads = 0;
        final store = _FailingStore(() => failure == 'storage' && blocked);
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            if (request.url.path.endsWith('/packages')) {
              return _packages();
            }
            if (request.url.path == '/api/runtime/status') {
              return _runtimes();
            }
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (request.url.path.endsWith('/action-capabilities')) {
              if (blocked && failure == 'capability') {
                return environmentJson({
                  'ok': false,
                  'msg': 'capability failed',
                }, 503);
              }
              if (blocked && failure == 'malformed') {
                return environmentJson({'ok': true});
              }
              return environmentCapabilities();
            }
            if (request.method == 'POST') {
              writes++;
              return environmentJson({
                'ok': false,
                'msg': 'lost after POST',
              }, 503);
            }
            originalReads++;
            fail('Unexpected request ${request.url}');
          }),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(home: _page(PanelRuntimeDepsManager(api), 'uninstall')),
        );
        await pumpUntilFound(tester, find.text('fixture-package'));
        await _submitHome(tester, action);
        await pumpUntilFound(tester, find.byType(MaterialBanner));
        expect(writes, 0);
        expect(originalReads, 0);
        expect(find.text('查询原请求结果'), findsNothing);
        expect(find.text('核对当前作业'), findsNothing);
        _expectHomeEnabled(tester, action);
        blocked = false;
        await _submitHome(tester, action);
        await pumpUntilFound(tester, find.text('lost after POST'));
        expect(writes, 1);
        expect(originalReads, 0);
        expect(find.text('查询原请求结果'), findsOneWidget);
        if (action == 'install') {
          expect(tester.widget<TextField>(_packageField()).enabled, false);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final action in ['cancel', 'retry', 'confirm_stopped']) {
    testWidgets('$action storage failure before POST permits fresh consent', (
      tester,
    ) async {
      var blocked = true, writes = 0;
      final store = _FailingStore(() => blocked);
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path.endsWith('/action-capabilities')) {
            return environmentCapabilities();
          }
          if (request.method == 'POST') {
            writes++;
            return environmentJson({
              'ok': false,
              'msg': 'lost after POST',
            }, 503);
          }
          return environmentJson(
            environmentJob(
              running: action == 'cancel',
              confirmation: action == 'confirm_stopped',
            ),
          );
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(home: _page(PanelRuntimeDepsManager(api), action)),
      );
      await pumpUntilFound(tester, find.text(_openLabels[action]!));
      await tapScriptControl(tester, find.text(_openLabels[action]!));
      await tester.pump(const Duration(milliseconds: 350));
      await tapScriptControl(tester, find.text(_consentLabels[action]!));
      await pumpUntilFound(tester, find.byType(MaterialBanner));
      expect(writes, 0);
      expect(find.text('查询原请求结果'), findsNothing);
      blocked = false;
      final button = find.text(_openLabels[action]!);
      await tapScriptControl(tester, button);
      await tester.pump(const Duration(milliseconds: 350));
      await tapScriptControl(tester, find.text(_consentLabels[action]!));
      await pumpUntilFound(tester, find.text('lost after POST'));
      expect(writes, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  for (final action in _openLabels.keys) {
    for (final interruption in [
      'background',
      'queued consent',
      'replace',
      'dispose',
      'covered route',
    ]) {
      testWidgets('$action confirmation invalidated after $interruption', (
        tester,
      ) async {
        var writes = 0;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: const SharedPanelActionStore(),
          client: panelMockClient((request) async {
            if (request.method == 'POST') writes++;
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (request.url.path.endsWith('/packages')) {
              return _packages();
            }
            if (request.url.path.endsWith('/action-capabilities')) {
              return environmentCapabilities();
            }
            return environmentJson(
              environmentJob(
                running: action == 'cancel',
                confirmation: action == 'confirm_stopped',
              ),
            );
          }),
        );
        addTearDown(api.close);
        final child = ValueNotifier<Widget>(
          _page(PanelRuntimeDepsManager(api), action),
        );
        addTearDown(child.dispose);
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            home: ValueListenableBuilder<Widget>(
              valueListenable: child,
              builder: (_, value, _) => value,
            ),
          ),
        );
        final open = action == 'uninstall'
            ? find.byTooltip(_openLabels[action]!)
            : find.text(_openLabels[action]!);
        await pumpUntilFound(tester, open);
        await tapScriptControl(tester, open);
        await tester.pump(const Duration(milliseconds: 350));
        final consent = find.text(_consentLabels[action]!);
        expect(consent, findsOneWidget);
        if (interruption == 'queued consent') {
          await tester.tap(consent);
          _background(tester);
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await _resume(tester);
        } else if (interruption == 'background') {
          _background(tester);
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await _resume(tester);
        } else if (interruption == 'covered route') {
          unawaited(
            navigator.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('independent route')),
              ),
            ),
          );
          await tester.pump();
          child.value = _page(PanelRuntimeDepsManager(api), action);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          expect(find.text('independent route'), findsOneWidget);
          navigator.currentState!.pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
        } else {
          child.value = interruption == 'dispose'
              ? const Scaffold(body: Text('replacement page'))
              : _page(PanelRuntimeDepsManager(api), action);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
        }
        await tester.pump(const Duration(milliseconds: 350));
        expect(consent, findsNothing);
        expect(writes, 0);
        expect(
          await tester.runAsync(
            () => const SharedPanelActionStore().load('https://fls.example'),
          ),
          isEmpty,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  }
}

class _FailingStore implements PanelActionStore {
  _FailingStore(this.fail);

  final bool Function() fail;
  final _store = const SharedPanelActionStore();

  @override
  Future<bool> add(PanelActionRecord record) async {
    if (fail()) throw StateError('fixture storage failure');
    return _store.add(record);
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) => _store.load(panelId);

  @override
  Future<void> remove(PanelActionRecord record) => _store.remove(record);
}
