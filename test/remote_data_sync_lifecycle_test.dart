import 'dart:async';
import 'dart:io';

import 'package:fls_for_android/features/remote_data_sync_view.dart';
import 'package:fls_for_android/models/panel_server.dart';
import 'package:fls_for_android/services/local_install_manager.dart';
import 'package:fls_for_android/services/native_data_sync.dart';
import 'package:fls_for_android/services/operation_cancellation.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _Download extends NativeDataSync {
  final archive = Completer<File>();
  @override
  Future<File> download({
    required PanelBackupManager manager,
    required Directory destination,
    required OperationCancellation cancellation,
    required void Function(String) onStatus,
    required void Function(int, int) onProgress,
  }) async {
    onStatus('下载服务器 data');
    onProgress(5, 10);
    return archive.future;
  }
}

// No downloaded archive exists in this widget test.
class _TestFile extends Fake implements File {
  @override
  Future<bool> exists() async => false;
}

class _Install extends LocalInstallManager {
  final finish = Completer<void>();
  OperationCancellation? importToken;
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
    importToken = cancellation;
    onReplacing!();
    await finish.future;
    onProgress(1);
  }
}

void main() {
  for (final duringDownload in [true, false]) {
    testWidgets(
      'background and back during ${duringDownload ? "download" : "replacement"}',
      (tester) async {
        const server = PanelServer(
          name: 'Fixture',
          url: 'https://example.test',
        );
        FlutterSecureStorage.setMockInitialValues({});
        await const SecurePanelCredentialStore().write(
          server.url,
          const PanelSessionCredentials(
            cookie: 'session=test',
            csrfToken: 'test',
          ),
        );
        final local = _Install();
        final download = _Download();
        final calls = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('top.fls/local_panel'),
          (call) async {
            calls.add(call.method);
            return switch (call.method) {
              'status' => {'state': 'stopped'},
              'isRunning' => false,
              _ => throw StateError(call.method),
            };
          },
        );
        await tester.pumpWidget(
          MaterialApp(
            home: RemoteDataSyncView(
              server: server,
              nativeSync: download,
              localManager: local,
            ),
          ),
        );
        await tester.pump();
        expect(find.text('下载服务器 data'), findsOneWidget);
        expect(find.text('5 B / 10 B  50%'), findsOneWidget);
        if (!duringDownload) {
          download.archive.complete(_TestFile());
          for (
            var frame = 0;
            local.importToken == null && frame < 20;
            frame++
          ) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(
            local.importToken,
            isNotNull,
            reason:
                'Host calls: $calls. UI: ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()}',
          );
          await tester.pump();
          expect(find.text('正在替换本机 data'), findsOneWidget);
          expect(find.text('取消同步'), findsNothing);
          expect(find.text('5 B / 10 B  50%'), findsNothing);
          await tester.binding.handlePopRoute();
          expect(find.byType(RemoteDataSyncView), findsOneWidget);
        }
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        if (duringDownload) {
          expect(find.text('正在取消同步'), findsOneWidget);
          download.archive.complete(_TestFile());
        } else {
          expect(local.importToken!.isCancelled, isFalse);
          expect(find.text('正在替换本机 data'), findsOneWidget);
          local.finish.complete();
        }
        await tester.pumpAndSettle();
        expect(
          find.text(duringDownload ? '同步已取消' : '服务器 data 已同步到本机'),
          findsOneWidget,
        );
        expect(calls, duringDownload ? isEmpty : ['status', 'isRunning']);
        expect(local.importToken == null, duringDownload);
      },
    );
  }
}
