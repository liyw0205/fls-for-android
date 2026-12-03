import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_config_view.dart';
import 'package:fls_for_android/models/panel_config.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_config_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationResponse;
import 'panel_test_http.dart';
import 'script_layout_support.dart' show tapScriptControl;

Finder _port() => find.byKey(const ValueKey('config-field-面板端口'));

http.Response _json(Map<String, Object?> data, [int status = 200]) =>
    utf8Response(jsonEncode(data), status);

class _Fixture {
  _Fixture({this.port = 5700}) {
    api = PanelApiClient(
      baseUrl: 'https://config.example',
      actionStore: const SharedPanelActionStore(),
      client: panelMockClient(_handle),
    );
    manager = PanelConfigManager(api);
    addTearDown(api.close);
  }

  final int port;
  late final PanelApiClient api;
  late final PanelConfigManager manager;
  final recovery = PanelConfigRecovery();
  final requests = <http.Request>[];
  final pending = Completer<http.Response>();
  http.Request? delayed;
  String? gate;
  bool conflict = false;
  int unauthorized = 0;

  int get writes =>
      requests.where((request) => request.method == 'POST').length;

  Map<String, Object?> config({int? responsePort}) => {
    'ok': true,
    'settings': <String, Object?>{
      'theme': 'deepseek',
      'port': responsePort ?? port,
      'online_script_source': 'https://source.example/index.json',
      'online_script_source_requires_reveal': false,
      'log_cleanup_minutes': 30,
      'log_max_size_mb': 10,
      'log_keep_per_task': 10,
      'task_timeout_seconds': 1800,
      'random_delay_seconds': 0,
      'task_types': <String, Object?>{'py': true},
    },
    'revision': (conflict ? 'b' : 'a') * 64,
    'schema': <String, Object?>{},
    'credentials': <String, Object?>{
      'token_configured': true,
      'token_managed_by_environment': false,
      'totp_configured': true,
      'security_verify_enabled': true,
      'security_verify_type': 'totp',
    },
    'apply': <String, Object?>{
      'status': 'failed',
      'message': 'fixture apply failed',
    },
  };

  Future<http.Response> _handle(http.Request request) async {
    requests.add(request);
    final path = request.url.path;
    if (path.endsWith('/installation')) return installationResponse();
    final operation = switch ((request.method, path)) {
      ('GET', '/api/config/settings') => 'load',
      ('POST', '/api/config/settings') => 'save',
      ('POST', '/api/config/apply') => 'apply',
      ('POST', '/api/config/totp/enrollment') => 'totp',
      _ => 'recover',
    };
    if (operation == gate && delayed == null) {
      delayed = request;
      return pending.future;
    }
    if (operation == 'load') return _json(config());
    if (operation == 'totp') {
      return _json({'ok': true, 'secret': 'CURRENTSECRET'});
    }
    if (operation == 'save' && conflict) {
      return _json({
        'ok': false,
        'conflict': true,
        'msg': 'fixture conflict',
      }, 409);
    }
    if (operation == 'save' || operation == 'apply') return result(request);
    fail('Unexpected request ${request.method} $path');
  }

  http.Response result(http.Request request) => _json({
    'ok': true,
    'request_id':
        (jsonDecode(request.body) as Map<String, dynamic>)['request_id'],
    'saved': true,
    'apply_status': 'succeeded',
    'revision': 'a' * 64,
    'reauth_required': false,
  });

  Widget page() => PanelConfigView(
    key: const ValueKey('config-page'),
    manager: manager,
    recovery: recovery,
    onUnauthorized: (_) async => unauthorized++,
  );
}

class _Harness {
  _Harness(this.fixture) : child = ValueNotifier(fixture.page()) {
    addTearDown(child.dispose);
  }

  final _Fixture fixture;
  final ValueNotifier<Widget> child;
  final navigator = GlobalKey<NavigatorState>();
  _Fixture? replacement;

  Future<void> mount(WidgetTester tester, {bool wait = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: ValueListenableBuilder<Widget>(
          valueListenable: child,
          builder: (_, value, _) => value,
        ),
      ),
    );
    if (wait) await pumpUntilFound(tester, _port());
  }

  Future<void> interrupt(WidgetTester tester, String interruption) async {
    if (interruption == 'background' || interruption == 'queued consent') {
      // Model the parent workspace's existing dispatch gate as well as the view.
      fixture.api.setMutationDispatchEnabled(false);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        if (state == AppLifecycleState.resumed) {
          fixture.api.setMutationDispatchEnabled(true);
        }
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
      }
    } else if (interruption == 'dispose') {
      child.value = const Scaffold(body: Text('replacement page'));
      await tester.pump();
    } else {
      if (interruption == 'covered replacement') {
        unawaited(
          navigator.currentState!.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('independent route')),
            ),
          ),
        );
        await tester.pump();
      }
      replacement = _Fixture(port: 5800);
      child.value = replacement!.page();
      await tester.pump();
      if (interruption == 'covered replacement') {
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('independent route'), findsOneWidget);
        navigator.currentState!.pop();
      }
    }
    await tester.pump(const Duration(milliseconds: 350));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  }
}

Future<String> _openConfirmation(
  WidgetTester tester,
  _Fixture fixture,
  String action,
) async {
  if (action == 'apply') {
    await tapScriptControl(tester, find.widgetWithText(TextButton, '重新应用'));
  } else {
    await tester.enterText(_port(), '5701');
    if (action == 'refresh') {
      await tester.tap(find.byTooltip('刷新配置'));
    } else {
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      if (action == 'conflict') {
        fixture.conflict = true;
        await tester.tap(find.text('确认保存'));
        await pumpUntilFound(tester, find.text('查看冲突项'));
        await tapScriptControl(tester, find.text('查看冲突项'));
      }
    }
  }
  await tester.pumpAndSettle();
  return switch (action) {
    'apply' => '重新应用',
    'refresh' => '重新读取',
    'conflict' => '读取服务器版本',
    _ => '确认保存',
  };
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in ['save', 'apply', 'refresh', 'conflict']) {
    for (final interruption in [
      'background',
      'queued consent',
      'replace',
      'dispose',
      'covered replacement',
    ]) {
      testWidgets('$action consent expires after $interruption', (
        tester,
      ) async {
        final fixture = _Fixture();
        final harness = _Harness(fixture);
        await harness.mount(tester);
        final label = await _openConfirmation(tester, fixture, action);
        final dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        final consent = find.descendant(of: dialog, matching: find.text(label));
        final writes = fixture.writes;
        if (interruption == 'queued consent') await tester.tap(consent);
        await harness.interrupt(tester, interruption);
        expect(dialog, findsNothing);
        expect(fixture.writes, writes);
        if (interruption == 'background' || interruption == 'queued consent') {
          await pumpUntilFound(tester, _port());
          if (action != 'apply') {
            expect(tester.widget<TextField>(_port()).controller!.text, '5701');
          }
        }
        await harness.close(tester);
      });
    }
  }

  for (final operation in ['load', 'totp', 'save', 'apply']) {
    for (final interruption in ['background', 'replace', 'dispose']) {
      for (final status in [200, 401]) {
        testWidgets('$operation late $status ignored after $interruption', (
          tester,
        ) async {
          final fixture = _Fixture()..gate = operation;
          final harness = _Harness(fixture);
          await harness.mount(tester, wait: operation != 'load');
          if (operation == 'totp') {
            await tapScriptControl(tester, find.text('生成临时 TOTP 密钥'));
          } else if (operation == 'save' || operation == 'apply') {
            final label = await _openConfirmation(tester, fixture, operation);
            await tester.tap(
              find.descendant(
                of: find.byType(AlertDialog),
                matching: find.text(label),
              ),
            );
          }
          await pumpUntil(tester, () => fixture.delayed != null);
          final writes = fixture.writes;
          final pendingId = fixture.recovery.requestId;
          await harness.interrupt(tester, interruption);
          fixture.pending.complete(
            status == 401
                ? _json({'ok': false, 'msg': 'old session expired'}, 401)
                : operation == 'load'
                ? _json(fixture.config(responsePort: 5709))
                : operation == 'totp'
                ? _json({'ok': true, 'secret': 'STALESECRET'})
                : fixture.result(fixture.delayed!),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          expect(fixture.unauthorized, 0);
          expect(fixture.writes, writes);
          expect(find.text('STALESECRET'), findsNothing);
          expect(find.text('配置已保存并应用'), findsNothing);
          expect(find.text('配置已重新应用'), findsNothing);
          if (pendingId != null) {
            expect(fixture.recovery.requestId, pendingId);
            final records = await tester.runAsync(
              () => const SharedPanelActionStore().load(fixture.api.panelId),
            );
            expect(
              records!.any((record) => record.requestId == pendingId),
              true,
            );
          }
          if (interruption != 'dispose') {
            final lists = find.byType(ListView);
            if (lists.evaluate().isNotEmpty) {
              tester
                  .state<ScrollableState>(
                    find
                        .descendant(
                          of: lists.first,
                          matching: find.byType(Scrollable),
                        )
                        .first,
                  )
                  .position
                  .jumpTo(0);
              await tester.pump();
            }
            await pumpUntilFound(tester, _port());
            expect(
              tester.widget<TextField>(_port()).controller!.text,
              interruption == 'replace'
                  ? '5800'
                  : operation == 'save'
                  ? '5701'
                  : '5700',
            );
            if (interruption == 'replace') {
              expect(harness.replacement!.unauthorized, 0);
              expect(harness.replacement!.recovery.requestId, isNull);
            }
          }
          await harness.close(tester);
        });
      }
    }
  }
}
