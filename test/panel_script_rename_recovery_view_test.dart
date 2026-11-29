import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_script_files_view.dart';
import 'package:fls_for_android/features/panel_script_rename_recovery_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_script_files_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_script_rename_recovery_test.dart';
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
  testWidgets(
    'recorded prewrite rejection can return without a current operation or replay',
    (tester) async {
      const store = SharedPanelActionStore();
      await tester.runAsync(
        () => store.add(actionRecord(kind: 'script_rename')),
      );
      var posts = 0, liveReads = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.method == 'POST') posts++;
          if (!request.url.path.contains('/script-rename-actions/requests/')) {
            liveReads++;
          }
          return renameJson({
            'ok': true,
            'receipt': renameReceipt(
              saved: false,
              reload: 'not_attempted',
              code: 'rename_revision_conflict',
            ),
          });
        }),
      );
      addTearDown(api.close);
      bool? completed;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                completed = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => PanelScriptRenameRecoveryView(
                      manager: PanelScriptFilesManager(api),
                      requestId: requestId,
                      onUnauthorized: (_) async {},
                    ),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tapScriptControl(tester, find.text('open'));
      await pumpUntilFound(tester, find.text('原请求未执行写入'));
      await tapScriptControl(tester, find.text('返回文件列表'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(completed, true);
      expect(posts, 0);
      expect(liveReads, 0);
      expect(
        (await tester.runAsync(() => store.load(api.panelId)))!,
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    },
  );
  for (final legacy in [false, true]) {
    testWidgets(
      'lost initial reply and current404 never repeat rename on ${legacy ? 'old' : 'new'} backend',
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
              return renameJson({
                'ok': !legacy,
                'script_rename_receipts': 1,
              }, legacy ? 404 : 200);
            }
            if (request.url.path.endsWith('/tree')) {
              return renameJson({
                'ok': true,
                'path': '',
                'parent': null,
                'page': 1,
                'pages': 1,
                'total': 1,
                'limit': 50,
                'items': [
                  {
                    'name': 'demo.py',
                    'path': 'demo.py',
                    'kind': 'file',
                    'size_bytes': 4,
                    'modified_at': '',
                  },
                ],
              });
            }
            if (request.url.path.endsWith('/preview')) {
              return renameJson({
                'ok': true,
                'preview': {
                  'source': 'demo.py',
                  'destination': 'renamed.py',
                  'revision': 'a' * 64,
                  'references': [],
                },
              });
            }
            if (request.method == 'POST') {
              posts++;
              return renameJson({'ok': false}, 503);
            }
            return renameJson({'ok': false}, 404);
          }),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelScriptFilesView(
              manager: PanelScriptFilesManager(api),
              onUnauthorized: (_) async {},
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('demo.py'));
        await tapScriptControl(tester, find.byTooltip('文件操作'));
        await tapScriptControl(tester, find.text('重命名'));
        await tester.enterText(find.byType(TextField).last, 'renamed.py');
        await tapScriptControl(tester, find.text('检查引用'));
        await pumpUntilFound(tester, find.text('确认改名'));
        await tapScriptControl(tester, find.text('确认改名'));
        await pumpUntilFound(tester, find.text('改名与恢复'));
        if (legacy) {
          await tapScriptControl(tester, find.text('检查当前状态'));
        } else {
          await pumpUntilFound(tester, find.textContaining('未找到原回执'));
          expect(find.text('检查当前状态'), findsOneWidget);
        }
        await tester.pump(const Duration(milliseconds: 400));
        expect(posts, 1);
        expect(find.text('继续完成'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(360, 640),
      const Size(900, 360),
      const Size(1280, 720),
    ]) {
      testWidgets(
        'rename recovery ${brightness.name} $size double text has distinct read and write controls',
        (tester) async {
          const store = SharedPanelActionStore();
          await tester.runAsync(
            () => store.add(actionRecord(kind: 'script_rename')),
          );
          var writes = 0, liveReads = 0, receiptReads = 0;
          final api = PanelApiClient(
            baseUrl: 'https://fls.example',
            actionStore: store,
            client: panelMockClient((request) async {
              if (request.url.path.endsWith('/installation')) {
                return installationResponse();
              }
              if (request.method != 'GET') writes++;
              expect(request.headers['x-fls-installation'], installationId);
              if (request.url.path.contains(
                '/script-rename-actions/requests/',
              )) {
                receiptReads++;
                return renameJson({
                  'ok': true,
                  'receipt': renameReceipt(
                    state: 'unknown',
                    saved: null,
                    reload: 'unknown',
                    code: 'interrupted',
                  ),
                });
              }
              liveReads++;
              return renameJson({'ok': true, 'operation': renameOperation()});
            }),
          );
          addTearDown(api.close);
          final key = await mountScriptLayout(
            tester,
            size,
            brightness,
            PanelScriptRenameRecoveryView(
              manager: PanelScriptFilesManager(api),
              requestId: requestId,
              onUnauthorized: (_) async {},
            ),
          );
          await pumpUntilFound(tester, find.text('原请求结果仍未知'));
          expect(liveReads, 0);
          await captureScriptLayout(
            tester,
            key,
            'rename-original-${brightness.name}-${size.width.toInt()}',
          );
          await tapScriptControl(tester, find.text('检查当前状态'));
          await pumpUntil(
            tester,
            () =>
                liveReads == 1 &&
                find.byType(LinearProgressIndicator).evaluate().isEmpty,
          );
          await revealScriptControl(tester, find.text('任务引用已保存，调度器待恢复'));
          expect(find.text('任务引用已保存，调度器待恢复'), findsOneWidget);
          await revealScriptControl(tester, find.text('重载调度器'));
          await captureScriptLayout(
            tester,
            key,
            'rename-inspect-${brightness.name}-${size.width.toInt()}',
          );
          for (final action in ['继续完成', '回滚改名', '重载调度器']) {
            await tapScriptControl(tester, find.text(action));
            await pumpUntilFound(tester, find.text('确认$action'));
            await tapScriptControl(tester, find.text('取消'));
            await tester.pump(const Duration(milliseconds: 350));
          }
          expect(writes, 0);
          expect(liveReads, 1);
          expect(receiptReads, 1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final action in ['resume', 'rollback', 'reload']) {
    testWidgets(
      '$action confirms a fresh indexed request and queries it after lost response',
      (tester) async {
        const store = SharedPanelActionStore();
        await tester.runAsync(
          () => store.add(actionRecord(kind: 'script_rename')),
        );
        final posts = <Map>[];
        final queries = <String>[];
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (request.url.path.endsWith('/capabilities')) {
              return renameJson({'ok': true, 'script_rename_receipts': 1});
            }
            if (request.method == 'POST') {
              final body = jsonDecode(request.body) as Map;
              expect(
                (await store.load(
                  'https://fls.example',
                )).any((r) => r.requestId == body['request_id']),
                true,
              );
              posts.add(body);
              return renameJson({'ok': false, 'msg': 'reply lost'}, 503);
            }
            expect(request.headers['x-fls-installation'], installationId);
            if (request.url.path.contains('/script-rename-actions/requests/')) {
              final id = request.url.pathSegments.last;
              queries.add(id);
              return renameJson({
                'ok': true,
                'receipt': renameReceipt(
                  id: id,
                  action: posts.isEmpty ? 'resume' : action,
                ),
              });
            }
            return renameJson({'ok': true, 'operation': renameOperation()});
          }),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelScriptRenameRecoveryView(
              manager: PanelScriptFilesManager(api),
              requestId: requestId,
              onUnauthorized: (_) async {},
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('原次文件和任务引用已保存'));
        await tapScriptControl(tester, find.text('检查当前状态'));
        await pumpUntilFound(tester, find.text('重载调度器'));
        final label = renameRecoveryActionLabel(action);
        await tapScriptControl(tester, find.text(label));
        await pumpUntilFound(tester, find.text('确认$label'));
        expect(posts, isEmpty);
        await tapScriptControl(
          tester,
          find.widgetWithText(FilledButton, label),
        );
        await pumpUntil(tester, () => queries.length == 2);
        await pumpUntilFound(tester, find.text('原次调度器重载已完成'));
        expect(posts, hasLength(1));
        expect(posts.single['action'], action);
        expect(posts.single['request_id'], isNot(requestId));
        expect(posts.single['request_id'], isNot(renameOperationId));
        expect(queries, [requestId, posts.single['request_id']]);
        expect(find.text('任务引用已保存，调度器待恢复'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final phase in ['query', 'inspect', 'recover']) {
    for (final interruption in ['background', 'replace', 'dispose']) {
      for (final status in [200, 401]) {
        testWidgets(
          '$phase late$status after $interruption has no stale effects',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'script_rename')),
            );
            final entered = Completer<void>(), release = Completer<void>();
            var unauthorized = 0, writes = 0;
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: store,
              client: panelMockClient((request) async {
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                if (request.url.path.endsWith('/capabilities')) {
                  return renameJson({'ok': true, 'script_rename_receipts': 1});
                }
                final isReceipt = request.url.path.contains(
                  '/script-rename-actions/requests/',
                );
                final match = phase == 'query'
                    ? isReceipt
                    : phase == 'inspect'
                    ? !isReceipt && request.method == 'GET'
                    : request.method == 'POST';
                if (request.method == 'POST') writes++;
                if (match && !entered.isCompleted) {
                  entered.complete();
                  await release.future;
                  if (status == 401) {
                    return renameJson({'ok': false, 'msg': 'stale401'}, 401);
                  }
                }
                return renameJson({
                  'ok': true,
                  if (isReceipt)
                    'receipt': renameReceipt()
                  else
                    'operation': renameOperation(),
                });
              }),
            );
            addTearDown(api.close);
            final manager = PanelScriptFilesManager(api);
            Widget home(PanelScriptFilesManager value) => MaterialApp(
              home: PanelScriptRenameRecoveryView(
                manager: value,
                requestId: requestId,
                onUnauthorized: (_) async {
                  unauthorized++;
                },
              ),
            );
            await tester.pumpWidget(home(manager));
            if (phase != 'query') {
              await pumpUntilFound(tester, find.text('原次文件和任务引用已保存'));
              await tapScriptControl(tester, find.text('检查当前状态'));
              if (phase == 'recover') {
                await pumpUntilFound(tester, find.text('继续完成'));
                await tapScriptControl(tester, find.text('继续完成'));
                await tapScriptControl(
                  tester,
                  find.widgetWithText(FilledButton, '继续完成'),
                );
              }
            }
            await pumpUntil(tester, () => entered.isCompleted);
            if (interruption == 'background') {
              await _background(tester);
              expect(find.textContaining('private/source.py'), findsNothing);
              await _resume(tester);
            } else if (interruption == 'replace') {
              final other = PanelApiClient(
                baseUrl: 'https://other.example',
                actionStore: store,
                client: panelMockClient(
                  (_) async => renameJson({'ok': false}, 404),
                ),
              );
              addTearDown(other.close);
              await tester.pumpWidget(home(PanelScriptFilesManager(other)));
            } else {
              await tester.pumpWidget(
                const MaterialApp(home: Text('replacement')),
              );
            }
            release.complete();
            await tester.pump(const Duration(milliseconds: 100));
            await tester.pump(const Duration(milliseconds: 400));
            expect(unauthorized, 0);
            expect(writes, phase == 'recover' ? 1 : 0);
            expect(find.textContaining('private/source.py'), findsNothing);
            expect(find.text('stale401'), findsNothing);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final action in ['resume', 'rollback', 'reload']) {
    testWidgets(
      '$action confirmation expires across background and needs another inspection',
      (tester) async {
        const store = SharedPanelActionStore();
        await tester.runAsync(
          () => store.add(actionRecord(kind: 'script_rename')),
        );
        var posts = 0;
        final api = PanelApiClient(
          baseUrl: 'https://fls.example',
          actionStore: store,
          client: panelMockClient((request) async {
            if (request.url.path.endsWith('/installation')) {
              return installationResponse();
            }
            if (request.method == 'POST') posts++;
            return renameJson({
              'ok': true,
              if (request.url.path.contains('/script-rename-actions/requests/'))
                'receipt': renameReceipt()
              else
                'operation': renameOperation(),
            });
          }),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            home: PanelScriptRenameRecoveryView(
              manager: PanelScriptFilesManager(api),
              requestId: requestId,
              onUnauthorized: (_) async {},
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('原次文件和任务引用已保存'));
        await tapScriptControl(tester, find.text('检查当前状态'));
        final label = renameRecoveryActionLabel(action);
        await pumpUntilFound(tester, find.text(label));
        await tapScriptControl(tester, find.text(label));
        await _background(tester);
        expect(find.textContaining('private/source.py'), findsNothing);
        await _resume(tester);
        await tapScriptControl(
          tester,
          find.widgetWithText(FilledButton, label),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(posts, 0);
        expect(find.text('任务引用已保存，调度器待恢复'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'unified records opens native recovery and only explicit inspect reads live state',
    (tester) async {
      const store = SharedPanelActionStore();
      await tester.runAsync(
        () => store.add(actionRecord(kind: 'script_rename')),
      );
      var liveReads = 0, writes = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: store,
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          if (request.method != 'GET') writes++;
          if (request.url.path.contains('/script-rename-actions/requests/')) {
            return renameJson({'ok': true, 'receipt': renameReceipt()});
          }
          liveReads++;
          return renameJson({'ok': true, 'operation': renameOperation()});
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelActionRecoveryView(
            manager: PanelActionRecoveryManager(api, store),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('改名与恢复操作'));
      await tapScriptControl(tester, find.byTooltip('查询原请求'));
      await pumpUntilFound(tester, find.text('查看改名与恢复'));
      await tapScriptControl(tester, find.text('查看改名与恢复'));
      await pumpUntilFound(tester, find.text('原次文件和任务引用已保存').last);
      expect(liveReads, 0);
      await tapScriptControl(tester, find.text('检查当前状态'));
      await pumpUntil(tester, () => liveReads == 1);
      expect(writes, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
