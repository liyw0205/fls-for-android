import '../models/panel_script_file.dart';
import '../models/panel_script_file_receipt.dart';
import '../models/panel_script_rename_receipt.dart';
import 'panel_action_recovery.dart';
import 'panel_action_store.dart';
import 'panel_api_client.dart';
import 'panel_directory_delete_manager.dart';

class PanelScriptFilesManager {
  PanelScriptFilesManager(this._api);

  final PanelApiClient _api;
  PanelDirectoryDeleteManager get directoryDeletion =>
      PanelDirectoryDeleteManager(_api);
  ({String requestId, bool recorded})? _lastFileProtocol;
  ({String requestId, bool recorded})? _lastRenameProtocol;

  bool get hasRenameRecovery => _api.actionStore != null;
  bool? usesRenameReceipts(String requestId) =>
      _lastRenameProtocol?.requestId == requestId
      ? _lastRenameProtocol?.recorded
      : null;

  Future<PanelActionRecord> renameRecord(String requestId) async {
    final store = _api.actionStore;
    if (store == null || !PanelActionRecord.validId(requestId)) {
      throw const PanelApiException('未找到可核对的改名操作记录');
    }
    final rows = (await store.load(_api.panelId))
        .where(
          (row) => row.kind == 'script_rename' && row.requestId == requestId,
        )
        .toList();
    if (rows.length != 1) {
      throw const PanelApiException('原改名记录缺失或身份不明确，结果仍未知');
    }
    return rows.single;
  }

  Future<PanelScriptRenameReceipt> queryRenameAction(
    String requestId, {
    String? expectedInstallation,
  }) async {
    final record = await renameRecord(requestId);
    if (expectedInstallation != null &&
        record.installationId != expectedInstallation) {
      throw const PanelApiException('原改名记录的面板身份已变化');
    }
    return (await PanelActionRecoveryManager(
      _api,
      _api.actionStore!,
    ).query(record)).scriptRename!;
  }

  Future<Object?> _mutateRename(
    String path,
    Map<String, Object?> body, {
    required String operationId,
    required String action,
    String? requestId,
    String? expectedInstallation,
    void Function()? beforeDispatch,
  }) async {
    final guard = _api.captureMutationDispatch();
    void check() {
      guard();
      beforeDispatch?.call();
    }

    check();
    var recorded = false;
    if (hasRenameRecovery) {
      if (requestId == null || !PanelActionRecord.validId(requestId)) {
        throw const PanelApiException('改名操作标识无效，未提交操作');
      }
      Object? capability;
      try {
        capability = await _api.getJson(
          '/api/script-rename-actions/capabilities',
          expectedInstallation: expectedInstallation,
        );
        recorded = true;
      } on PanelApiException catch (error) {
        if (error.statusCode != 404) rethrow;
      }
      if (recorded &&
          (capability is! Map<String, dynamic> ||
              capability['ok'] != true ||
              capability['script_rename_receipts'] is! int ||
              capability['script_rename_receipts'] != 1)) {
        throw const PanelApiException('改名操作能力响应无效，未提交操作');
      }
    }
    if (requestId != null) {
      _lastRenameProtocol = (requestId: requestId, recorded: recorded);
    }
    check();
    if (action == 'reload' && !recorded) {
      throw const PanelApiException('当前面板不支持单独重载，请升级 FLS');
    }
    final payload = await _api.postJson(
      path,
      {
        ...body,
        if (recorded) 'request_id': requestId,
        if (recorded) 'record_result': true,
      },
      beforeSend: check,
      expectedInstallation: expectedInstallation,
    );
    if (recorded) {
      try {
        final receipt = PanelScriptRenameReceipt.fromJson(
          payload is Map<String, dynamic> ? payload['receipt'] : null,
          requestId!,
        );
        if (receipt.operationId != operationId ||
            receipt.action != action ||
            receipt.state != 'recorded' ||
            receipt.saved != true ||
            receipt.reloadStatus != 'succeeded') {
          throw const FormatException('改名响应与原请求不匹配');
        }
      } on FormatException catch (error) {
        throw PanelApiException(error.message, path: path);
      }
    }
    return payload;
  }

  bool get hasFileRecovery => _api.actionStore != null;
  bool? usesFileReceipts(String requestId) =>
      _lastFileProtocol?.requestId == requestId
      ? _lastFileProtocol?.recorded
      : null;

  Future<PanelScriptFileReceipt> queryFileAction(String requestId) async {
    final store = _api.actionStore;
    if (store == null || !PanelActionRecord.validId(requestId)) {
      throw const PanelApiException('未找到可核对的文件操作记录');
    }
    final rows = (await store.load(_api.panelId))
        .where((row) => row.kind == 'script_file' && row.requestId == requestId)
        .toList();
    if (rows.length != 1) {
      throw const PanelApiException('原文件记录缺失或身份不明确，结果仍未知');
    }
    return (await PanelActionRecoveryManager(
      _api,
      store,
    ).query(rows.single)).scriptFile!;
  }

  Future<Object?> _mutateFile(
    String method,
    Map<String, Object?> body, {
    String? requestId,
    void Function()? beforeDispatch,
  }) async {
    final guard = _api.captureMutationDispatch();
    void check() {
      guard();
      beforeDispatch?.call();
    }

    check();
    var recorded = false;
    if (hasFileRecovery) {
      if (requestId == null || !PanelActionRecord.validId(requestId)) {
        throw const PanelApiException('文件操作标识无效，未提交操作');
      }
      Object? capability;
      try {
        capability = await _api.getJson(
          '/api/script-file-actions/capabilities',
        );
        recorded = true;
      } on PanelApiException catch (error) {
        if (error.statusCode != 404) rethrow;
      }
      if (recorded &&
          (capability is! Map<String, dynamic> ||
              capability['ok'] != true ||
              capability['script_file_receipts'] is! int ||
              capability['script_file_receipts'] != 1)) {
        throw const PanelApiException('文件操作能力响应无效，未提交操作');
      }
    }
    if (requestId != null) {
      _lastFileProtocol = (requestId: requestId, recorded: recorded);
    }
    check();
    final input = {
      ...body,
      if (recorded) 'request_id': requestId,
      if (recorded) 'record_result': true,
    };
    const path = '/api/scripts/file';
    final payload = await switch (method) {
      'POST' => _api.postJson(path, input, beforeSend: check),
      'PUT' => _api.putJson(path, input, beforeSend: check),
      _ => _api.deleteJson(path, input, beforeSend: check),
    };
    if (recorded) {
      try {
        final receipt = PanelScriptFileReceipt.fromJson(
          payload is Map<String, dynamic> ? payload['receipt'] : null,
          requestId!,
        );
        final action = method == 'POST'
            ? 'create_${body['kind']}'
            : method == 'PUT'
            ? 'edit'
            : 'delete';
        if (receipt.action != action ||
            receipt.state != 'recorded' ||
            receipt.saved != true) {
          throw const FormatException('文件操作响应与原请求不匹配');
        }
      } on FormatException catch (error) {
        throw PanelApiException(error.message, path: path);
      }
    }
    return payload;
  }

  Future<PanelScriptFilePage> fetchTree({
    String path = '',
    String query = '',
    int page = 1,
    int limit = 50,
  }) async {
    if (page < 1 || limit < 1 || limit > 100) {
      throw ArgumentError('脚本目录分页参数无效');
    }
    final uri = Uri(
      path: '/api/scripts/tree',
      queryParameters: {
        'path': path,
        'q': query,
        'page': '$page',
        'limit': '$limit',
      },
    );
    final payload = await _api.getJson(uri.toString());
    try {
      return PanelScriptFilePage.fromJson(payload);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: '/api/scripts/tree');
    }
  }

  Future<PanelScriptFileSnapshot> fetchFile(String path) async {
    _requireRelativePath(path);
    final uri = Uri(path: '/api/scripts/file', queryParameters: {'path': path});
    final payload = await _api.getJson(uri.toString());
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('脚本文件响应格式无效');
      }
      return PanelScriptFileSnapshot.fromJson(payload['file']);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: '/api/scripts/file');
    }
  }

  Future<int> downloadFile({
    required String path,
    required String destinationPath,
    required void Function(int receivedBytes, int? totalBytes) onProgress,
  }) {
    _requireRelativePath(path);
    final uri = Uri(
      path: '/api/scripts/download',
      queryParameters: {'path': path},
    );
    return _api.downloadFile(
      uri.toString(),
      destinationPath: destinationPath,
      onProgress: onProgress,
    );
  }

  Future<PanelScriptFileSnapshot> saveFile({
    required String path,
    required String content,
    required String revision,
    String? requestId,
    void Function()? beforeDispatch,
  }) async {
    _requireRelativePath(path);
    final payload = await _mutateFile(
      'PUT',
      {'path': path, 'content': content, 'revision': revision},
      requestId: requestId,
      beforeDispatch: beforeDispatch,
    );
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('脚本保存响应格式无效');
      }
      return PanelScriptFileSnapshot.fromJson(payload['file']);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: '/api/scripts/file');
    }
  }

  Future<void> createFile({
    required String path,
    required String kind,
    String content = '',
    String? requestId,
    void Function()? beforeDispatch,
  }) async {
    _requireRelativePath(path);
    if (!const {'file', 'directory'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind');
    }
    final payload = await _mutateFile(
      'POST',
      {'path': path, 'kind': kind, 'content': content},
      requestId: requestId,
      beforeDispatch: beforeDispatch,
    );
    if (payload is! Map<String, dynamic> ||
        payload['ok'] != true ||
        payload['path'] != path ||
        payload['kind'] != kind) {
      throw const PanelApiException('脚本创建响应格式无效');
    }
  }

  Future<PanelScriptDeletePreview> previewDelete(String path) async {
    _requireRelativePath(path);
    final uri = Uri(
      path: '/api/scripts/delete/preview',
      queryParameters: {'path': path},
    );
    final payload = await _api.getJson(uri.toString());
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('脚本删除预览响应格式无效');
      }
      return PanelScriptDeletePreview.fromJson(payload['preview']);
    } on FormatException catch (error) {
      throw PanelApiException(
        error.message,
        path: '/api/scripts/delete/preview',
      );
    }
  }

  Future<void> deleteFile({
    required String path,
    required String revision,
    required bool confirmReferences,
    String? requestId,
    void Function()? beforeDispatch,
  }) async {
    _requireRelativePath(path);
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(revision)) {
      throw ArgumentError('脚本删除确认版本无效');
    }
    final payload = await _mutateFile(
      'DELETE',
      {
        'path': path,
        'revision': revision,
        'confirm_references': confirmReferences,
      },
      requestId: requestId,
      beforeDispatch: beforeDispatch,
    );
    if (payload is! Map<String, dynamic> ||
        payload['ok'] != true ||
        payload['deleted'] != true ||
        payload['path'] != path) {
      throw const PanelApiException('脚本删除响应格式无效');
    }
  }

  Future<PanelScriptRenamePreview> previewRename({
    required String path,
    required String newName,
  }) async {
    _requireRelativePath(path);
    _requireName(newName);
    final uri = Uri(
      path: '/api/scripts/rename/preview',
      queryParameters: {'path': path, 'new_name': newName},
    );
    final payload = await _api.getJson(uri.toString());
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('脚本改名预览响应格式无效');
      }
      return PanelScriptRenamePreview.fromJson(payload['preview']);
    } on FormatException catch (error) {
      throw PanelApiException(
        error.message,
        path: '/api/scripts/rename/preview',
      );
    }
  }

  Future<PanelScriptRenameOperation> renameFile({
    required String path,
    required String newName,
    required String revision,
    required String operationId,
    required List<PanelScriptRenameReferenceUpdate> references,
    void Function()? beforeDispatch,
  }) async {
    _requireRelativePath(path);
    _requireName(newName);
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(revision) ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(operationId) ||
        references.length > 200) {
      throw ArgumentError('脚本改名确认信息无效');
    }
    final payload = await _mutateRename(
      '/api/scripts/rename',
      {
        'path': path,
        'new_name': newName,
        'revision': revision,
        'operation_id': operationId,
        'references': references
            .map(
              (reference) => {
                'task_id': reference.taskId,
                'command': reference.command,
                'config_path': reference.configPath,
              },
            )
            .toList(growable: false),
      },
      operationId: operationId,
      action: 'rename',
      requestId: operationId,
      beforeDispatch: beforeDispatch,
    );
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('脚本改名响应格式无效');
      }
      final operation = PanelScriptRenameOperation.fromJson(
        payload['operation'],
      );
      if (operation.id != operationId) throw const FormatException('改名操作身份不匹配');
      return operation;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: '/api/scripts/rename');
    }
  }

  Future<PanelScriptRenameOperation> fetchRenameOperation(
    String operationId, {
    String? expectedInstallation,
  }) async {
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(operationId)) {
      throw ArgumentError.value(operationId, 'operationId');
    }
    final payload = await _api.getJson(
      '/api/scripts/rename/$operationId',
      expectedInstallation: expectedInstallation,
    );
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('脚本改名状态响应格式无效');
      }
      final operation = PanelScriptRenameOperation.fromJson(
        payload['operation'],
      );
      if (operation.id != operationId) throw const FormatException('改名现场身份不匹配');
      return operation;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: '/api/scripts/rename');
    }
  }

  Future<PanelScriptRenameOperation> recoverRename({
    required String operationId,
    required String action,
    String? requestId,
    String? expectedInstallation,
    void Function()? beforeDispatch,
  }) async {
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(operationId) ||
        !const {'resume', 'rollback', 'reload'}.contains(action) ||
        requestId != null && requestId == operationId) {
      throw ArgumentError('脚本改名恢复参数无效');
    }
    final payload = await _mutateRename(
      '/api/scripts/rename/$operationId/recovery',
      {'action': action},
      operationId: operationId,
      action: action,
      requestId: requestId,
      expectedInstallation: expectedInstallation,
      beforeDispatch: beforeDispatch,
    );
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('脚本改名恢复响应格式无效');
      }
      final operation = PanelScriptRenameOperation.fromJson(
        payload['operation'],
      );
      if (operation.id != operationId) throw const FormatException('改名恢复身份不匹配');
      return operation;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: '/api/scripts/rename');
    }
  }

  static void _requireRelativePath(String path) {
    if (path.isEmpty ||
        path.startsWith('/') ||
        path.contains('\\') ||
        path.contains('\u0000') ||
        path
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw ArgumentError.value(path, 'path', '脚本路径无效');
    }
  }

  static void _requireName(String name) {
    if (name.trim().isEmpty ||
        name != name.trim() ||
        name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains('\\') ||
        name.contains('\u0000') ||
        name.endsWith('.') ||
        name.endsWith(' ') ||
        name.contains(':')) {
      throw ArgumentError.value(name, 'name', '脚本名称无效');
    }
  }
}

class PanelScriptRenameReferenceUpdate {
  const PanelScriptRenameReferenceUpdate({
    required this.taskId,
    required this.command,
    required this.configPath,
  });

  final String taskId;
  final String command;
  final String configPath;
}
