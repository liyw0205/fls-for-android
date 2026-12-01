import 'dart:async';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_source_recovery_test.dart';
import 'panel_backup_original_view_test.dart'
    show backgroundBackupView, resumeBackupView;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

Future<void> saveSourceIdentity() => const SharedPanelActionStore()
    .add(
      PanelActionRecord(
        panelId: sourcePanel,
        installationId: installationId,
        kind: 'source_job',
        requestId: requestId,
        createdAt: DateTime.utc(2026, 12, 1),
      ),
    )
    .then((_) {});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final brightness in Brightness.values) {
    for (final size in [const Size(320, 640), const Size(900, 360)]) {
      for (final status in ['succeeded', 'unknown', 'legacy']) {
        testWidgets('source original $status ${brightness.name} $size', (
          tester,
        ) async {
          await saveSourceIdentity();
          var requests = 0;
          final api = sourceApi((request) async {
            requests++;
            expect(request.method, 'GET');
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            expect(
              request.url.path,
              '/prefix/api/about/native/source-jobs/$requestId',
            );
            final row = recoveredSourceJob(
              status: status == 'succeeded' ? 'succeeded' : 'unknown',
            );
            if (status == 'legacy') row.remove('checkpoint');
            return sourceJson({'ok': true, 'job': row});
          });
          addTearDown(api.close);
          final key = await mountScriptLayout(
            tester,
            size,
            brightness,
            PanelActionRecoveryView(
              manager: PanelActionRecoveryManager(
                api,
                const SharedPanelActionStore(),
              ),
              onUnauthorized: (_) async => fail('unexpected unauthorized'),
            ),
          );
          await pumpUntilFound(tester, find.text('源码刷新与切换'));
          expect(requests, 0);
          await tapScriptControl(tester, find.byTooltip('查询原请求'));
          await pumpUntilFound(tester, find.text('已读取原作业记录'));
          final label = status == 'succeeded'
              ? '已保存阶段：操作已完成'
              : status == 'legacy'
              ? '旧版面板未提供独立持久阶段'
              : '已保存阶段：请求已受理';
          await revealScriptControl(tester, find.text(label));
          expectScriptTextUnclipped(tester, find.text(label));
          await captureScriptLayout(
            tester,
            key,
            'source-original-$status-${brightness.name}-${size.width.toInt()}-stage',
          );
          await revealScriptControl(tester, find.text('运行版本尚未由此记录确认'));
          expectScriptTextUnclipped(tester, find.text('运行版本尚未由此记录确认'));
          await captureScriptLayout(
            tester,
            key,
            'source-original-$status-${brightness.name}-${size.width.toInt()}-result',
          );
          expect(find.text('已读取最终回执'), findsNothing);
          expect(requests, 2);
          expect(
            (await const SharedPanelActionStore().load(sourcePanel)),
            hasLength(1),
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  for (final boundary in ['replace', 'background', 'cover', 'dispose']) {
    for (final status in [200, 401]) {
      testWidgets(
        'source query late $status after $boundary does not leak result or logout',
        (tester) async {
          await saveSourceIdentity();
          final pending = Completer<http.Response>();
          var queries = 0, unauthorized = 0;
          final api = sourceApi((request) async {
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            queries++;
            return pending.future;
          });
          addTearDown(api.close);
          final second = sourceApi(
            (_) async => throw StateError('replacement must remain idle'),
          );
          addTearDown(second.close);
          final navigator = GlobalKey<NavigatorState>();
          Widget page(PanelActionRecoveryManager manager) => MaterialApp(
            navigatorKey: navigator,
            home: PanelActionRecoveryView(
              manager: manager,
              onUnauthorized: (_) async => unauthorized++,
            ),
          );
          await tester.pumpWidget(
            page(
              PanelActionRecoveryManager(api, const SharedPanelActionStore()),
            ),
          );
          await pumpUntilFound(tester, find.text('源码刷新与切换'));
          await tester.tap(find.byTooltip('查询原请求'));
          await pumpUntil(tester, () => queries == 1);
          switch (boundary) {
            case 'replace':
              await tester.pumpWidget(
                page(
                  PanelActionRecoveryManager(
                    second,
                    const SharedPanelActionStore(),
                  ),
                ),
              );
            case 'background':
              backgroundBackupView(tester);
              await tester.pump();
            case 'cover':
              unawaited(
                navigator.currentState!.push<void>(
                  MaterialPageRoute(
                    builder: (_) => const Scaffold(body: Text('covered')),
                  ),
                ),
              );
              await tester.pumpAndSettle();
            case 'dispose':
              await tester.pumpWidget(const SizedBox.shrink());
          }
          pending.complete(
            sourceJson(
              status == 200
                  ? {'ok': true, 'job': recoveredSourceJob()}
                  : {'ok': false},
              status,
            ),
          );
          await tester.pumpAndSettle();
          expect(unauthorized, 0);
          expect(find.text('已读取原作业记录'), findsNothing);
          expect(
            (await const SharedPanelActionStore().load(sourcePanel)),
            hasLength(1),
          );
          expect(tester.takeException(), isNull);
          if (boundary == 'background') {
            await resumeBackupView(tester);
          }
        },
      );
    }
  }
}
