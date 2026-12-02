import 'dart:async';
import 'dart:io';

import 'package:fls_for_android/features/panel_tasks_view.dart';
import 'package:fls_for_android/features/remote_data_sync_view.dart';
import 'package:fls_for_android/models/panel_server.dart';
import 'package:fls_for_android/services/local_install_manager.dart';
import 'package:fls_for_android/services/native_data_sync.dart';
import 'package:fls_for_android/services/operation_cancellation.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'script_layout_support.dart';

const _server = PanelServer(
  name: '家用服务器与远程任务面板',
  url: 'https://sync.example.test/panel',
);

Future<void> _credentials() => const SecurePanelCredentialStore().write(
  _server.url,
  const PanelSessionCredentials(
    cookie: 'session=fixture',
    csrfToken: 'fixture',
  ),
);

class _Archive extends Fake implements File {
  @override
  Future<bool> exists() async => false;
}

class _Download extends NativeDataSync {
  final failures = <Object>[];
  final calls = <String>[];
  bool dispatched = false;
  Completer<File>? response;
  void Function(int, int)? progress;
  @override
  bool get submitted => dispatched;

  @override
  Future<File> download({
    required PanelBackupManager manager,
    required Directory destination,
    required OperationCancellation cancellation,
    required void Function(String) onStatus,
    required void Function(int, int) onProgress,
  }) async {
    calls.add(requestId);
    if (failures.isNotEmpty) throw failures.removeAt(0);
    dispatched = true;
    progress = onProgress;
    onStatus('下载服务器 data');
    onProgress(8 * 1024 * 1024, 32 * 1024 * 1024);
    response = Completer<File>();
    return Future.any([
      response!.future,
      cancellation.whenCancelled.then<File>(
        (_) => throw const OperationCancelled(),
      ),
    ]);
  }
}

class _Install extends LocalInstallManager {
  final finish = Completer<void>();
  int imports = 0;
  OperationCancellation? token;
  @override
  Future<Directory> get root async => Directory('.');
  @override
  Future<bool> hasRuntime({RuntimeProfile? profile}) async => true;
  @override
  Future<bool> hasProject() async => true;
  @override
  Future<void> importServerDataArchive(
    File archive, {
    required OperationCancellation cancellation,
    required ValueChanged<double> onProgress,
    VoidCallback? onReplacing,
  }) async {
    imports++;
    token = cancellation;
    onReplacing!();
    onProgress(0.9);
    await finish.future;
    onProgress(1);
  }
}

Future<void> _wait(WidgetTester tester, Finder target) async {
  for (var frame = 0; target.evaluate().isEmpty && frame < 40; frame++) {
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(target, findsOneWidget);
  await tester.pump();
}

void main() {
  setUpAll(loadScriptLayoutFonts);
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('top.fls/local_panel'), (
          call,
        ) async {
          return switch (call.method) {
            'status' => {'state': 'stopped'},
            'isRunning' => false,
            _ => throw StateError('Unexpected host mutation: ${call.method}'),
          };
        });
  });
  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(360, 640),
      const Size(900, 360),
      const Size(1280, 720),
    ]) {
      final prefix = 'remote-sync-${brightness.name}-${size.width.toInt()}';
      testWidgets('$prefix login and unsupported panel', (tester) async {
        final download = _Download();
        final local = _Install();
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          RemoteDataSyncView(
            server: _server,
            localManager: local,
            nativeSync: download,
          ),
        );
        await _wait(tester, find.text('请先登录原生面板'));
        await revealScriptControl(tester, find.text('登录远程面板'));
        await captureScriptLayout(tester, key, '$prefix-login');
        expect(download.calls, isEmpty);
        await tapScriptControl(tester, find.text('登录远程面板'));
        await tester.pumpAndSettle();
        expect(find.byType(PanelTasksView), findsOneWidget);
        expect(find.text('连接面板'), findsOneWidget);
        await revealScriptControl(tester, find.text('连接面板'));
        await captureScriptLayout(tester, key, '$prefix-native-login');
        await tapScriptControl(tester, find.text('连接面板'));
        await tester.pumpAndSettle();
        expect(find.text('连接 FLS 面板'), findsOneWidget);
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(PanelTasksView), findsNothing);
        await _credentials();
        download.failures.add(const NativeDataSyncUnsupported());
        await tapScriptControl(tester, find.text('重新同步'));
        await tester.pumpAndSettle();
        expect(download.calls, [download.requestId]);
        expect(find.text('此面板需要升级 FLS 才能使用原生数据同步'), findsOneWidget);
        await revealScriptControl(tester, find.text('使用旧版 Web 登录'));
        await captureScriptLayout(tester, key, '$prefix-unsupported');
        expect(local.imports, 0);
      });

      testWidgets(
        '$prefix progress, cancellation, replacement and completion',
        (tester) async {
          await _credentials();
          final download = _Download();
          final local = _Install();
          final key = await mountScriptLayout(
            tester,
            size,
            brightness,
            RemoteDataSyncView(
              server: _server,
              localManager: local,
              nativeSync: download,
            ),
          );
          await _wait(tester, find.text('8.0 MB / 32.0 MB  25%'));
          await captureScriptLayout(tester, key, '$prefix-known');
          download.progress!(12 * 1024 * 1024, 0);
          await _wait(tester, find.text('12.0 MB / 总量未知'));
          await captureScriptLayout(tester, key, '$prefix-unknown');
          download.response!.complete(_Archive());
          await _wait(tester, find.text('正在替换本机 data'));
          expect(find.text('取消同步'), findsNothing);
          expect(find.text('12.0 MB / 总量未知'), findsNothing);
          await captureScriptLayout(tester, key, '$prefix-replacing');
          await tester.binding.handlePopRoute();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          expect(local.token!.isCancelled, isFalse);
          local.finish.complete();
          await tester.pumpAndSettle();
          expect(find.text('服务器 data 已同步到本机'), findsOneWidget);
          await revealScriptControl(tester, find.text('完成'));
          await captureScriptLayout(tester, key, '$prefix-complete');
          expect(download.calls, [download.requestId]);
          expect(local.imports, 1);
        },
      );

      testWidgets('$prefix cancel an active download', (tester) async {
        await _credentials();
        final download = _Download();
        final local = _Install();
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          RemoteDataSyncView(
            server: _server,
            localManager: local,
            nativeSync: download,
          ),
        );
        await _wait(tester, find.text('8.0 MB / 32.0 MB  25%'));
        await tapScriptControl(tester, find.text('取消同步'));
        await tester.pumpAndSettle();
        expect(find.text('同步已取消'), findsOneWidget);
        expect(find.text('继续原同步'), findsNothing);
        await captureScriptLayout(tester, key, '$prefix-cancelled');
        expect(local.imports, 0);
        expect(download.calls, [download.requestId]);
      });

      testWidgets('$prefix expired login preserves the dispatched request', (
        tester,
      ) async {
        await _credentials();
        final download = _Download()..dispatched = true;
        download.failures.add(
          const PanelApiException('会话已过期，请重新登录', statusCode: 401),
        );
        final local = _Install();
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          RemoteDataSyncView(
            server: _server,
            localManager: local,
            nativeSync: download,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('会话已过期，请重新登录'), findsOneWidget);
        expect(find.text('使用旧版 Web 登录'), findsNothing);
        await revealScriptControl(tester, find.text('登录远程面板'));
        await captureScriptLayout(tester, key, '$prefix-expired');
        await const SecurePanelCredentialStore().delete(_server.url);
        await tapScriptControl(tester, find.text('登录远程面板'));
        await tester.pumpAndSettle();
        expect(find.byType(PanelTasksView), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await _credentials();
        await tapScriptControl(tester, find.text('继续原同步'));
        await _wait(tester, find.text('8.0 MB / 32.0 MB  25%'));
        expect(download.calls, [download.requestId, download.requestId]);
        await tapScriptControl(tester, find.text('取消同步'));
        await tester.pumpAndSettle();
        expect(local.imports, 0);
      });

      testWidgets('$prefix lost response and retained request retry', (
        tester,
      ) async {
        await _credentials();
        final download = _Download()..dispatched = true;
        download.failures.add(
          const PanelApiException('连接超时，原备份可能仍在服务器打包。请继续查询原同步，不要重复创建备份。'),
        );
        final local = _Install();
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          RemoteDataSyncView(
            server: _server,
            localManager: local,
            nativeSync: download,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('同步未完成'), findsOneWidget);
        expect(find.text('使用旧版 Web 登录'), findsNothing);
        await revealScriptControl(tester, find.text('继续原同步'));
        await captureScriptLayout(tester, key, '$prefix-error');
        await tapScriptControl(tester, find.text('继续原同步'));
        await _wait(tester, find.text('8.0 MB / 32.0 MB  25%'));
        expect(download.calls, [download.requestId, download.requestId]);
        await captureScriptLayout(tester, key, '$prefix-retry');
        await tapScriptControl(tester, find.text('取消同步'));
        await tester.pumpAndSettle();
        expect(local.imports, 0);
      });
    }
  }
}
