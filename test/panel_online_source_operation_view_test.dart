import 'dart:async';

import 'package:fls_for_android/features/panel_online_script_admin_view.dart';
import 'package:fls_for_android/features/panel_online_source_operation_view.dart';
import 'package:fls_for_android/services/panel_online_scripts_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart' show requestId;
import 'panel_control_recovery_test.dart' show recoveryControlApi, controlJson;
import 'panel_online_source_manager_test.dart' show submitManagedSource;
import 'panel_online_source_test_support.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart' show tapScriptControl;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final action in sourceActions) {
    testWidgets(
      '$action lost reply only queries original and explicitly opens current',
      (tester) async {
        var writes = 0, originalReads = 0, opens = 0;
        final api = recoveryControlApi((request) async {
          final protocol = sourceProtocolRead(request);
          if (protocol != null) return protocol;
          if (request.method != 'GET') {
            writes++;
            return controlJson({'ok': false}, 503);
          }
          expect(
            request.url.path,
            '/prefix/api/online-scripts/source-action-requests/$requestId',
          );
          originalReads++;
          return controlJson({
            'ok': true,
            'receipt': sourceResult(action, requestId),
          });
        });
        addTearDown(api.close);
        final manager = PanelOnlineScriptsManager(api);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelOnlineSourceOperationView(
              manager: manager,
              requestId: requestId,
              onUnauthorized: (_) async => fail('Unexpected logout'),
              submit: (check) =>
                  submitManagedSource(manager, action, beforeDispatch: check),
              currentViewBuilder: (_) {
                opens++;
                return const Scaffold(body: Text('explicit current view'));
              },
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('原源管理操作结果仍未知'));
        expect(writes, 1);
        expect(originalReads, 0);
        expect(opens, 0);
        await tapScriptControl(tester, find.text('查询原操作结果'));
        await pumpUntil(tester, () => originalReads == 1);
        await pumpUntilFound(
          tester,
          find.textContaining('原', findRichText: false),
        );
        expect(writes, 1);
        expect(opens, 0);
        await tapScriptControl(tester, find.text('打开当前刷新'));
        await pumpUntilFound(tester, find.text('explicit current view'));
        expect(opens, greaterThan(0));
        expect(writes, 1);
        expect(tester.takeException(), isNull);
      },
    );

    for (final status in [200, 401]) {
      testWidgets(
        '$action ignores covered late $status and preserves the session',
        (tester) async {
          final release = Completer<void>();
          var sent = false, unauthorized = 0;
          final api = recoveryControlApi((request) async {
            final protocol = sourceProtocolRead(request);
            if (protocol != null) return protocol;
            sent = true;
            await release.future;
            return controlJson({
              'ok': status == 200,
              'receipt': sourceResult(action, requestId),
            }, status);
          });
          addTearDown(api.close);
          final manager = PanelOnlineScriptsManager(api);
          final nav = GlobalKey<NavigatorState>();
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: nav,
              home: PanelOnlineSourceOperationView(
                manager: manager,
                requestId: requestId,
                onUnauthorized: (_) async {
                  unauthorized++;
                },
                submit: (check) =>
                    submitManagedSource(manager, action, beforeDispatch: check),
              ),
            ),
          );
          await pumpUntil(tester, () => sent);
          unawaited(
            nav.currentState!.push<void>(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('cover')),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          release.complete();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          expect(unauthorized, 0);
          expect(manager.sourceReceiptFor(requestId), isNull);
          expect(api.sessionCredentials.cookie, isNotEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'source editor preserves the draft and blocks repeat PUT after loss',
    (tester) async {
      var writes = 0, reads = 0;
      final api = recoveryControlApi((request) async {
        final protocol = sourceProtocolRead(request);
        if (protocol != null) return protocol;
        if (request.method == 'GET') {
          reads++;
          return controlJson({
            'ok': true,
            'json_text': '[]',
            'cache_revision': 'f' * 64,
          });
        }
        writes++;
        return controlJson({'ok': false}, 503);
      });
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PanelOnlineScriptSourceEditorView(
              manager: PanelOnlineScriptsManager(api),
              onUnauthorized: (_) async {},
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => tester.widget<TextField>(find.byType(TextField)).enabled == true,
      );
      final controller = tester
          .widget<TextField>(find.byType(TextField))
          .controller!;
      controller.text = '[{"id":"draft"}]';
      await tapScriptControl(tester, find.text('保存'));
      await pumpUntilFound(tester, find.text('原源管理操作结果仍未知'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(controller.text, '[{"id":"draft"}]');
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
            .onPressed,
        isNull,
      );
      expect(writes, 1);
      expect(reads, 1);
      expect(find.text('查询原操作结果'), findsOneWidget);
    },
  );

  for (final target in ['source', 'refresh-options']) {
    for (final status in [200, 401]) {
      testWidgets('switching tabs rejects late $status from $target', (
        tester,
      ) async {
        final release = Completer<void>();
        var reached = false, unauthorized = 0;
        final api = recoveryControlApi((request) async {
          if (request.url.path.endsWith('/$target')) {
            reached = true;
            await release.future;
            return controlJson({
              'ok': status == 200,
              'json_text': '[]',
              'cache_revision': 'f' * 64,
              'proxies': [],
            }, status);
          }
          return controlJson({'ok': true, 'items': [], 'proxies': []});
        });
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelOnlineScriptAdminView(
              manager: PanelOnlineScriptsManager(api),
              onUnauthorized: (_) async {
                unauthorized++;
              },
            ),
          ),
        );
        if (target == 'source') {
          await tester.tap(find.text('源 JSON'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
        }
        await pumpUntil(tester, () => reached);
        await tester.tap(find.text(target == 'source' ? '源同步' : '源 JSON'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        release.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        expect(unauthorized, 0);
        expect(api.sessionCredentials.cookie, isNotEmpty);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
