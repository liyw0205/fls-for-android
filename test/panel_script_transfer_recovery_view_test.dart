import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_script_import_view.dart';
import 'package:fls_for_android/features/panel_script_pull_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_script_import_manager.dart';
import 'package:fls_for_android/services/panel_script_pull_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationResponse, requestId;
import 'panel_script_transfer_recovery_test.dart'
    show transferReceipt, transferCapabilities;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

http.Response _json(Object? value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);

void main() {
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final surface in ['records', 'pull', 'import']) {
    for (final brightness in Brightness.values) {
      for (final size in [const Size(320, 640), const Size(900, 360)]) {
        testWidgets(
          '$surface original and current ${brightness.name} $size double text',
          (tester) async {
            const store = SharedPanelActionStore();
            final temporary = Directory.systemTemp.createTempSync(
              'transfer-view-',
            );
            addTearDown(() => temporary.deleteSync(recursive: true));
            final file = File('${temporary.path}/small.py')
              ..writeAsStringSync('fixture');
            var id = requestId,
                writes = 0,
                originals = 0,
                historyReads = 0,
                currentReads = 0;
            if (surface == 'records') {
              await tester.runAsync(
                () => store.add(actionRecord(kind: 'script_transfer')),
              );
            }
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: store,
              client: panelMockClient((request) async {
                final route = request.url.path;
                if (route.endsWith('/installation')) {
                  return installationResponse();
                }
                if (route.endsWith('/transfer-action-capabilities')) {
                  return transferCapabilities();
                }
                if (route.endsWith('/pull-options')) {
                  return _json({'ok': true, 'proxies': []});
                }
                if (route.endsWith('-history')) {
                  historyReads++;
                  return _json({'ok': true, 'items': []});
                }
                if (request.method == 'POST') {
                  writes++;
                  id = surface == 'import'
                      ? RegExp(
                          r'name="request_id"\r\n\r\n([a-f0-9]{32})',
                        ).firstMatch(request.body)!.group(1)!
                      : (jsonDecode(request.body) as Map)['request_id']
                            as String;
                  return _json({
                    'ok': false,
                    'msg': 'Lost transfer reply',
                  }, 503);
                }
                if (route.startsWith(
                  '/api/scripts/transfer-action-requests/',
                )) {
                  originals++;
                  return _json({
                    'ok': true,
                    'receipt': {
                      ...transferReceipt(
                        transport: surface == 'import' ? 'import' : 'file',
                        action: surface == 'records' ? 'cancel' : 'start',
                        status: surface == 'records' ? 'accepted' : 'completed',
                        code: surface == 'records'
                            ? 'cancel_requested'
                            : 'published',
                      ),
                      'request_id': id,
                    },
                  });
                }
                currentReads++;
                return _json({
                  'ok': true,
                  'job': {
                    'id': 'a' * 32,
                    'request_id': id,
                    'path': 'small.py',
                    'kind': 'file',
                    'source_host': surface == 'import'
                        ? 'local-upload'
                        : 'fixture',
                    'status': 'cancelled',
                    'error_code': '',
                    'replayed': false,
                    'created_at': '2026-11-30 01:00:00',
                    'updated_at': '2026-11-30 01:00:01',
                    'progress': surface == 'import'
                        ? {
                            'phase': 'cancelled',
                            'uploaded_bytes': 7,
                            'processed_bytes': 0,
                            'total_bytes': 7,
                            'total_files': null,
                          }
                        : {
                            'state': 'cancelled',
                            'downloaded_bytes': 0,
                            'total_bytes': null,
                            'percent': null,
                          },
                  },
                });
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
                  : surface == 'pull'
                  ? PanelScriptPullView(
                      manager: PanelScriptPullManager(api),
                      currentPath: '',
                      onUnauthorized: (_) async {},
                    )
                  : PanelScriptImportView(
                      manager: PanelScriptImportManager(api),
                      currentPath: '',
                      onUnauthorized: (_) async {},
                      pickFile: () async => PanelScriptImportSource(
                        path: file.path,
                        filename: 'small.py',
                        sizeBytes: 7,
                      ),
                    ),
            );
            if (surface == 'records') {
              await pumpUntilFound(tester, find.byTooltip('查询原请求'));
              await tapScriptControl(tester, find.byTooltip('查询原请求'));
              await pumpUntilFound(tester, find.text('原取消请求已受理，作业停止状态需另行核对'));
            } else {
              if (surface == 'pull') {
                await pumpUntilFound(
                  tester,
                  find.byKey(const ValueKey('panel-script-pull-url')),
                );
                await tester.enterText(
                  find.byKey(const ValueKey('panel-script-pull-url')),
                  'https://files.example/small.py',
                );
                await tester.enterText(
                  find.byKey(const ValueKey('panel-script-pull-name')),
                  'small.py',
                );
                await tapScriptControl(tester, find.text('开始拉取'));
              } else {
                await pumpUntilFound(tester, find.byTooltip('选择文件'));
                await tapScriptControl(tester, find.byTooltip('选择文件'));
                await pumpUntilFound(tester, find.text('small.py'));
                await tapScriptControl(tester, find.text('上传并导入'));
              }
              await pumpUntil(tester, () => writes == 1);
              await pumpUntil(
                tester,
                () =>
                    tester
                        .widget<FilledButton>(
                          find.widgetWithText(
                            FilledButton,
                            surface == 'pull' ? '开始拉取' : '上传并导入',
                          ),
                        )
                        .onPressed ==
                    null,
              );
              await pumpUntil(
                tester,
                () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
              );
              await revealScriptControl(
                tester,
                find.text('Lost transfer reply'),
              );
              expect(find.text('Lost transfer reply'), findsOneWidget);
            }
            final historyBefore = historyReads;
            final originalBefore = originals;
            if (surface != 'records') {
              await revealScriptControl(
                tester,
                find.text('查询原请求结果'),
                delta: -100,
              );
            }
            await tapScriptControl(tester, find.text('查询原请求结果'));
            await pumpUntil(tester, () => originals == originalBefore + 1);
            expect(writes, surface == 'records' ? 0 : 1);
            expect(currentReads, 0);
            expect(historyReads, historyBefore);
            final originalResult = find.text(
              surface == 'records' ? '原取消请求已受理，作业停止状态需另行核对' : '原操作已完成',
            );
            await revealScriptControl(tester, originalResult, delta: -100);
            expect(originalResult.hitTestable(), findsOneWidget);
            await captureScriptLayout(
              tester,
              key,
              'transfer-$surface-${brightness.name}-${size.width.toInt()}-original',
            );
            await tapScriptControl(tester, find.text('检查当前作业'));
            await pumpUntilFound(tester, find.text('已取消'));
            expect(currentReads, 1);
            expect(
              find.text(
                surface == 'records' ? '原取消请求已受理，作业停止状态需另行核对' : '原操作已完成',
              ),
              findsOneWidget,
            );
            expect(writes, surface == 'records' ? 0 : 1);
            await revealScriptControl(tester, find.text('已取消'), delta: -100);
            expect(find.text('已取消').hitTestable(), findsOneWidget);
            await captureScriptLayout(
              tester,
              key,
              'transfer-$surface-${brightness.name}-${size.width.toInt()}-current',
            );
            if (surface != 'records') {
              await tapScriptControl(tester, find.text('发起新操作'));
              await pumpUntilFound(tester, find.text('确认新操作'));
              expect(writes, 1);
              await tapScriptControl(tester, find.text('确认新操作'));
              await tester.pump(const Duration(milliseconds: 350));
              expect(writes, 1);
            }
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }
}
