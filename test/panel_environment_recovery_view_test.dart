import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_environment_recovery.dart';
import 'package:fls_for_android/features/panel_runtime_deps_view.dart';
import 'package:fls_for_android/models/panel_environment_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_runtime_deps_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_environment_recovery_test.dart'
    show environmentCapabilities, environmentJson, environmentReceipt;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

Map<String, Object?> environmentJob({
  bool running = false,
  bool confirmation = false,
}) => {
  'ok': true,
  'install_id': 'a' * 32,
  'request_id': 'a' * 32,
  'kind': 'dependency',
  'operation': 'install',
  'package': 'fixture-package',
  'status': running ? 'running' : 'unknown',
  'running': running,
  'returncode': null,
  'log': '当前作业日志，不能证明原安装成功',
  'retry_confirmation_required': confirmation,
  'retry_available': !running && !confirmation,
};

void main() {
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in PanelEnvironmentReceipt.actions) {
    for (final brightness in Brightness.values) {
      for (final size in [const Size(320, 640), const Size(900, 360)]) {
        testWidgets(
          '$action original vs current ${brightness.name} $size double text',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'environment')),
            );
            var originals = 0, current = 0;
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: store,
              client: panelMockClient((request) async {
                expect(request.method, 'GET');
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                expect(request.headers['x-fls-installation'], installationId);
                if (request.url.path.contains('/action-requests/')) {
                  originals++;
                  return environmentJson({
                    'ok': true,
                    'receipt': environmentReceipt(
                      action: action,
                      status: action == 'cancel'
                          ? 'accepted'
                          : action == 'confirm_stopped'
                          ? 'confirmed'
                          : 'succeeded',
                      code: action == 'cancel'
                          ? 'cancel_requested'
                          : action == 'confirm_stopped'
                          ? 'stop_acknowledged'
                          : 'exit_zero',
                      returnCode: {'cancel', 'confirm_stopped'}.contains(action)
                          ? null
                          : 0,
                    ),
                  });
                }
                expect(request.url.path, '/api/deps/install-log/${'a' * 32}');
                current++;
                return environmentJson(environmentJob());
              }),
            );
            addTearDown(api.close);
            final key = await mountScriptLayout(
              tester,
              size,
              brightness,
              PanelActionRecoveryView(
                manager: PanelActionRecoveryManager(api, store),
                onUnauthorized: (_) async {},
              ),
            );
            await pumpUntilFound(tester, find.byTooltip('查询原请求'));
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            await pumpUntilFound(tester, find.text('查询原请求结果'));
            expect(originals, 1);
            expect(current, 0);
            final result = find.text(switch (action) {
              'cancel' => '原取消请求已受理，进程是否停止需另行核对',
              'confirm_stopped' => '已保存原次停止确认，不代表安装成功',
              _ => '原安装或卸载进程已成功退出',
            });
            await revealScriptControl(tester, result);
            expectScriptTextUnclipped(tester, result);
            await captureScriptLayout(
              tester,
              key,
              'environment-recovery-$action-${brightness.name}-${size.width.toInt()}-original',
            );
            await tapScriptControl(tester, find.text('检查当前作业'));
            await pumpUntilFound(tester, find.text('当前作业日志，不能证明原安装成功'));
            expect(current, 1);
            expect(originals, 1);
            expect(find.text('结果未知'), findsOneWidget);
            expect(find.text('unknown'), findsNothing);
            expect(result, findsOneWidget);
            await revealScriptControl(tester, find.text('当前作业日志，不能证明原安装成功'));
            await captureScriptLayout(
              tester,
              key,
              'environment-recovery-$action-${brightness.name}-${size.width.toInt()}-current',
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final action in ['cancel', 'retry', 'confirm_stopped']) {
    testWidgets(
      'job $action lost reply exposes original query and never resubmits',
      (tester) async {
        var writes = 0;
        String? submitted;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: const SharedPanelActionStore(),
          client: panelMockClient((request) async {
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (request.url.path.endsWith('/action-capabilities')) {
              return environmentCapabilities();
            }
            if (request.method == 'POST') {
              writes++;
              final body = jsonDecode(request.body) as Map;
              submitted = body['request_id'] as String;
              expect(submitted, isNot('a' * 32));
              expect(body['record_result'], true);
              return environmentJson({
                'ok': false,
                'msg': 'lost environment reply',
              }, 503);
            }
            if (request.url.path.contains('/action-requests/')) {
              return environmentJson({
                'ok': true,
                'receipt': {
                  ...environmentReceipt(
                    action: action,
                    status: 'unknown',
                    code: 'interrupted',
                    returnCode: null,
                  ),
                  'request_id': submitted,
                },
              });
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
          MaterialApp(
            home: PanelInstallJobView(
              manager: PanelRuntimeDepsManager(api),
              installId: 'a' * 32,
              onUnauthorized: (_) async {},
            ),
          ),
        );
        final button = find.text(switch (action) {
          'cancel' => '取消作业',
          'retry' => '明确重试',
          _ => '确认进程已停止',
        });
        await pumpUntilFound(tester, button);
        await tapScriptControl(tester, button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(
          tester,
          find.text(switch (action) {
            'cancel' => '请求取消',
            'retry' => '确认重试',
            _ => '我已确认进程停止',
          }),
        );
        await pumpUntil(tester, () => writes == 1);
        await pumpUntilFound(tester, find.text('lost environment reply'));
        await tapScriptControl(tester, find.text('查询原请求结果'));
        await pumpUntilFound(tester, find.text('原操作结果仍未知'));
        expect(writes, 1);
        final saved = await tester.runAsync(
          () => const SharedPanelActionStore().load('https://fls.example'),
        );
        expect(saved!.single.requestId, submitted);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final action in ['cancel', 'retry']) {
    testWidgets(
      'legacy $action lost reply requires explicit read without replay',
      (tester) async {
        var writes = 0, queries = 0;
        String? submitted;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          client: panelMockClient((request) async {
            if (request.method == 'POST') {
              writes++;
              final body = jsonDecode(request.body) as Map;
              expect(body.containsKey('record_result'), false);
              submitted = body['request_id'] as String;
              return environmentJson({
                'ok': false,
                'msg': 'lost legacy reply',
              }, 503);
            }
            expect(request.method, 'GET');
            if (request.url.path.contains('/install-$action/')) {
              expect(
                request.url.path,
                '/api/deps/install-$action/${'a' * 32}/$submitted',
              );
              queries++;
            } else {
              expect(request.url.path, '/api/deps/install-log/${'a' * 32}');
            }
            return environmentJson(environmentJob(running: action == 'cancel'));
          }),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelInstallJobView(
              manager: PanelRuntimeDepsManager(api),
              installId: 'a' * 32,
              onUnauthorized: (_) async => fail('unexpected unauthorized'),
            ),
          ),
        );
        final button = find.text(action == 'cancel' ? '取消作业' : '明确重试');
        await pumpUntilFound(tester, button);
        await tapScriptControl(tester, button);
        await tester.pump(const Duration(milliseconds: 350));
        await tapScriptControl(
          tester,
          find.text(action == 'cancel' ? '请求取消' : '确认重试'),
        );
        await pumpUntilFound(tester, find.text('lost legacy reply'));
        expect(writes, 1);
        expect(queries, 0);
        expect(find.text('查询原请求结果'), findsNothing);
        await tapScriptControl(
          tester,
          find.text(action == 'cancel' ? '核对旧版取消请求' : '核对旧版重试请求'),
        );
        await pumpUntil(tester, () => queries == 1);
        expect(writes, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final current in [false, true]) {
    for (final interruption in ['background', 'replace', 'dispose']) {
      for (final status in [200, 401]) {
        testWidgets(
          '${current ? 'current' : 'original'} late$status after $interruption ignored',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'environment')),
            );
            final waiting = Completer<http.Response>();
            var reads = 0, unauthorized = 0;
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: store,
              client: panelMockClient((request) async {
                expect(request.method, 'GET');
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                reads++;
                return waiting.future;
              }),
            );
            addTearDown(api.close);
            final manager = ValueNotifier(PanelRuntimeDepsManager(api));
            addTearDown(manager.dispose);
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: ValueListenableBuilder<PanelRuntimeDepsManager>(
                    valueListenable: manager,
                    builder: (_, value, _) => PanelEnvironmentRecovery(
                      manager: value,
                      requestId: requestId,
                      expectedInstallation: installationId,
                      initialReceipt: current
                          ? PanelEnvironmentReceipt.fromJson(
                              environmentReceipt(),
                              requestId,
                            )
                          : null,
                      isCurrent: () => true,
                      onUnauthorized: (_) async => unauthorized++,
                    ),
                  ),
                ),
              ),
            );
            final button = find.text(current ? '检查当前作业' : '查询原请求结果');
            await tapScriptControl(tester, button);
            await pumpUntil(tester, () => reads == 1);
            if (interruption == 'background') {
              for (final state in [
                AppLifecycleState.inactive,
                AppLifecycleState.hidden,
                AppLifecycleState.paused,
              ]) {
                tester.binding.handleAppLifecycleStateChanged(state);
                await tester.pump();
              }
              expect(button, findsNothing);
              for (final state in [
                AppLifecycleState.hidden,
                AppLifecycleState.inactive,
                AppLifecycleState.resumed,
              ]) {
                tester.binding.handleAppLifecycleStateChanged(state);
                await tester.pump();
              }
            } else if (interruption == 'replace') {
              manager.value = PanelRuntimeDepsManager(api);
              await tester.pump();
            } else {
              await tester.pumpWidget(const SizedBox.shrink());
            }
            waiting.complete(
              status == 401
                  ? environmentJson({'ok': false}, 401)
                  : current
                  ? environmentJson(environmentJob())
                  : environmentJson({
                      'ok': true,
                      'receipt': environmentReceipt(),
                    }),
            );
            await tester.runAsync(
              () async => Future<void>.delayed(Duration.zero),
            );
            await tester.pump();
            expect(unauthorized, 0);
            expect(find.text('当前作业日志，不能证明原安装成功'), findsNothing);
            if (!current) expect(find.text('原安装或卸载进程已成功退出'), findsNothing);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}
