import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_backup_view.dart';
import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_preflight_recovery_test.dart';
import 'panel_backup_original_view_test.dart' show waitForBackupQuery;
import 'panel_backup_preflight_view_test.dart' show savePreflightIdentity;
import 'panel_action_recovery_test.dart' show requestId;
import 'panel_test_http.dart';
import 'script_layout_support.dart';

class PreflightFlowFixture {
  final calls = <http.Request>[];
  String? uploadId;
  String? cancelId;

  Future<http.Response> handle(http.Request request) async {
    calls.add(request);
    final path = request.url.path;
    if (path.endsWith('/preflight-action-capabilities')) {
      return backupJson(preflightCapabilities());
    }
    if (request.method == 'POST') {
      if (path.endsWith('/preflights')) {
        uploadId = RegExp(
          'name="preflight_id"\r\n\r\n([a-f0-9]{32})',
        ).firstMatch(request.body)!.group(1);
      } else {
        expect(path, endsWith('/preflights/$uploadId/cancel'));
        cancelId = (jsonDecode(request.body) as Map)['request_id'] as String;
        expect(cancelId, isNot(uploadId));
      }
      return backupJson({'ok': false, 'msg': 'fixture response lost'}, 503);
    }
    if (path.contains('/preflight-action-requests/')) {
      final id = path.split('/').last;
      return backupJson({
        'ok': true,
        'receipt': preflightOriginal(
          id: id,
          action: id == uploadId ? 'upload' : 'cancel',
          target: uploadId,
        ),
      });
    }
    if (path.contains('/preflights/')) {
      final payload = currentPreflightPayload(
        cancelId == null ? 'checking' : 'cancelled',
      );
      (payload['preflight'] as Map)['preflight_id'] = uploadId;
      return backupJson(payload);
    }
    if (path.endsWith('/capabilities')) {
      return backupJson({
        'ok': true,
        'items': ['data', 'scripts'],
        'formats': ['tar.gz'],
        'upload_limit_bytes': 10000,
        'extracted_limit_bytes': 10000,
        'entry_limit': 100,
        'preflight_enabled': true,
        'preflight_limit': 5,
        'preflight_ttl_seconds': 300,
      });
    }
    if (path.endsWith('/files') || path.endsWith('/jobs')) {
      return backupJson({
        'ok': true,
        'items': [],
        'page': 1,
        'pages': 1,
        'total': 0,
      });
    }
    throw StateError('Unexpected preflight flow request $path');
  }
}

class PreflightTempPath extends PathProviderPlatform {
  PreflightTempPath(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'reconstructed index opens checked ready archive without uploading or restoring',
    (tester) async {
      await savePreflightIdentity();
      final fixture = PreflightFlowFixture()..uploadId = requestId;
      final api = recordedBackupApi((request) async {
        if (request.url.path.endsWith('/preflights/$requestId')) {
          fixture.calls.add(request);
          return backupJson(currentPreflightPayload());
        }
        return fixture.handle(request);
      });
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelActionRecoveryView(
            manager: PanelActionRecoveryManager(
              api,
              const SharedPanelActionStore(),
            ),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.text('备份预检查上传与取消'));
      expect(fixture.calls, isEmpty);
      await tapScriptControl(tester, find.byTooltip('查询原请求'));
      await pumpUntilFound(tester, find.text('预检查上传已受理'));
      expect(find.text('打开预检查'), findsNothing);
      await tapScriptControl(tester, find.byTooltip('核对当前预检查'));
      await pumpUntilFound(tester, find.text('打开预检查'));
      await waitForBackupQuery(tester);
      await tapScriptControl(tester, find.text('打开预检查'));
      await pumpUntilFound(tester, find.text('恢复范围'));
      await tester.pumpAndSettle();
      expect(find.text('private.zip'), findsOneWidget);
      expect(find.text('配置数据'), findsOneWidget);
      expect(fixture.calls.every((call) => call.method == 'GET'), true);
      expect(
        fixture.calls
            .where((call) => call.url.path.endsWith('/preflights/$requestId'))
            .length,
        1,
      );
      expect(
        (await const SharedPanelActionStore().load(
          api.panelId,
        )).single.toJson().length,
        5,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'native upload and cancel lost replies query only original until explicit current click',
    (tester) async {
      final directory = await tester.runAsync(
        () => Directory.systemTemp.createTemp('preflight-flow-'),
      );
      final originalProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = PreflightTempPath(directory!.path);
      const bridge = MethodChannel('top.fls/file_bridge');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (
        call,
      ) async {
        if (call.method == 'pickScriptImport') {
          return {'uri': 'content://fixture/archive', 'name': 'private.zip'};
        }
        if (call.method == 'copyUriToPath') {
          await File(
            (call.arguments as Map)['path'] as String,
          ).writeAsBytes([1, 2, 3]);
          return true;
        }
        throw StateError('Unexpected archive bridge ${call.method}');
      });
      addTearDown(() async {
        PathProviderPlatform.instance = originalProvider;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          bridge,
          null,
        );
        await directory.delete(recursive: true);
      });
      final fixture = PreflightFlowFixture();
      final api = recordedBackupApi(fixture.handle);
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelBackupView(
            manager: PanelBackupManager(api),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.byTooltip('预检查备份'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('预检查备份'));
      await pumpUntilFound(tester, find.byTooltip('查询原预检查结果'));
      await pumpUntil(
        tester,
        () =>
            tester
                .widget<IconButton>(
                  find.byWidgetPredicate(
                    (widget) =>
                        widget is IconButton && widget.tooltip == '查询原预检查结果',
                  ),
                )
                .onPressed !=
            null,
      );
      await tester.pumpAndSettle();
      expect(
        fixture.calls.where((r) => r.url.path.contains('/preflights/')),
        isEmpty,
      );
      expect(fixture.calls.where((r) => r.method == 'POST').length, 1);
      await tapScriptControl(tester, find.byTooltip('查询原预检查结果'));
      await pumpUntilFound(tester, find.text('预检查上传已受理'));
      expect(
        fixture.calls.where((r) => r.url.path.contains('/preflights/')),
        isEmpty,
      );
      await tapScriptControl(tester, find.byTooltip('核对当前预检查'));
      await pumpUntilFound(tester, find.text('取消预检查'));
      await tapScriptControl(tester, find.text('取消预检查'));
      await pumpUntil(
        tester,
        () =>
            fixture.cancelId != null &&
            find.byTooltip('查询原预检查结果').evaluate().length == 2,
      );
      await pumpUntil(
        tester,
        () =>
            tester
                .widget<IconButton>(
                  find
                      .byWidgetPredicate(
                        (widget) =>
                            widget is IconButton &&
                            widget.tooltip == '查询原预检查结果',
                      )
                      .last,
                )
                .onPressed !=
            null,
      );
      await tester.pumpAndSettle();
      expect(fixture.calls.where((r) => r.method == 'POST').length, 2);
      await tapScriptControl(tester, find.byTooltip('查询原预检查结果').last);
      await pumpUntilFound(tester, find.text('预检查取消信号已发出'));
      final rows = await const SharedPanelActionStore().load(api.panelId);
      expect(rows.length, 2);
      expect(rows.every((r) => r.kind == 'backup_preflight'), true);
      expect(rows.map((r) => r.requestId).toSet().length, 2);
      expect(
        fixture.calls
            .where(
              (r) => r.method == 'GET' && r.url.path.contains('/preflights/'),
            )
            .length,
        1,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
