import 'dart:io';
import 'dart:math';

import '../models/panel_backup.dart';
import '../models/panel_backup_receipt.dart';
import '../models/panel_backup_preflight_receipt.dart';
import '../models/panel_backup_restore_receipt.dart';
import '../models/panel_backup_followup_receipt.dart';
import '../models/panel_directory_maintenance.dart';
import '../models/panel_dependency_maintenance.dart';
import 'panel_api_client.dart';
import 'panel_backup_recovery.dart';
import 'panel_backup_actions.dart';
import 'panel_backup_preflight_actions.dart';
import 'panel_backup_restore_actions.dart';
import 'panel_backup_followup_actions.dart';
import 'panel_backup_maintenance_actions.dart';

class PanelBackupManager {
  PanelBackupManager(
    this._api, {
    PanelBackupRecovery? recovery,
    this.recoveryRestoreId,
    this.expectedInstallation,
  }) : recovery = recovery ?? PanelBackupRecovery(_api.panelId) {
    if (this.recovery.panelId != _api.panelId) {
      throw ArgumentError('备份原请求记录不属于当前面板');
    }
    if (recoveryRestoreId != null) {
      _validateRequestId(recoveryRestoreId!);
      if (expectedInstallation == null) throw ArgumentError('恢复需要原面板安装身份');
      _validateRequestId(expectedInstallation!);
    }
  }

  final PanelApiClient _api;
  final PanelBackupRecovery recovery;
  final String? recoveryRestoreId;
  final String? expectedInstallation;
  late final actions = PanelBackupActions(_api);
  late final preflightActions = PanelBackupPreflightActions(_api);
  late final restoreActions = PanelBackupRestoreActions(
    _api,
    recoveryRestoreId: recoveryRestoreId,
    expectedInstallation: expectedInstallation,
  );
  late final followupActions = PanelBackupFollowupActions(_api);
  late final maintenanceActions = PanelBackupMaintenanceActions(
    _api,
    generation: () => recovery.generation,
    recoveryRestoreId: recoveryRestoreId,
    expectedInstallation: expectedInstallation,
  );

  Future<String?> verifyRecoveryInstallation({
    void Function()? beforeAcceptResponse,
  }) async {
    if (recoveryRestoreId == null || expectedInstallation == null) {
      throw const PanelApiException('恢复尚未绑定面板身份');
    }
    beforeAcceptResponse?.call();
    final result = await _api.fetchInstallationIdentity(
      recoveryRestoreId: recoveryRestoreId,
      beforeAcceptResponse: beforeAcceptResponse,
    );
    beforeAcceptResponse?.call();
    if (result != expectedInstallation) {
      throw const PanelApiException('此地址的面板已更换，不能核对原恢复');
    }
    return result;
  }

  Future<bool> prepareFollowupAction({void Function()? beforeDispatch}) {
    final generation = recovery.generation;
    return followupActions.prepare(
      beforeDispatch: () {
        if (generation != recovery.generation) {
          throw const PanelApiException('备份页面状态已改变，未提交操作');
        }
        beforeDispatch?.call();
      },
    );
  }

  Future<PanelBackupFollowupReceipt> followupOriginalResult(
    PanelBackupOperation operation, {
    void Function()? beforeAcceptResponse,
  }) async {
    if (!identical(
          recovery.find(operation.requestId, kind: operation.kind),
          operation,
        ) ||
        !operation.usesReceipts ||
        !operation.isFollowupAction) {
      throw ArgumentError('原后续处理记录不属于当前面板');
    }
    final generation = recovery.generation;
    final observation = operation.beginObservation();
    void check() {
      if (generation != recovery.generation) {
        throw const PanelApiException('备份页面状态已改变，已忽略迟到响应');
      }
      beforeAcceptResponse?.call();
    }

    final result = await followupActions.original(
      operation.requestId,
      beforeAcceptResponse: check,
    );
    check();
    operation.acceptFollowupOriginal(result, observation);
    return result;
  }

  Future<PanelBackupFollowupReceipt> restoreFollowupRecorded({
    required String requestId,
    required String restoreId,
    required String action,
    required String operationId,
    bool confirmRetry = false,
    PanelBackupRestore? expectedRestore,
    void Function()? beforeDispatch,
    void Function()? onDispatch,
  }) async {
    _validateRequestId(requestId);
    _validateRequestId(restoreId);
    _validateRequestId(operationId);
    final cleanup = action == 'cleanup_dependencies';
    if (!const {
          'reload_scheduler',
          'install_dependencies',
          'cleanup_dependencies',
        }.contains(action) ||
        requestId == restoreId ||
        cleanup == (operationId == requestId)) {
      throw ArgumentError('后续处理需要独立请求和准确的目标操作标识');
    }
    final generation = recovery.generation;
    final guard = _api.captureMutationDispatch();
    void check() {
      guard();
      if (generation != recovery.generation) {
        throw const PanelApiException('备份页面状态已改变，未提交操作');
      }
      beforeDispatch?.call();
    }

    check();
    if (recovery.find(requestId) != null) {
      throw StateError('该操作已有原请求，请先查询并核对结果');
    }
    if (!await prepareFollowupAction(beforeDispatch: check)) {
      throw const PanelApiException('当前面板不支持独立后续处理结果，请升级 FLS');
    }
    check();
    final operation = recovery.admitAction(
      kind: switch (action) {
        'reload_scheduler' => 'scheduler',
        'install_dependencies' => 'dependencies',
        _ => 'dependency-cleanup',
      },
      rootId: restoreId,
      operationId: requestId,
      targetOperationId: cleanup ? operationId : null,
      confirmRetry: confirmRetry,
      restore: expectedRestore,
    )..usesReceipts = true;
    final observation = operation.beginObservation();
    final endpoint = switch (action) {
      'reload_scheduler' => 'scheduler-reload',
      'install_dependencies' => 'dependencies',
      _ => 'dependencies/cleanup',
    };
    try {
      final payload = await _api.postJson(
        '/api/backup/native/restores/$restoreId/$endpoint',
        {
          'request_id': requestId,
          'operation_id': operationId,
          'record_result': true,
          if (!cleanup) 'confirm_retry': confirmRetry,
        },
        beforeSend: check,
        beforeAcceptResponse: check,
        onDispatch: () {
          if (operation.dispatchAttempted) throw StateError('请查询原请求，不能重复后续处理');
          operation.dispatchAttempted = true;
          onDispatch?.call();
        },
      );
      check();
      final receipt = followupActions.parse(
        payload,
        requestId,
        action,
        restoreId,
        operationId,
      );
      operation.acceptFollowupOriginal(receipt, observation);
      return receipt;
    } catch (_) {
      releaseUnsent(operation);
      rethrow;
    }
  }

  Future<bool> prepareRestoreAction({void Function()? beforeDispatch}) {
    final generation = recovery.generation;
    return restoreActions.prepare(
      beforeDispatch: () {
        if (generation != recovery.generation) {
          throw const PanelApiException('备份页面状态已改变，未提交操作');
        }
        beforeDispatch?.call();
      },
    );
  }

  Future<PanelBackupRestoreReceipt> restoreOriginalResult(
    PanelBackupOperation operation, {
    void Function()? beforeAcceptResponse,
  }) async {
    if (!identical(
          recovery.find(operation.requestId, kind: operation.kind),
          operation,
        ) ||
        !operation.usesReceipts ||
        !operation.isRestoreAction) {
      throw ArgumentError('原恢复记录不属于当前面板');
    }
    final generation = recovery.generation;
    final observation = operation.beginObservation();
    void check() {
      if (generation != recovery.generation) {
        throw const PanelApiException('备份页面状态已改变，已忽略迟到响应');
      }
      beforeAcceptResponse?.call();
    }

    final result = await restoreActions.original(
      operation.requestId,
      beforeAcceptResponse: check,
    );
    check();
    operation.acceptRestoreOriginal(result, observation);
    return result;
  }

  Future<PanelBackupRestoreReceipt> createRestoreRecorded({
    required String requestId,
    required PanelBackupPreflight preflight,
    required List<String> items,
    required bool restoreDependencies,
    required bool confirmDataImpact,
    void Function()? beforeDispatch,
    void Function()? onDispatch,
  }) async {
    _validateRestoreScope(
      preflight,
      items,
      restoreDependencies,
      confirmDataImpact,
    );
    return _postRestoreRecorded(
      requestId: requestId,
      restoreId: requestId,
      action: 'submit',
      path: '/api/backup/native/restores',
      body: {
        'preflight_id': preflight.requestId,
        'archive_sha256': preflight.archiveSha256,
        'restore_items': items,
        'restore_dependencies': restoreDependencies,
        'confirm_data_impact': confirmDataImpact,
      },
      admit: () => recovery.admitRestore(
        requestId: requestId,
        preflight: preflight,
        items: items,
        restoreDependencies: restoreDependencies,
      ),
      beforeDispatch: beforeDispatch,
      onDispatch: onDispatch,
    );
  }

  Future<PanelBackupRestoreReceipt> resolveRestoreRecorded({
    required String requestId,
    required String restoreId,
    required bool restored,
    PanelBackupRestore? expectedRestore,
    void Function()? beforeDispatch,
    void Function()? onDispatch,
  }) => _postRestoreRecorded(
    requestId: requestId,
    restoreId: restoreId,
    action: 'resolve',
    path: '/api/backup/native/restores/$restoreId/resolve',
    body: {'outcome': restored ? 'restored' : 'not_applied', 'confirm': true},
    admit: () => recovery.admitAction(
      kind: 'restore-resolve',
      rootId: restoreId,
      operationId: requestId,
      restore: expectedRestore,
      directoriesRestored: restored,
    ),
    beforeDispatch: beforeDispatch,
    onDispatch: onDispatch,
  );

  Future<PanelBackupRestoreReceipt> recoverRestoreDirectoriesRecorded({
    required String requestId,
    required String restoreId,
    PanelBackupRestore? expectedRestore,
    void Function()? beforeDispatch,
    void Function()? onDispatch,
  }) => _postRestoreRecorded(
    requestId: requestId,
    restoreId: restoreId,
    action: 'recover_directories',
    path: '/api/backup/native/restores/$restoreId/recover-directories',
    body: {'confirm': true},
    admit: () => recovery.admitAction(
      kind: 'directory-recovery',
      rootId: restoreId,
      operationId: requestId,
      restore: expectedRestore,
    ),
    beforeDispatch: beforeDispatch,
    onDispatch: onDispatch,
  );

  Future<PanelBackupRestoreReceipt> _postRestoreRecorded({
    required String requestId,
    required String restoreId,
    required String action,
    required String path,
    required Map<String, Object> body,
    required PanelBackupOperation Function() admit,
    void Function()? beforeDispatch,
    void Function()? onDispatch,
  }) async {
    _validateRequestId(requestId);
    _validateRequestId(restoreId);
    if ((action == 'submit') != (requestId == restoreId)) {
      throw ArgumentError('恢复后续动作需要独立的新请求标识');
    }
    if (recoveryRestoreId != null &&
        (restoreId != recoveryRestoreId || action != 'recover_directories')) {
      throw const PanelApiException('当前页面只能处理绑定的目录恢复');
    }
    final generation = recovery.generation;
    final guard = _api.captureMutationDispatch();
    void check() {
      guard();
      if (generation != recovery.generation) {
        throw const PanelApiException('备份页面状态已改变，未提交操作');
      }
      beforeDispatch?.call();
    }

    check();
    if (recovery.find(requestId) != null) {
      throw StateError('该操作已有原请求，请先查询并核对结果');
    }
    if (!await prepareRestoreAction(beforeDispatch: check)) {
      throw const PanelApiException('当前面板不支持独立恢复结果，请升级 FLS');
    }
    check();
    final operation = admit()..usesReceipts = true;
    final observation = operation.beginObservation();
    try {
      final payload = await _api.postJson(
        path,
        {...body, 'request_id': requestId, 'record_result': true},
        recoveryRestoreId: recoveryRestoreId,
        expectedInstallation: expectedInstallation,
        beforeSend: check,
        beforeAcceptResponse: check,
        onDispatch: () {
          if (operation.dispatchAttempted) throw StateError('请查询原请求，不能重复恢复');
          operation.dispatchAttempted = true;
          onDispatch?.call();
        },
      );
      check();
      final receipt = restoreActions.parse(
        payload,
        requestId,
        action,
        restoreId,
      );
      operation.acceptRestoreOriginal(receipt, observation);
      return receipt;
    } catch (_) {
      releaseUnsent(operation);
      rethrow;
    }
  }

  Future<PanelBackupRestore> currentRestore(
    String restoreId, {
    required String expectedInstallation,
    void Function()? beforeAcceptResponse,
  }) async {
    _validateRequestId(restoreId);
    final path = '/api/backup/native/restores/$restoreId';
    try {
      final result = _parseRestore(
        await _api.getJson(
          path,
          expectedInstallation: expectedInstallation,
          recoveryRestoreId: recoveryRestoreId,
          beforeAcceptResponse: beforeAcceptResponse,
        ),
        restoreId,
      );
      beforeAcceptResponse?.call();
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  void _validateRestoreScope(
    PanelBackupPreflight preflight,
    List<String> items,
    bool restoreDependencies,
    bool confirmDataImpact,
  ) {
    _validateRequestId(preflight.requestId);
    _validateDigest(preflight.archiveSha256);
    if (items.isEmpty ||
        items.any((item) => !preflight.items.contains(item)) ||
        items.toSet().length != items.length ||
        (items.contains('data') && !confirmDataImpact) ||
        (restoreDependencies && preflight.dependencyFiles.isEmpty)) {
      throw ArgumentError('恢复范围或确认无效');
    }
  }

  Future<bool> preparePreflightAction({void Function()? beforeDispatch}) {
    final generation = recovery.generation;
    return preflightActions.prepare(
      beforeDispatch: () {
        if (generation != recovery.generation) {
          throw const PanelApiException('备份页面状态已改变，未提交操作');
        }
        beforeDispatch?.call();
      },
    );
  }

  Future<PanelBackupPreflightReceipt> preflightOriginalResult(
    PanelBackupOperation operation, {
    void Function()? beforeAcceptResponse,
  }) async {
    if (!identical(
          recovery.find(operation.requestId, kind: operation.kind),
          operation,
        ) ||
        !operation.usesReceipts ||
        !operation.isPreflight) {
      throw ArgumentError('原预检查记录不属于当前面板');
    }
    final generation = recovery.generation;
    final observation = operation.beginObservation();
    void check() {
      if (generation != recovery.generation) {
        throw const PanelApiException('备份页面状态已改变，已忽略迟到响应');
      }
      beforeAcceptResponse?.call();
    }

    final result = await preflightActions.original(
      operation.requestId,
      beforeAcceptResponse: check,
    );
    check();
    operation.acceptPreflightOriginal(result, observation);
    return result;
  }

  Future<void> _requirePreflightOriginal(
    String requestId,
    void Function() check,
  ) async {
    _validateRequestId(requestId);
    check();
    if (recovery.find(requestId) != null) {
      throw StateError('该操作已有原请求，请先查询并核对结果');
    }
    if (!await preparePreflightAction(beforeDispatch: check)) {
      throw const PanelApiException('当前面板不支持独立预检查结果，请升级 FLS');
    }
    check();
  }

  Future<PanelBackupPreflightReceipt> createPreflightRecorded({
    required String filePath,
    required String filename,
    required String requestId,
    required int maxBytes,
    required void Function(int sentBytes, int totalBytes) onProgress,
    void Function()? beforeDispatch,
  }) async {
    _validateRequestId(requestId);
    _validateArchiveFilename(filename);
    if (maxBytes < 1) throw ArgumentError.value(maxBytes, 'maxBytes');
    final generation = recovery.generation;
    final guard = _api.captureMutationDispatch();
    void check() {
      guard();
      if (generation != recovery.generation) {
        throw const PanelApiException('备份页面状态已改变，未提交操作');
      }
      beforeDispatch?.call();
    }

    check();
    final size = await File(filePath).length();
    check();
    if (size < 1 || size > maxBytes) {
      throw const PanelApiException('备份文件超过面板有效上传上限', statusCode: 413);
    }
    await _requirePreflightOriginal(requestId, check);
    final operation = recovery.admitPreflight(requestId, filename)
      ..usesReceipts = true;
    final observation = operation.beginObservation();
    try {
      final payload = await _api.postMultipartFile(
        '/api/backup/native/preflights',
        filePath: filePath,
        filename: filename,
        fields: {'preflight_id': requestId, 'record_result': 'true'},
        onProgress: onProgress,
        timeout: const Duration(minutes: 30),
        beforeSend: check,
        beforeAcceptResponse: check,
        onDispatch: () {
          if (operation.dispatchAttempted) throw StateError('请查询原请求，不能重复上传');
          operation.dispatchAttempted = true;
        },
      );
      check();
      final result = preflightActions.parse(
        payload,
        requestId,
        'upload',
        requestId,
      );
      operation.acceptPreflightOriginal(result, observation);
      return result;
    } catch (_) {
      releaseUnsent(operation);
      rethrow;
    }
  }

  Future<PanelBackupPreflightReceipt> cancelPreflightRecorded({
    required String requestId,
    required String preflightId,
    void Function()? beforeDispatch,
  }) async {
    _validateRequestId(preflightId);
    if (preflightId == requestId) throw ArgumentError('取消需要独立的新请求标识');
    final generation = recovery.generation;
    final guard = _api.captureMutationDispatch();
    void check() {
      guard();
      if (generation != recovery.generation) {
        throw const PanelApiException('备份页面状态已改变，未提交操作');
      }
      beforeDispatch?.call();
    }

    await _requirePreflightOriginal(requestId, check);
    final operation = recovery.admitAction(
      kind: 'preflight-cancel',
      rootId: preflightId,
      operationId: requestId,
    )..usesReceipts = true;
    final observation = operation.beginObservation();
    try {
      final payload = await _api.postJson(
        '/api/backup/native/preflights/$preflightId/cancel',
        {'request_id': requestId, 'record_result': true},
        beforeSend: check,
        beforeAcceptResponse: check,
        onDispatch: () {
          if (operation.dispatchAttempted) throw StateError('请查询原请求，不能重复取消');
          operation.dispatchAttempted = true;
        },
      );
      check();
      final result = preflightActions.parse(
        payload,
        requestId,
        'cancel',
        preflightId,
      );
      operation.acceptPreflightOriginal(result, observation);
      return result;
    } catch (_) {
      releaseUnsent(operation);
      rethrow;
    }
  }

  Future<PanelBackupPreflight> currentPreflight(
    String preflightId, {
    required String expectedInstallation,
    void Function()? beforeAcceptResponse,
  }) async {
    _validateRequestId(preflightId);
    final path = '/api/backup/native/preflights/$preflightId';
    try {
      final result = _parsePreflight(
        await _api.getJson(
          path,
          expectedInstallation: expectedInstallation,
          beforeAcceptResponse: beforeAcceptResponse,
        ),
        preflightId,
      );
      beforeAcceptResponse?.call();
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<bool> prepareAction(
    String requestId, {
    void Function()? beforeDispatch,
  }) {
    final generation = recovery.generation;
    return actions.prepare(
      requestId,
      beforeDispatch: () {
        if (generation != recovery.generation) {
          throw const PanelApiException('备份页面状态已改变，未提交操作');
        }
        beforeDispatch?.call();
      },
    );
  }

  bool releaseUnsent(PanelBackupOperation operation) =>
      recovery.releaseUnsent(operation);

  Future<PanelBackupReceipt> originalResult(
    PanelBackupOperation operation, {
    void Function()? beforeAcceptResponse,
  }) async {
    if (!identical(
          recovery.find(operation.requestId, kind: operation.kind),
          operation,
        ) ||
        !operation.usesReceipts) {
      throw ArgumentError('原请求记录不属于当前面板');
    }
    final generation = recovery.generation;
    final observation = operation.beginObservation();
    void check() {
      if (generation != recovery.generation) {
        throw const PanelApiException('备份页面状态已改变，已忽略迟到响应');
      }
      beforeAcceptResponse?.call();
    }

    final result = await actions.original(
      operation.requestId,
      beforeAcceptResponse: check,
    );
    check();
    operation.acceptOriginal(result, observation);
    return result;
  }

  Future<void> _requireOriginal(
    String requestId,
    void Function()? beforeDispatch,
  ) async {
    _validateRequestId(requestId);
    if (recovery.find(requestId) != null) {
      throw StateError('该操作已有原请求，请先查询并核对结果');
    }
    if (!await prepareAction(requestId, beforeDispatch: beforeDispatch)) {
      throw const PanelApiException('当前面板不支持独立备份结果，请升级 FLS');
    }
  }

  Future<PanelBackupReceipt> createRecorded({
    required String requestId,
    required List<String> items,
    void Function()? beforeDispatch,
  }) async {
    await _requireOriginal(requestId, beforeDispatch);
    final operation = recovery.admitCreate(requestId, items)
      ..usesReceipts = true;
    return _submitOriginal(operation, '/api/backup/native/jobs', {
      'items': operation.items,
    }, beforeDispatch);
  }

  Future<PanelBackupReceipt> deleteRecorded({
    required String requestId,
    required PanelBackupFile file,
    void Function()? beforeDispatch,
  }) async {
    await _requireOriginal(requestId, beforeDispatch);
    final operation = recovery.admitDelete(requestId, file)
      ..usesReceipts = true;
    return _submitOriginal(operation, '/api/backup/native/files/delete', {
      'filename': operation.filename,
      'version': operation.version,
    }, beforeDispatch);
  }

  Future<PanelBackupReceipt> cancelRecorded({
    required String requestId,
    required String jobId,
    void Function()? beforeDispatch,
  }) async {
    _validateId(jobId);
    if (jobId == requestId) throw ArgumentError('取消需要独立的新请求标识');
    await _requireOriginal(requestId, beforeDispatch);
    final operation = recovery.admitAction(
      kind: 'job-cancel',
      rootId: jobId,
      operationId: requestId,
    )..usesReceipts = true;
    return _submitOriginal(
      operation,
      '/api/backup/native/jobs/$jobId/cancel',
      const {},
      beforeDispatch,
    );
  }

  Future<PanelBackupReceipt> _submitOriginal(
    PanelBackupOperation operation,
    String path,
    Map<String, Object?> body,
    void Function()? beforeDispatch,
  ) async {
    final generation = recovery.generation;
    final guard = _api.captureMutationDispatch();
    final observation = operation.beginObservation();
    void check() {
      guard();
      if (generation != recovery.generation) {
        throw const PanelApiException('备份页面状态已改变，未提交操作');
      }
      beforeDispatch?.call();
    }

    try {
      final payload = await _api.postJson(
        path,
        {...body, 'request_id': operation.requestId, 'record_result': true},
        beforeSend: check,
        beforeAcceptResponse: check,
        onDispatch: () {
          if (operation.dispatchAttempted) throw StateError('请查询原请求，不能重复提交');
          operation.dispatchAttempted = true;
        },
      );
      check();
      final result = actions.parse(
        payload,
        operation.requestId,
        operation.kind == 'job-cancel' ? 'cancel' : operation.kind,
        operation.kind == 'delete' ? null : operation.rootId,
      );
      operation.acceptOriginal(result, observation);
      return result;
    } catch (_) {
      releaseUnsent(operation);
      rethrow;
    }
  }

  static String newRequestId() => List.generate(
    16,
    (_) => Random.secure().nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

  Future<PanelBackupCapabilities> fetchCapabilities({
    void Function()? beforeAcceptResponse,
  }) async {
    const path = '/api/backup/native/capabilities';
    try {
      return PanelBackupCapabilities.fromJson(
        await _api.getJson(
          path,
          recoveryRestoreId: recoveryRestoreId,
          expectedInstallation: expectedInstallation,
          beforeAcceptResponse: beforeAcceptResponse,
        ),
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupFilesPage> fetchFiles({
    int page = 1,
    int limit = 25,
  }) async {
    _validatePage(page, limit);
    const path = '/api/backup/native/files';
    final query = Uri(queryParameters: {'page': '$page', 'limit': '$limit'});
    try {
      return PanelBackupFilesPage.fromJson(
        await _api.getJson('$path?${query.query}'),
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupJobsPage> fetchJobs({int page = 1, int limit = 25}) async {
    _validatePage(page, limit);
    const path = '/api/backup/native/jobs';
    final query = Uri(queryParameters: {'page': '$page', 'limit': '$limit'});
    try {
      return PanelBackupJobsPage.fromJson(
        await _api.getJson('$path?${query.query}'),
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupJob> fetchJob(String jobId) async {
    _validateId(jobId);
    final path = '/api/backup/native/jobs/${Uri.encodeComponent(jobId)}';
    final operation = recovery.find(jobId, kind: 'job-cancel');
    final observation = operation?.beginObservation();
    final value = await _api.getJson(path);
    if (value is! Map<String, dynamic> || value['ok'] != true) {
      throw PanelApiException('备份作业响应格式无效', path: path);
    }
    try {
      final result = PanelBackupJob.fromJson(value['job']);
      if (result.id != jobId) throw const FormatException('备份作业响应不属于原请求');
      operation?.acceptJob(result, observation!);
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupJob> currentJob(
    String jobId, {
    required String expectedInstallation,
    void Function()? beforeAcceptResponse,
  }) async {
    _validateId(jobId);
    final path = '/api/backup/native/jobs/$jobId';
    try {
      final value = await _api.getJson(
        path,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      );
      if (value is! Map<String, dynamic> || value['ok'] != true) {
        throw const FormatException('当前备份作业响应无效');
      }
      final job = PanelBackupJob.fromJson(value['job']);
      if (job.id != jobId) throw const FormatException('当前备份作业身份不匹配');
      return job;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupRequest> requestStatus(String requestId) async {
    _validateRequestId(requestId);
    final path = '/api/backup/native/requests/$requestId';
    final operation = recovery.find(requestId);
    if (operation?.usesReceipts == true) {
      throw const PanelApiException('此操作请查询独立原备份结果');
    }
    final observation = operation?.beginObservation();
    try {
      final result = PanelBackupRequest.fromJson(await _api.getJson(path));
      if (result.requestId != requestId) {
        throw const FormatException('备份响应与原请求标识不一致');
      }
      if (operation != null) operation.accept(result, observation!);
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupPreflight> createPreflight({
    required String filePath,
    required String filename,
    required String requestId,
    required int maxBytes,
    required void Function(int sentBytes, int totalBytes) onProgress,
  }) async {
    _validateRequestId(requestId);
    _validateArchiveFilename(filename);
    if (maxBytes < 1) throw ArgumentError.value(maxBytes, 'maxBytes');
    final generation = recovery.generation;
    final file = File(filePath);
    final size = await file.length();
    if (size < 1 || size > maxBytes) {
      throw PanelApiException('备份文件超过面板有效上传上限', statusCode: 413);
    }
    const path = '/api/backup/native/preflights';
    PanelBackupOperation? operation;
    int? observation;
    try {
      final result = _parsePreflight(
        await _api.postMultipartFile(
          path,
          filePath: filePath,
          filename: filename,
          fields: {'preflight_id': requestId},
          onProgress: onProgress,
          timeout: const Duration(minutes: 30),
          beforeSend: () {
            if (generation != recovery.generation) {
              throw const PanelApiException('备份页面状态已改变，请重新选择文件');
            }
            // File preparation can outlive the page that requested the upload.
            operation ??= recovery.admitPreflight(requestId, filename);
            observation ??= operation!.beginObservation();
          },
        ),
        requestId,
      );
      operation!.acceptPreflight(result, observation!);
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupPreflight> fetchPreflight(String requestId) async {
    _validateRequestId(requestId);
    final path = '/api/backup/native/preflights/$requestId';
    final observations = _observations(requestId, preflight: true);
    try {
      final result = _parsePreflight(await _api.getJson(path), requestId);
      for (final (operation, observation) in observations) {
        operation.acceptPreflight(result, observation);
      }
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupPreflight> cancelPreflight(String requestId) async {
    _validateRequestId(requestId);
    final path = '/api/backup/native/preflights/$requestId/cancel';
    final operation = recovery.admitAction(
      kind: 'preflight-cancel',
      rootId: requestId,
    );
    final observation = operation.beginObservation();
    try {
      final result = _parsePreflight(
        await _api.postJson(path, const {}),
        requestId,
      );
      operation.acceptPreflight(result, observation);
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  PanelBackupPreflight _parsePreflight(Object? value, String requestId) {
    final result = PanelBackupPreflight.fromJson(value);
    if (result.requestId != requestId) {
      throw const FormatException('预检查响应与原请求标识不一致');
    }
    recovery.find(requestId, kind: 'preflight')?.validatePreflight(result);
    return result;
  }

  List<(PanelBackupOperation, int)> _observations(
    String rootId, {
    bool preflight = false,
  }) => [
    for (final operation in recovery.operations)
      if (operation.rootId == rootId &&
          !operation.usesReceipts &&
          !operation.isFileRequest &&
          operation.kind != 'job-cancel' &&
          operation.isPreflight == preflight)
        (operation, operation.beginObservation()),
  ];

  Future<Object> queryOperation(PanelBackupOperation operation) async {
    if (!identical(
      recovery.find(operation.requestId, kind: operation.kind),
      operation,
    )) {
      throw ArgumentError('原请求记录不属于当前面板');
    }
    if (operation.usesReceipts) {
      if (operation.isFollowupAction) return followupOriginalResult(operation);
      if (operation.isRestoreAction) return restoreOriginalResult(operation);
      return operation.isPreflight
          ? preflightOriginalResult(operation)
          : originalResult(operation);
    }
    if (operation.isFileRequest) return requestStatus(operation.requestId);
    if (operation.kind == 'job-cancel') return fetchJob(operation.rootId);
    if (operation.isPreflight) return fetchPreflight(operation.rootId);
    return fetchRestore(
      operation.rootId,
      expectedSchedulerOperationId: operation.kind == 'scheduler'
          ? operation.requestId
          : null,
      expectedDependencyOperationId:
          const {'dependencies', 'dependency-cleanup'}.contains(operation.kind)
          ? operation.requestId
          : null,
    );
  }

  Future<PanelBackupRestore> createRestore({
    required String requestId,
    required PanelBackupPreflight preflight,
    required List<String> items,
    required bool restoreDependencies,
    required bool confirmDataImpact,
  }) async {
    _validateRequestId(requestId);
    _validateRestoreScope(
      preflight,
      items,
      restoreDependencies,
      confirmDataImpact,
    );
    const path = '/api/backup/native/restores';
    final operation = recovery.admitRestore(
      requestId: requestId,
      preflight: preflight,
      items: items,
      restoreDependencies: restoreDependencies,
    );
    final observation = operation.beginObservation();
    try {
      final result = _parseRestore(
        await _api.postJson(path, {
          'request_id': requestId,
          'preflight_id': preflight.requestId,
          'archive_sha256': preflight.archiveSha256,
          'restore_items': items,
          'restore_dependencies': restoreDependencies,
          'confirm_data_impact': confirmDataImpact,
        }),
        requestId,
      );
      if (result.preflightId != preflight.requestId ||
          result.archiveSha256 != preflight.archiveSha256 ||
          result.items.length != items.length ||
          result.items.any((item) => !items.contains(item)) ||
          result.restoreDependencies != restoreDependencies) {
        throw const FormatException('恢复响应与原提交意图不一致');
      }
      operation.acceptRestore(result, observation);
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupRestore> fetchRestore(
    String requestId, {
    String? expectedDependencyOperationId,
    String? expectedSchedulerOperationId,
  }) async {
    _validateRequestId(requestId);
    if (expectedDependencyOperationId != null) {
      _validateRequestId(expectedDependencyOperationId);
    }
    if (expectedSchedulerOperationId != null) {
      _validateRequestId(expectedSchedulerOperationId);
    }
    final path = '/api/backup/native/restores/$requestId';
    final observations = _observations(requestId);
    try {
      final result = _parseRestore(await _api.getJson(path), requestId);
      if (expectedDependencyOperationId != null &&
          result.dependencies.operationId != expectedDependencyOperationId) {
        throw const FormatException('依赖查询响应不属于原操作');
      }
      if (expectedSchedulerOperationId != null &&
          result.scheduler.operationId != expectedSchedulerOperationId) {
        throw const FormatException('调度器查询响应不属于原操作');
      }
      for (final (operation, observation) in observations) {
        if (operation.kind == 'scheduler' &&
            result.scheduler.operationId != operation.requestId) {
          continue;
        }
        if (const {
              'dependencies',
              'dependency-cleanup',
            }.contains(operation.kind) &&
            result.dependencies.operationId != operation.requestId) {
          continue;
        }
        operation.acceptRestore(result, observation);
      }
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupRestore> resolveRestore({
    required String requestId,
    required bool restored,
    PanelBackupRestore? expectedRestore,
  }) async {
    _validateRequestId(requestId);
    final path = '/api/backup/native/restores/$requestId/resolve';
    final operation = recovery.admitAction(
      kind: 'restore-resolve',
      rootId: requestId,
      restore: expectedRestore,
      directoriesRestored: restored,
    );
    final observation = operation.beginObservation();
    try {
      final result = _parseRestore(
        await _api.postJson(path, {
          'outcome': restored ? 'restored' : 'not_applied',
          'confirm': true,
        }),
        requestId,
      );
      operation.acceptRestore(result, observation);
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupRestore> recoverRestoreDirectories(
    String requestId, {
    PanelBackupRestore? expectedRestore,
  }) async {
    _validateRequestId(requestId);
    final path = '/api/backup/native/restores/$requestId/recover-directories';
    final operation = recovery.admitAction(
      kind: 'directory-recovery',
      rootId: requestId,
      restore: expectedRestore,
    );
    final observation = operation.beginObservation();
    try {
      final result = _parseRestore(
        await _api.postJson(path, {'confirm': true}),
        requestId,
      );
      operation.acceptRestore(result, observation);
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupRestoresPage> fetchRestores({
    int limit = 25,
    int offset = 0,
  }) async {
    if (limit < 1 || limit > 100 || offset < 0 || offset > 100000) {
      throw ArgumentError('恢复历史分页参数无效');
    }
    const path = '/api/backup/native/restores';
    final query = Uri(
      queryParameters: {'limit': '$limit', 'offset': '$offset'},
    );
    try {
      return PanelBackupRestoresPage.fromJson(
        await _api.getJson('$path?${query.query}'),
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupMaintenance> fetchRestoreMaintenance() async {
    const path = '/api/backup/native/restore-maintenance';
    try {
      return PanelBackupMaintenance.fromJson(await _api.getJson(path));
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelDependencyMaintenancePage> fetchDependencyMaintenance({
    int offset = 0,
    int limit = 25,
  }) async {
    if (offset < 0 || offset > 100000 || limit < 1 || limit > 100) {
      throw ArgumentError('依赖现场分页参数无效');
    }
    const path = '/api/backup/native/dependency-maintenance';
    try {
      final page = PanelDependencyMaintenancePage.fromJson(
        await _api.getJson('$path?offset=$offset&limit=$limit'),
      );
      if (page.offset != offset || page.limit != limit) {
        throw const FormatException('依赖现场响应不属于原分页请求');
      }
      return page;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelDependencyMaintenance> fetchDependencyEvidence(
    String requestId,
    String operationId,
  ) async {
    _validateRequestId(requestId);
    _validateRequestId(operationId);
    final path =
        '/api/backup/native/dependency-maintenance/$requestId/$operationId';
    return _parseDependencyEvidence(
      await _api.getJson(path),
      requestId,
      operationId,
      path,
    );
  }

  Future<PanelDependencyMaintenance> cleanupOrphanDependency(
    PanelDependencyMaintenance evidence,
  ) async {
    _validateRequestId(evidence.requestId);
    _validateRequestId(evidence.operationId);
    if (!evidence.cleanupAllowed ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(evidence.version)) {
      throw ArgumentError('此依赖现场不能清理');
    }
    final path =
        '/api/backup/native/dependency-maintenance/${evidence.identity}/cleanup';
    return _parseDependencyEvidence(
      await _api.postJson(path, {'confirm': true, 'version': evidence.version}),
      evidence.requestId,
      evidence.operationId,
      path,
    );
  }

  PanelDependencyMaintenance _parseDependencyEvidence(
    Object? value,
    String requestId,
    String operationId,
    String path,
  ) {
    try {
      if (value is! Map<String, dynamic> || value['ok'] != true) {
        throw const FormatException('依赖现场响应无效');
      }
      final row = PanelDependencyMaintenance.fromJson(value['dependency']);
      if (row.requestId != requestId || row.operationId != operationId) {
        throw const FormatException('依赖现场响应不属于原操作');
      }
      return row;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelDirectoryMaintenancePage> fetchDirectoryMaintenance({
    int offset = 0,
    int limit = 25,
    bool includeFinalized = false,
  }) async {
    if (offset < 0 || offset > 100000 || limit < 1 || limit > 100) {
      throw ArgumentError('目录现场分页参数无效');
    }
    const path = '/api/backup/native/directory-maintenance';
    try {
      final result = PanelDirectoryMaintenancePage.fromJson(
        await _api.getJson(
          '$path?offset=$offset&limit=$limit'
          '${includeFinalized ? '&include_finalized=1' : ''}',
          recoveryRestoreId: recoveryRestoreId,
          expectedInstallation: expectedInstallation,
        ),
      );
      if (result.offset != offset || result.limit != limit) {
        throw const FormatException('目录现场响应不属于原分页请求');
      }
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelDirectoryMaintenance> fetchDirectoryEvidence(
    String requestId, {
    void Function()? beforeAcceptResponse,
  }) async {
    _validateRequestId(requestId);
    final path = '/api/backup/native/directory-maintenance/$requestId';
    return _parseDirectoryEvidence(
      await _api.getJson(
        path,
        recoveryRestoreId: recoveryRestoreId,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      ),
      requestId,
      path,
    );
  }

  Future<PanelDirectoryMaintenance> recoverOrphanDirectory(
    PanelDirectoryMaintenance evidence,
  ) async {
    _validateRequestId(evidence.requestId);
    if (!evidence.recoverAllowed ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(evidence.version)) {
      throw ArgumentError('此目录现场不能恢复');
    }
    final path =
        '/api/backup/native/directory-maintenance/${evidence.requestId}/recover';
    final result = _parseDirectoryEvidence(
      await _api.postJson(path, {'confirm': true, 'version': evidence.version}),
      evidence.requestId,
      path,
    );
    if (!const {'restored', 'not_applied'}.contains(result.outcome) ||
        result.restoreItems.join(',') != evidence.restoreItems.join(',')) {
      throw PanelApiException('目录恢复响应尚未确认原现场结果', path: path);
    }
    return result;
  }

  PanelDirectoryMaintenance _parseDirectoryEvidence(
    Object? value,
    String requestId,
    String path,
  ) {
    try {
      if (value is! Map<String, dynamic> || value['ok'] != true) {
        throw const FormatException('目录现场响应无效');
      }
      final result = PanelDirectoryMaintenance.fromJson(value['directory']);
      if (result.requestId != requestId) {
        throw const FormatException('目录现场响应不属于原请求');
      }
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelDirectoryMaintenance> finalizeOrphanDirectory(
    PanelDirectoryMaintenance evidence,
  ) async {
    _validateRequestId(evidence.requestId);
    if (!evidence.finalizeAllowed ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(evidence.version)) {
      throw ArgumentError('此目录现场不能结束维护');
    }
    final path =
        '/api/backup/native/directory-maintenance/${evidence.requestId}/finalize';
    final result = _parseDirectoryEvidence(
      await _api.postJson(path, {'confirm': true, 'version': evidence.version}),
      evidence.requestId,
      path,
    );
    if (result.state != 'finalized' ||
        result.outcome != evidence.outcome ||
        result.restoreItems.join(',') != evidence.restoreItems.join(',')) {
      throw PanelApiException('现场结束响应尚未确认原目录结果', path: path);
    }
    return result;
  }

  Future<PanelBackupMaintenance> acknowledgeRestoreMaintenance(
    String eventId,
  ) async {
    _validateRequestId(eventId);
    final path = '/api/backup/native/restore-maintenance/$eventId/ack';
    try {
      return PanelBackupMaintenance.fromJson(
        await _api.postJson(path, const {}),
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupRestore> reloadScheduler({
    required String requestId,
    required String operationId,
    bool confirmRetry = false,
    PanelBackupRestore? expectedRestore,
  }) => _postRestoreFollowup(
    requestId,
    'scheduler-reload',
    operationId,
    confirmRetry,
    expectedRestore,
  );

  Future<PanelBackupRestore> installRestoreDependencies({
    required String requestId,
    required String operationId,
    bool confirmRetry = false,
    PanelBackupRestore? expectedRestore,
  }) => _postRestoreFollowup(
    requestId,
    'dependencies',
    operationId,
    confirmRetry,
    expectedRestore,
  );

  Future<PanelBackupRestore> cleanupRestoreDependencies({
    required String requestId,
    required String operationId,
    PanelBackupRestore? expectedRestore,
  }) async {
    _validateRequestId(requestId);
    _validateRequestId(operationId);
    final path = '/api/backup/native/restores/$requestId/dependencies/cleanup';
    final operation = recovery.admitAction(
      kind: 'dependency-cleanup',
      rootId: requestId,
      operationId: operationId,
      restore: expectedRestore,
    );
    final observation = operation.beginObservation();
    try {
      final result = _parseRestore(
        await _api.postJson(path, {'operation_id': operationId}),
        requestId,
      );
      if (result.dependencies.operationId != operationId) {
        throw const FormatException('依赖清理响应不属于原操作');
      }
      operation.acceptRestore(result, observation);
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupRestore> _postRestoreFollowup(
    String requestId,
    String operation,
    String operationId,
    bool confirmRetry,
    PanelBackupRestore? expectedRestore,
  ) async {
    _validateRequestId(requestId);
    _validateRequestId(operationId);
    final path = '/api/backup/native/restores/$requestId/$operation';
    final record = recovery.admitAction(
      kind: operation == 'scheduler-reload' ? 'scheduler' : 'dependencies',
      rootId: requestId,
      operationId: operationId,
      confirmRetry: confirmRetry,
      restore: expectedRestore,
    );
    final observation = record.beginObservation();
    try {
      final result = _parseRestore(
        await _api.postJson(path, {
          'operation_id': operationId,
          'confirm_retry': confirmRetry,
        }),
        requestId,
      );
      record.acceptRestore(result, observation);
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  PanelBackupRestore _parseRestore(Object? value, String requestId) {
    final result = PanelBackupRestore.fromJson(value);
    if (result.requestId != requestId) {
      throw const FormatException('恢复响应与原请求标识不一致');
    }
    recovery.find(requestId, kind: 'restore')?.validateRestore(result);
    return result;
  }

  Future<PanelBackupRequest> create({
    required String requestId,
    required List<String> items,
    bool confirmRetry = false,
  }) async {
    _validateRequestId(requestId);
    if (items.isEmpty ||
        items.any((item) => !const {'data', 'scripts'}.contains(item)) ||
        items.toSet().length != items.length) {
      throw ArgumentError('备份范围无效');
    }
    final operation = recovery.admitCreate(requestId, items);
    final observation = operation.beginObservation();
    const path = '/api/backup/native/jobs';
    try {
      final value = await _api.postJson(path, {
        'request_id': requestId,
        'items': operation.items,
        if (confirmRetry) 'confirm_retry': true,
      });
      if (value is! Map<String, dynamic> ||
          value['ok'] != true ||
          value['accepted'] != true ||
          value['request_id'] != requestId ||
          (value['job'] != null && value['job'] is! Map<String, dynamic>)) {
        throw const FormatException('备份受理响应与原请求不一致');
      }
      final job = value['job'] as Map<String, dynamic>?;
      if (job != null && (job['id'] != requestId || job['active'] is! bool)) {
        throw const FormatException('备份作业不属于原请求');
      }
      final result = PanelBackupRequest.fromJson({
        'ok': true,
        'request': {
          'request_id': requestId,
          'kind': 'create',
          'status': job?['status'] ?? 'unknown',
          'active': job?['active'] ?? false,
          'accepted': true,
          'items': job == null ? operation.items : job['items'],
        },
      });
      operation.accept(result, observation);
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<Map<String, dynamic>> cancel(String jobId) async {
    _validateId(jobId);
    final path = '/api/backup/native/jobs/$jobId/cancel';
    final operation = recovery.admitAction(kind: 'job-cancel', rootId: jobId);
    final observation = operation.beginObservation();
    try {
      final result = _responseMap(await _api.postJson(path, const {}), path);
      if (result['job_id'] != jobId) {
        throw const FormatException('取消响应不属于原备份作业');
      }
      if (result['job'] != null) {
        operation.acceptJob(
          PanelBackupJob.fromJson(result['job']),
          observation,
        );
      }
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelBackupRequest> deleteFile({
    required String requestId,
    required PanelBackupFile file,
  }) async {
    _validateRequestId(requestId);
    _validateArchiveFilename(file.name);
    _validateDigest(file.version);
    const path = '/api/backup/native/files/delete';
    final operation = recovery.admitDelete(requestId, file);
    final observation = operation.beginObservation();
    try {
      final value = await _api.postJson(path, {
        'request_id': requestId,
        'filename': operation.filename,
        'version': operation.version,
      });
      if (value is! Map<String, dynamic> ||
          value['ok'] != true ||
          value['accepted'] != true ||
          value['deleted'] != true ||
          value['status'] != 'deleted') {
        throw const FormatException('备份删除响应未确认结果');
      }
      final result = PanelBackupRequest.fromJson({
        'ok': true,
        'request': {
          'request_id': value['request_id'],
          'kind': 'delete',
          'status': 'succeeded',
          'active': false,
          'accepted': value['accepted'],
          'deleted': value['deleted'],
          'filename': value['filename'],
          'version': value['version'],
        },
      });
      operation.accept(result, observation);
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<int> downloadFile({
    required PanelBackupFile file,
    required String destinationPath,
    required void Function(int receivedBytes, int? totalBytes) onProgress,
    String? expectedInstallation,
  }) {
    final query = Uri(queryParameters: {'version': file.version});
    final path =
        '/api/backup/native/files/${Uri.encodeComponent(file.name)}/download?${query.query}';
    return _api.downloadFile(
      path,
      destinationPath: destinationPath,
      onProgress: onProgress,
      expectedInstallation: expectedInstallation,
    );
  }

  static Map<String, dynamic> _responseMap(Object? value, String path) {
    if (value is! Map<String, dynamic>) {
      throw PanelApiException('备份操作响应格式无效', path: path);
    }
    return value;
  }

  static void _validatePage(int page, int limit) {
    if (page < 1 || page > 100000 || limit < 1 || limit > 100) {
      throw ArgumentError('备份分页参数无效');
    }
  }

  static void _validateId(String jobId) {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(jobId)) {
      throw ArgumentError('备份作业标识无效');
    }
  }

  static void _validateRequestId(String requestId) {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(requestId)) {
      throw ArgumentError('备份请求标识无效');
    }
  }

  static void _validateDigest(String digest) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw ArgumentError('归档摘要无效');
    }
  }

  static void _validateArchiveFilename(String filename) {
    final lower = filename.toLowerCase();
    if (filename.isEmpty ||
        filename.length > 255 ||
        filename != filename.trim() ||
        filename.contains('/') ||
        filename.contains('\\') ||
        filename.contains(':') ||
        filename.codeUnits.any((unit) => unit < 32 || unit == 127) ||
        !const ['.tar.gz', '.tgz', '.tar', '.zip'].any(lower.endsWith)) {
      throw ArgumentError('备份文件名或格式无效');
    }
  }
}
