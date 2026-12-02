import 'dart:io';

import 'package:path/path.dart' as p;

import 'operation_cancellation.dart';
import 'panel_api_client.dart';
import 'panel_backup_manager.dart';

class NativeDataSyncUnsupported implements Exception {
  const NativeDataSyncUnsupported();

  @override
  String toString() => '此面板需要升级 FLS 才能使用原生数据同步';
}

class NativeDataSync {
  final requestId = PanelBackupManager.newRequestId();
  bool _submitted = false;
  bool get submitted => _submitted;

  Future<File> download({
    required PanelBackupManager manager,
    required Directory destination,
    required OperationCancellation cancellation,
    required void Function(String) onStatus,
    required void Function(int, int) onProgress,
  }) async {
    final check = cancellation.throwIfCancelled;
    check();
    if (!_submitted) {
      onStatus('检查原生备份能力');
      try {
        final caps = await manager.fetchCapabilities(
          beforeAcceptResponse: check,
        );
        if (!caps.jobFileVersionEnabled || !caps.items.contains('data')) {
          throw const NativeDataSyncUnsupported();
        }
      } on PanelApiException catch (error) {
        if (error.statusCode == 404) throw const NativeDataSyncUnsupported();
        rethrow;
      }
      onStatus('请求服务器打包 data');
      try {
        await manager.createRecorded(
          requestId: requestId,
          items: const ['data'],
          beforeDispatch: check,
        );
        _submitted = true;
      } finally {
        // A lost reply may still have created the remote backup.
        if (manager.recovery.find(requestId)?.dispatchAttempted == true) {
          _submitted = true;
        }
      }
    }
    check();
    final record = await manager.actions.record(requestId);
    final receipt = await manager.actions.original(
      requestId,
      expectedInstallation: record.installationId,
      beforeAcceptResponse: check,
    );
    if (receipt.status != 'accepted' ||
        receipt.jobId != requestId ||
        receipt.action != 'create') {
      throw PanelApiException(receipt.resultLabel);
    }
    onStatus('等待服务器完成 data 打包');
    for (var attempt = 0; attempt < 900; attempt++) {
      final job = await manager.currentJob(
        requestId,
        expectedInstallation: record.installationId,
        beforeAcceptResponse: check,
      );
      if (job.items.length != 1 || job.items.single != 'data') {
        throw const FormatException('原备份作业范围与本次同步不一致');
      }
      if (job.active) {
        await cancellation.delay(const Duration(seconds: 1));
        continue;
      }
      final file = job.publishedArchive;
      if (file == null || file.sizeBytes <= 0) {
        throw const FormatException('原备份作业未提供已完成的 data 归档');
      }
      onStatus('下载服务器 data');
      final archive = File(
        p.join(destination.path, '.remote-data-$requestId.tar.gz'),
      );
      try {
        final size = await manager.downloadFile(
          file: file,
          destinationPath: archive.path,
          expectedInstallation: record.installationId,
          onProgress: (received, total) {
            check();
            if (received > file.sizeBytes ||
                (total != null && total != file.sizeBytes)) {
              throw const FormatException('服务器 data 下载长度与原作业不符');
            }
            onProgress(received, file.sizeBytes);
          },
        );
        check();
        if (size != file.sizeBytes) {
          throw const FormatException('服务器 data 下载不完整');
        }
        return archive;
      } catch (_) {
        if (await archive.exists()) await archive.delete();
        rethrow;
      }
    }
    throw const PanelApiException('等待超时，可以继续查询原备份');
  }
}
