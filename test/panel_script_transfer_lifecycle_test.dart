import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_script_import_view.dart';
import 'package:fls_for_android/features/panel_script_pull_view.dart';
import 'package:fls_for_android/features/panel_script_transfer_recovery.dart';
import 'package:fls_for_android/models/panel_script_transfer_receipt.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_script_import_manager.dart';
import 'package:fls_for_android/services/panel_script_pull_manager.dart';
import 'package:fls_for_android/services/panel_script_transfer_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show actionRecord, installationId, installationResponse, requestId;
import 'panel_script_transfer_recovery_test.dart'
    show transferCapabilities, transferReceipt;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

http.Response _json(Object value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);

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

http.Response _currentJob() => _json({
  'ok': true,
  'job': {
    'id': 'a' * 32,
    'request_id': requestId,
    'path': 'fixture.py',
    'kind': 'file',
    'source_host': 'fixture',
    'status': 'cancelled',
    'error_code': '',
    'replayed': false,
    'created_at': '2026-11-30 01:00:00',
    'updated_at': '2026-11-30 01:00:01',
    'progress': {
      'state': 'cancelled',
      'downloaded_bytes': 0,
      'total_bytes': null,
      'percent': null,
    },
  },
});

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final current in [false, true]) {
    for (final interruption in ['background', 'replace', 'dispose']) {
      for (final status in [200, 401]) {
        testWidgets(
          '${current ? 'current job' : 'original'} late$status after $interruption is ignored',
          (tester) async {
            const store = SharedPanelActionStore();
            await tester.runAsync(
              () => store.add(actionRecord(kind: 'script_transfer')),
            );
            final reply = Completer<http.Response>();
            var reads = 0, writes = 0, unauthorized = 0;
            final api = PanelApiClient(
              baseUrl: 'https://fls.example',
              actionStore: store,
              client: panelMockClient((request) async {
                if (request.method != 'GET') writes++;
                if (request.url.path.endsWith('/installation')) {
                  return installationResponse();
                }
                reads++;
                if (reads == 1) return reply.future;
                return current
                    ? _currentJob()
                    : _json({'ok': true, 'receipt': transferReceipt()});
              }),
            );
            addTearDown(api.close);
            final manager = ValueNotifier(PanelScriptTransferManager(api));
            addTearDown(manager.dispose);
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: ValueListenableBuilder<PanelScriptTransferManager>(
                    valueListenable: manager,
                    builder: (_, value, child) => PanelScriptTransferRecovery(
                      key: const ValueKey('recovery'),
                      manager: value,
                      requestId: requestId,
                      expectedInstallation: installationId,
                      initialReceipt: current
                          ? PanelScriptTransferReceipt.fromJson(
                              transferReceipt(),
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
            expect(reads, 0);
            await tapScriptControl(tester, button);
            await pumpUntil(tester, () => reads == 1);
            if (interruption == 'background') {
              await _background(tester);
              expect(button, findsNothing);
              await _resume(tester);
            } else if (interruption == 'replace') {
              manager.value = PanelScriptTransferManager(api);
              await tester.pump();
            } else {
              await tester.pumpWidget(const SizedBox.shrink());
            }
            reply.complete(
              status == 401
                  ? _json({'ok': false}, 401)
                  : current
                  ? _currentJob()
                  : _json({'ok': true, 'receipt': transferReceipt()}),
            );
            await tester.runAsync(() async {
              await Future<void>.delayed(Duration.zero);
            });
            await tester.pump();
            expect(unauthorized, 0);
            expect(reads, 1);
            expect(writes, 0);
            expect(find.text(current ? '已取消' : '原操作已完成'), findsNothing);
            expect(
              (await tester.runAsync(() => store.load(api.panelId)))!,
              hasLength(1),
            );
            if (interruption != 'dispose') {
              await tapScriptControl(tester, button);
              await pumpUntilFound(
                tester,
                find.text(current ? '已取消' : '原操作已完成'),
              );
              expect(reads, 2);
              expect(writes, 0);
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final surface in ['pull', 'import']) {
    for (final interruption in ['background', 'replace', 'dispose']) {
      testWidgets(
        '$surface interrupted capability never dispatches after $interruption',
        (tester) async {
          final temporary = Directory.systemTemp.createTempSync(
            'transfer-cap-',
          );
          addTearDown(() => temporary.deleteSync(recursive: true));
          final file = File('${temporary.path}/fixture.py')
            ..writeAsStringSync('fixture');
          final reply = Completer<http.Response>();
          var capabilities = 0, writes = 0, unauthorized = 0;
          const store = SharedPanelActionStore();
          final api = PanelApiClient(
            baseUrl: 'https://fls.example',
            actionStore: store,
            client: panelMockClient((request) async {
              if (request.method == 'POST') {
                writes++;
                return _json({'ok': false}, 503);
              }
              if (request.url.path.endsWith('/transfer-action-capabilities')) {
                capabilities++;
                return reply.future;
              }
              if (request.url.path.endsWith('/pull-options')) {
                return _json({'ok': true, 'proxies': []});
              }
              if (request.url.path.endsWith('-history')) {
                return _json({'ok': true, 'items': []});
              }
              if (request.url.path.endsWith('/installation')) {
                return installationResponse();
              }
              fail('Unexpected request ${request.url}');
            }),
          );
          addTearDown(api.close);
          final revision = ValueNotifier(0);
          addTearDown(revision.dispose);
          Widget view() => surface == 'pull'
              ? PanelScriptPullView(
                  key: const ValueKey('pull'),
                  manager: PanelScriptPullManager(api),
                  currentPath: '',
                  onUnauthorized: (_) async => unauthorized++,
                )
              : PanelScriptImportView(
                  key: const ValueKey('import'),
                  manager: PanelScriptImportManager(api),
                  currentPath: '',
                  onUnauthorized: (_) async => unauthorized++,
                  pickFile: () async => PanelScriptImportSource(
                    path: file.path,
                    filename: 'fixture.py',
                    sizeBytes: 7,
                  ),
                );
          await tester.pumpWidget(
            MaterialApp(
              home: ValueListenableBuilder<int>(
                valueListenable: revision,
                builder: (_, value, child) => view(),
              ),
            ),
          );
          if (surface == 'pull') {
            await pumpUntilFound(tester, find.text('开始拉取'));
            await tester.enterText(
              find.byKey(const ValueKey('panel-script-pull-url')),
              'https://example.invalid/fixture.py',
            );
            await tester.enterText(
              find.byKey(const ValueKey('panel-script-pull-name')),
              'fixture.py',
            );
            await tapScriptControl(tester, find.text('开始拉取'));
          } else {
            await pumpUntilFound(tester, find.byTooltip('选择文件'));
            await tapScriptControl(tester, find.byTooltip('选择文件'));
            await pumpUntilFound(tester, find.text('fixture.py'));
            await tapScriptControl(tester, find.text('上传并导入'));
          }
          await pumpUntil(tester, () => capabilities == 1);
          if (interruption == 'background') {
            await _background(tester);
            await _resume(tester);
          } else if (interruption == 'replace') {
            revision.value++;
            await tester.pump();
          } else {
            await tester.pumpWidget(const SizedBox.shrink());
          }
          reply.complete(transferCapabilities());
          await tester.runAsync(() async {
            await Future<void>.delayed(Duration.zero);
          });
          await tester.pump();
          expect(writes, 0);
          expect(unauthorized, 0);
          expect(
            (await tester.runAsync(() => store.load(api.panelId)))!,
            isEmpty,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final interruption in ['resume', 'background', 'replace', 'dispose']) {
    testWidgets('picker result after $interruption keeps only a current copy', (
      tester,
    ) async {
      final temporary = Directory.systemTemp.createTempSync('transfer-picker-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      final file = File('${temporary.path}/late.py')
        ..writeAsStringSync('fixture');
      final reply = Completer<PanelScriptImportSource?>();
      var writes = 0;
      final api = PanelApiClient(
        baseUrl: 'https://fls.example',
        client: panelMockClient((request) async {
          if (request.method == 'POST') writes++;
          return _json({'ok': true, 'items': []});
        }),
      );
      addTearDown(api.close);
      final revision = ValueNotifier(0);
      addTearDown(revision.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<int>(
            valueListenable: revision,
            builder: (_, value, child) => PanelScriptImportView(
              key: const ValueKey('picker'),
              manager: PanelScriptImportManager(api),
              currentPath: '',
              onUnauthorized: (_) async {},
              pickFile: () => reply.future,
            ),
          ),
        ),
      );
      await pumpUntilFound(tester, find.byTooltip('选择文件'));
      await tapScriptControl(tester, find.byTooltip('选择文件'));
      if (interruption == 'resume' || interruption == 'background') {
        await _background(tester);
        if (interruption == 'resume') await _resume(tester);
      } else if (interruption == 'replace') {
        revision.value++;
        await tester.pump();
      } else {
        await tester.pumpWidget(const SizedBox.shrink());
      }
      reply.complete(
        PanelScriptImportSource(
          path: file.path,
          filename: 'late.py',
          sizeBytes: 7,
        ),
      );
      if (interruption == 'resume') {
        await pumpUntilFound(tester, find.text('late.py'));
        expect(file.existsSync(), true);
      } else {
        await pumpUntil(tester, () => !file.existsSync());
        if (interruption == 'background') await _resume(tester);
        expect(find.text('late.py'), findsNothing);
      }
      expect(writes, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpUntil(tester, () => !file.existsSync());
    });
  }
}
