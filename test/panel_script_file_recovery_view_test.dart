import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_script_files_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_script_files_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationResponse, requestId;
import 'panel_script_file_recovery_test.dart' show scriptFileReceipt;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

http.Response _json(Object? value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);
Map<String, Object?> _file() => {
  'path': 'demo.py',
  'name': 'demo.py',
  'content': 'private draft',
  'revision': 'a' * 64,
  'size_bytes': 13,
  'modified_at': '',
};
http.Response _read(http.Request request) {
  if (request.url.path.endsWith('/tree')) {
    return _json({
      'ok': true,
      'path': '',
      'parent': null,
      'page': 1,
      'pages': 1,
      'total': 1,
      'limit': 50,
      'items': [
        {..._file(), 'kind': 'file'},
      ],
    });
  }
  if (request.url.path.endsWith('/preview')) {
    return _json({
      'ok': true,
      'preview': {
        'kind': 'file',
        'path': 'demo.py',
        'revision': 'b' * 64,
        'size_bytes': 13,
        'references': [],
      },
    });
  }
  return _json({'ok': true, 'file': _file()});
}

Future<void> _begin(WidgetTester tester, String action) async {
  await pumpUntilFound(tester, find.text('demo.py'));
  if (action == 'edit') {
    await tapScriptControl(tester, find.text('demo.py'));
    await pumpUntilFound(tester, find.byTooltip('保存文件'));
    await pumpUntil(
      tester,
      () =>
          tester
              .widget<IconButton>(
                find.byWidgetPredicate(
                  (widget) => widget is IconButton && widget.tooltip == '保存文件',
                ),
              )
              .onPressed !=
          null,
    );
    await tapScriptControl(tester, find.byTooltip('保存文件'));
  } else if (action == 'delete') {
    await tapScriptControl(tester, find.byTooltip('文件操作'));
    await tapScriptControl(tester, find.text('删除文件'));
    await pumpUntilFound(tester, find.text('删除 demo.py'));
    await tapScriptControl(tester, find.widgetWithText(FilledButton, '删除文件'));
  } else {
    await tapScriptControl(tester, find.byTooltip('新建文件或目录'));
    await pumpUntilFound(tester, find.text('新建脚本项目'));
    if (action == 'create_directory') {
      await tapScriptControl(
        tester,
        find.byType(DropdownButtonFormField<String>),
      );
      await tapScriptControl(tester, find.text('文件夹').last);
    }
    await tester.enterText(find.byType(TextField).last, 'new.py');
    await tapScriptControl(tester, find.text('创建'));
  }
}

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
  for (final surface in ['records', 'edit', 'create_file', 'delete']) {
    for (final brightness in Brightness.values) {
      for (final size in [
        const Size(320, 640),
        const Size(360, 640),
        const Size(900, 360),
        const Size(1280, 720),
      ]) {
        testWidgets(
          '$surface file receipt ${brightness.name} $size at double text size',
          (tester) async {
            const store = SharedPanelActionStore();
            var id = requestId;
            var writes = 0, fileReads = 0;
            if (surface == 'records') {
              await tester.runAsync(
                () => store.add(actionRecord(kind: 'script_file')),
              );
            }
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: store,
              client: panelMockClient((request) async {
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                if (request.url.path.endsWith('/capabilities')) {
                  return _json({'ok': true, 'script_file_receipts': 1});
                }
                if (request.method != 'GET') {
                  writes++;
                  id =
                      (jsonDecode(request.body) as Map)['request_id'] as String;
                  return _json({'ok': false, 'msg': 'Lost response'}, 503);
                }
                if (request.url.path.startsWith(
                  '/api/script-file-actions/requests/',
                )) {
                  return _json({
                    'ok': true,
                    'receipt': scriptFileReceipt(
                      id: id,
                      action: surface == 'records' ? 'edit' : surface,
                    ),
                  });
                }
                if (request.url.path == '/api/scripts/file') fileReads++;
                return _read(request);
              }),
            );
            addTearDown(api.close);
            final key = await mountScriptLayout(
              tester,
              size,
              brightness,
              surface == 'records'
                  ? PanelActionRecoveryView(
                      manager: PanelActionRecoveryManager(api, store),
                      onUnauthorized: (_) async {},
                    )
                  : PanelScriptFilesView(
                      manager: PanelScriptFilesManager(api),
                      onUnauthorized: (_) async {},
                    ),
            );
            if (surface == 'records') {
              await pumpUntilFound(tester, find.text('文件新建、编辑或删除'));
              await tapScriptControl(tester, find.byTooltip('查询原请求'));
            } else {
              await _begin(tester, surface);
              await pumpUntilFound(tester, find.text('Lost response'));
              await tapScriptControl(tester, find.text('查询原请求'));
            }
            await pumpUntilFound(tester, find.text('原操作已完成'));
            await revealScriptControl(tester, find.text('原回执不代表当前文件状态'));
            expect(writes, surface == 'records' ? 0 : 1);
            expect(fileReads, surface == 'edit' ? 1 : 0);
            await captureScriptLayout(
              tester,
              key,
              'file-recovery-$surface-${brightness.name}-${size.width.toInt()}',
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final action in ['edit', 'delete', 'create_file', 'create_directory']) {
    for (final operation in ['save', 'query']) {
      for (final interruption in ['background', 'replace', 'dispose']) {
        for (final status in [200, 401]) {
          testWidgets(
            '$action $operation late$status after $interruption has no navigation or unauthorized effects',
            (tester) async {
              final entered = Completer<void>(),
                  reply = Completer<http.Response>();
              var writes = 0, unauthorized = 0;
              var id = requestId;
              const store = SharedPanelActionStore();
              final api = PanelApiClient(
                baseUrl: 'https://fls.example',
                actionStore: store,
                client: panelMockClient((request) async {
                  if (request.url.path.endsWith('/installation')) {
                    return installationResponse();
                  }
                  if (request.url.path.endsWith('/capabilities')) {
                    return _json({'ok': true, 'script_file_receipts': 1});
                  }
                  if (request.method != 'GET') {
                    writes++;
                    id =
                        (jsonDecode(request.body) as Map)['request_id']
                            as String;
                    if (operation == 'save') {
                      entered.complete();
                      return reply.future;
                    }
                    return _json({'ok': false, 'msg': 'Lost response'}, 503);
                  }
                  if (request.url.path.startsWith(
                    '/api/script-file-actions/requests/',
                  )) {
                    entered.complete();
                    return reply.future;
                  }
                  return _read(request);
                }),
              );
              addTearDown(api.close);
              final replacement = PanelApiClient(
                baseUrl: 'https://replacement.example',
                client: panelMockClient((request) async => _read(request)),
              );
              addTearDown(replacement.close);
              final manager = ValueNotifier(PanelScriptFilesManager(api));
              addTearDown(manager.dispose);
              await tester.pumpWidget(
                MaterialApp(
                  home: ValueListenableBuilder<PanelScriptFilesManager>(
                    valueListenable: manager,
                    builder: (_, value, child) => PanelScriptFilesView(
                      key: const ValueKey('files'),
                      manager: value,
                      onUnauthorized: (_) async {
                        unauthorized++;
                      },
                    ),
                  ),
                ),
              );
              await _begin(tester, action);
              if (operation == 'query') {
                await pumpUntilFound(tester, find.text('Lost response'));
                await tapScriptControl(tester, find.text('查询原请求'));
              }
              await pumpUntil(tester, () => entered.isCompleted);
              if (interruption == 'background') {
                await _background(tester);
                expect(find.text('private draft'), findsNothing);
                await _resume(tester);
              } else if (interruption == 'replace') {
                manager.value = PanelScriptFilesManager(replacement);
                await tester.pump();
              } else {
                await tester.pumpWidget(const SizedBox.shrink());
              }
              reply.complete(
                _json(
                  status == 200
                      ? {
                          'ok': true,
                          'receipt': scriptFileReceipt(id: id, action: action),
                          'file': _file(),
                          'path': action.startsWith('create_')
                              ? 'new.py'
                              : 'demo.py',
                          'kind': action == 'create_directory'
                              ? 'directory'
                              : 'file',
                          'deleted': true,
                        }
                      : {'ok': false},
                  status,
                ),
              );
              await tester.runAsync(() async {
                await Future<void>.delayed(Duration.zero);
              });
              await tester.pump();
              expect(writes, 1);
              expect(unauthorized, 0);
              expect(
                (await tester.runAsync(() => store.load(api.panelId)))!,
                hasLength(1),
              );
              expect(find.text('原操作已完成'), findsNothing);
              expect(tester.takeException(), isNull);
            },
          );
        }
      }
    }
  }

  testWidgets(
    'delete confirmation expires across background before capability or mutation',
    (tester) async {
      var writes = 0, capabilities = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          if (request.method != 'GET') writes++;
          if (request.url.path.endsWith('/capabilities')) capabilities++;
          return _read(request);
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
      await tapScriptControl(tester, find.text('删除文件'));
      await pumpUntilFound(tester, find.text('删除 demo.py'));
      await _background(tester);
      await _resume(tester);
      await tapScriptControl(tester, find.widgetWithText(FilledButton, '删除文件'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(writes, 0);
      expect(capabilities, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
