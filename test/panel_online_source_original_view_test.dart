import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_online_source_operation_view.dart';
import 'package:fls_for_android/models/panel_online_source_receipt.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_online_scripts_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show installationResponse, requestId;
import 'panel_control_recovery_test.dart'
    show recoveryControlApi, controlJson, controlPanel;
import 'panel_online_source_recovery_test.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';
import 'panel_online_source_manager_test.dart' show submitManagedSource;
import 'panel_online_source_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in PanelOnlineSourceReceipt.actions) {
    for (final unknown in [false, true]) {
      for (final brightness in Brightness.values) {
        for (final size in [const Size(320, 640), const Size(900, 360)]) {
          final name =
              'source-original-$action-${unknown ? 'unknown' : 'recorded'}-${brightness.name}-${size.width.toInt()}';
          testWidgets('$name uses only original GET with large text', (
            tester,
          ) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(() => store.add(sourceRecord()));
            final calls = <String>[];
            final row = {
              ...sourceReceipt(action),
              if (unknown) ...{
                'state': 'unknown',
                'status': 'unknown',
                'code': 'interrupted',
              },
            };
            final original = PanelOnlineSourceReceipt.fromJson(row, requestId);
            final api = recoveryControlApi((request) async {
              calls.add('${request.method} ${request.url.path}');
              expect(request.method, 'GET');
              if (request.url.path.endsWith('/installation')) {
                return installationResponse();
              }
              expect(
                request.url.path,
                '/prefix/api/online-scripts/source-action-requests/$requestId',
              );
              return controlJson({'ok': true, 'receipt': row});
            });
            addTearDown(api.close);
            final key = await mountScriptLayout(
              tester,
              size,
              brightness,
              PanelActionRecoveryView(
                manager: PanelActionRecoveryManager(api, store),
                onUnauthorized: (_) async => fail('unexpected logout'),
              ),
            );
            await pumpUntilFound(tester, find.text('脚本源管理'));
            expect(calls, isEmpty);
            await tapScriptControl(tester, find.byTooltip('查询原请求'));
            await pumpUntilFound(tester, find.text(original.resultLabel));
            expect(find.text(original.actionLabel), findsOneWidget);
            expect(find.text(original.explanation), findsOneWidget);
            expect(find.text('已读取原源管理回执'), findsOneWidget);
            expect(find.text('原操作已保存'), findsNothing);
            expect(calls, [
              'GET /prefix/api/about/native/installation',
              'GET /prefix/api/online-scripts/source-action-requests/$requestId',
            ]);
            await revealScriptControl(tester, find.text(original.explanation));
            await captureScriptLayout(tester, key, name);
            expect(
              await tester.runAsync(() => store.load(controlPanel)),
              hasLength(1),
            );
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          });
          final operationName =
              'source-operation-$action-${unknown ? 'unknown' : 'recorded'}-${brightness.name}-${size.width.toInt()}';
          testWidgets('$operationName displays the production result page', (
            tester,
          ) async {
            var writes = 0;
            final api = recoveryControlApi((request) async {
              final protocol = sourceProtocolRead(request);
              if (protocol != null) return protocol;
              expect(request.method, action == 'source_save' ? 'PUT' : 'POST');
              writes++;
              return unknown
                  ? controlJson({'ok': false}, 503)
                  : controlJson({
                      'ok': true,
                      'receipt': sourceResult(action, requestId),
                    });
            });
            addTearDown(api.close);
            final manager = PanelOnlineScriptsManager(api);
            final key = await mountScriptLayout(
              tester,
              size,
              brightness,
              PanelOnlineSourceOperationView(
                manager: manager,
                requestId: requestId,
                onUnauthorized: (_) async => fail('Unexpected logout'),
                submit: (check) =>
                    submitManagedSource(manager, action, beforeDispatch: check),
                currentViewBuilder: (_) => const Scaffold(),
              ),
            );
            final original = PanelOnlineSourceReceipt.fromJson(
              sourceResult(action, requestId),
              requestId,
            );
            await pumpUntilFound(
              tester,
              find.text(unknown ? '原源管理操作结果仍未知' : original.resultLabel),
            );
            expect(writes, 1);
            await revealScriptControl(tester, find.text('查询原操作结果'));
            await captureScriptLayout(tester, key, operationName);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          });
        }
      }
    }
  }

  for (final status in [404, 503]) {
    testWidgets(
      'original source $status preserves unknown without querying current cache',
      (tester) async {
        const store = SharedPanelActionStore();
        await tester.runAsync(() => store.add(sourceRecord()));
        final calls = <String>[];
        final api = recoveryControlApi((request) async {
          calls.add('${request.method} ${request.url.path}');
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          expect(
            request.url.path,
            '/prefix/api/online-scripts/source-action-requests/$requestId',
          );
          return controlJson({
            'ok': false,
            'msg': 'original source unavailable',
          }, status);
        });
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelActionRecoveryView(
              manager: PanelActionRecoveryManager(api, store),
              onUnauthorized: (_) async => fail('unexpected logout'),
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('脚本源管理'));
        await tester.tap(find.byTooltip('查询原请求'));
        await pumpUntilFound(
          tester,
          find.text(
            status == 404
                ? '未找到原回执，操作结果仍未知，请核对面板状态'
                : 'original source unavailable',
          ),
        );
        expect(find.text('已读取原源管理回执'), findsNothing);
        expect(find.text('待核对'), findsOneWidget);
        expect(calls, hasLength(2));
        expect(
          await tester.runAsync(() => store.load(controlPanel)),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
