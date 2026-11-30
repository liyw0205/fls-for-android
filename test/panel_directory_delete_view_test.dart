import 'dart:async';

import 'package:fls_for_android/features/panel_directory_delete_view.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_directory_delete_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_directory_delete_test.dart';
import 'panel_script_rename_recovery_test.dart' show renameJson;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

Future<void> _background(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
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
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in [
    const Size(320, 640),
    const Size(640, 360),
    const Size(900, 800),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'directory preview and confirmation $size $brightness at double text',
        (tester) async {
          var posts = 0;
          final api = PanelApiClient(
            baseUrl: 'https://fls.example',
            actionStore: const SharedPanelActionStore(),
            client: panelMockClient((request) async {
              if (request.url.path.endsWith('/installation')) {
                return installationResponse();
              }
              if (request.url.path.endsWith('/capabilities')) {
                return renameJson({'ok': true, 'directory_delete': 1});
              }
              if (request.method == 'POST') posts++;
              return renameJson({'ok': true, 'preview': deletePreview()});
            }),
          );
          addTearDown(api.close);
          final key = await mountScriptLayout(
            tester,
            size,
            brightness,
            PanelDirectoryDeleteView(
              manager: PanelDirectoryDeleteManager(api),
              path: 'private/tree',
              onUnauthorized: (_) async {},
            ),
          );
          await pumpUntilFound(tester, find.text('关联任务'));
          await revealScriptControl(tester, find.text('删除目录'));
          expect(
            tester
                .widget<FilledButton>(find.widgetWithText(FilledButton, '删除目录'))
                .onPressed,
            isNull,
          );
          await captureScriptLayout(
            tester,
            key,
            'directory-preview-${size.width.toInt()}-${brightness.name}',
          );
          await tapScriptControl(tester, find.byType(CheckboxListTile));
          await tapScriptControl(tester, find.text('删除目录'));
          await pumpUntilFound(tester, find.text('确认删除'));
          await captureScriptLayout(
            tester,
            key,
            'directory-confirm-${size.width.toInt()}-${brightness.name}',
          );
          await tapScriptControl(tester, find.text('取消'));
          await tester.pumpAndSettle();
          expect(posts, 0);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'lost response queries original once and never repeats deletion',
    (tester) async {
      var posts = 0, currentReads = 0;
      String? submitted;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/installation')) return installationResponse();
          if (path.endsWith('/capabilities')) {
            return renameJson({'ok': true, 'directory_delete': 1});
          }
          if (path.endsWith('/preview')) {
            return renameJson({
              'ok': true,
              'preview': deletePreview()..['references'] = [],
            });
          }
          if (request.method == 'POST') {
            posts++;
            final rows = await const SharedPanelActionStore().load(apiPanel);
            submitted = rows.single.requestId;
            return renameJson({'ok': false, 'msg': 'reply lost'}, 503);
          }
          if (path.contains('/requests/')) {
            return renameJson({
              'ok': true,
              'receipt': deleteReceipt(
                id: submitted!,
                status: 'completed',
                deleted: 3,
                code: 'deleted',
              ),
            });
          }
          currentReads++;
          return renameJson({
            'ok': true,
            'job': deleteJob(
              id: submitted!,
              status: 'completed',
              deleted: 3,
              code: 'deleted',
            ),
          });
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelDirectoryDeleteView(
            manager: PanelDirectoryDeleteManager(api),
            path: 'private/tree',
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('删除目录'));
      await tapScriptControl(tester, find.text('删除目录'));
      await tapScriptControl(tester, find.text('确认删除'));
      await pumpUntilFound(tester, find.text('原次删除已完成'));
      await tapScriptControl(tester, find.text('查询原结果'));
      await pumpUntil(
        tester,
        () =>
            tester
                .widget<OutlinedButton>(
                  find.widgetWithText(OutlinedButton, '查询原结果'),
                )
                .onPressed !=
            null,
      );
      expect(posts, 1);
      expect(currentReads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'recovery reads only original; continuation needs fresh preview and new request',
    (tester) async {
      const store = SharedPanelActionStore();
      await tester.runAsync(
        () => store.add(actionRecord(kind: 'script_directory_delete')),
      );
      var live = 0, posts = 0, remaining = 0;
      String? continued;
      final api = PanelApiClient(
        baseUrl: apiPanel,
        actionStore: store,
        client: panelMockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/installation')) return installationResponse();
          if (path.endsWith('/capabilities')) {
            return renameJson({'ok': true, 'directory_delete': 1});
          }
          if (request.method == 'POST') {
            posts++;
            continued = (await store.load(
              apiPanel,
            )).firstWhere((row) => row.requestId != requestId).requestId;
            return renameJson({
              'ok': true,
              'receipt': deleteReceipt(
                id: continued!,
                jobId: requestId,
                action: 'continue',
              ),
            }, 202);
          }
          if (path.contains('/requests/')) {
            final next = path.endsWith(continued ?? 'no-next');
            return renameJson({
              'ok': true,
              'receipt': deleteReceipt(
                id: next ? continued! : requestId,
                jobId: requestId,
                action: next ? 'continue' : 'delete',
                status: next ? 'completed' : 'partial',
                deleted: next ? 3 : 1,
                code: next ? 'deleted' : 'attempt_limit',
              ),
            });
          }
          if (path.endsWith('/remaining-preview')) {
            remaining++;
            return renameJson({
              'ok': true,
              'preview': deletePreview(remaining: true)..['job_id'] = requestId,
            });
          }
          live++;
          final job = deleteJob(
            id: requestId,
            status: posts == 0 ? 'partial' : 'completed',
            deleted: posts == 0 ? 1 : 3,
            code: posts == 0 ? 'attempt_limit' : 'deleted',
          );
          if (continued != null) job['request_id'] = continued;
          return renameJson({'ok': true, 'job': job});
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelDirectoryDeleteView(
            manager: PanelDirectoryDeleteManager(api),
            requestId: requestId,
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('原次删除部分完成'));
      expect(live, 0);
      expect(posts, 0);
      expect(remaining, 0);
      await tapScriptControl(tester, find.text('核对当前作业'));
      await pumpUntilFound(tester, find.text('核对剩余范围'));
      await pumpUntil(
        tester,
        () =>
            tester
                .widget<OutlinedButton>(
                  find.widgetWithText(OutlinedButton, '核对剩余范围'),
                )
                .onPressed !=
            null,
      );
      await tapScriptControl(tester, find.text('核对剩余范围'));
      await pumpUntilFound(tester, find.text('剩余删除范围'));
      await tapScriptControl(tester, find.byType(CheckboxListTile));
      await tapScriptControl(tester, find.text('继续删除'));
      await tapScriptControl(tester, find.text('确认删除'));
      await pumpUntilFound(tester, find.text('原次删除已完成'));
      expect(posts, 1);
      expect(remaining, 1);
      expect(continued, isNot(requestId));
      String? originalStatus;
      unawaited(
        PanelDirectoryDeleteManager(api)
            .original(requestId, installationId)
            .then((receipt) => originalStatus = receipt.status),
      );
      await pumpUntil(tester, () => originalStatus != null);
      expect(originalStatus, 'partial');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'background clears preview and ignores its delayed unauthorized reply',
    (tester) async {
      final entered = Completer<void>(), release = Completer<void>();
      var denied = 0;
      final api = PanelApiClient(
        baseUrl: apiPanel,
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.url.path.endsWith('/capabilities')) {
            return renameJson({'ok': true, 'directory_delete': 1});
          }
          entered.complete();
          await release.future;
          return renameJson({'ok': false}, 401);
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelDirectoryDeleteView(
            manager: PanelDirectoryDeleteManager(api),
            path: 'private/tree',
            onUnauthorized: (_) async {
              denied++;
            },
          ),
        ),
      );
      await pumpUntil(tester, () => entered.isCompleted);
      await _background(tester);
      release.complete();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('页面已暂停'), findsOneWidget);
      expect(denied, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await _resume(tester);
    },
  );
}

const apiPanel = 'https://fls.example';
