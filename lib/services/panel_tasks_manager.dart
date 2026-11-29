import 'dart:math';

import '../models/panel_collection.dart';
import '../models/panel_task_detail.dart';
import '../models/panel_task_config.dart';
import '../models/panel_task_draft.dart';
import '../models/panel_task_page.dart';
import '../models/panel_task_summary.dart';
import '../models/panel_task_save.dart';
import 'panel_action_recovery.dart';
import 'panel_action_store.dart';
import 'panel_api_client.dart';

class PanelTasksManager {
  PanelTasksManager(this._api);

  final PanelApiClient _api;
  final Map<String, PanelTaskConfigRecovery> _configRecoveries = {};
  ({String requestId, bool recorded})? _lastTaskSaveProtocol;

  bool get hasTaskSaveRecovery => _api.actionStore != null;
  bool? usesTaskSaveReceipts(String requestId) =>
      _lastTaskSaveProtocol?.requestId == requestId
      ? _lastTaskSaveProtocol?.recorded
      : null;

  Future<PanelTaskSaveReceipt> queryTaskSave(String requestId) async {
    final store = _api.actionStore;
    if (store == null || !PanelActionRecord.validId(requestId)) {
      throw const PanelApiException('未找到可核对的任务保存记录');
    }
    final rows = (await store.load(_api.panelId))
        .where((row) => row.kind == 'task_save' && row.requestId == requestId)
        .toList();
    if (rows.length != 1) {
      throw const PanelApiException('原保存记录缺失或身份不明确，结果仍未知');
    }
    return (await PanelActionRecoveryManager(
      _api,
      store,
    ).query(rows.single)).taskSave!;
  }

  Future<bool> _taskSaveSupported() async {
    if (!hasTaskSaveRecovery) return false;
    const path = '/api/task-save/capabilities';
    Object? result;
    try {
      result = await _api.getJson(path);
    } on PanelApiException catch (error) {
      if (error.statusCode == 404) return false;
      rethrow;
    }
    if (result is! Map<String, dynamic> ||
        result['ok'] != true ||
        result['task_save_receipts'] is! int ||
        result['task_save_receipts'] != 1) {
      throw const PanelApiException('任务保存能力响应无效，未提交操作');
    }
    return true;
  }

  PanelTaskConfigRecovery configRecoveryFor(String taskId) =>
      _configRecoveries.putIfAbsent(taskId, PanelTaskConfigRecovery.new);

  String _configPath(String taskId) =>
      '/api/tasks/${Uri.encodeComponent(taskId)}/config-file';

  Future<PanelTaskConfigSnapshot> fetchTaskConfig(String taskId) async {
    final path = _configPath(taskId);
    final payload = await _api.getJson(path);
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('任务配置响应格式无效');
      }
      final file = PanelTaskConfigSnapshot.fromJson(payload['file']);
      if (file.taskId != taskId) {
        throw const FormatException('任务配置与当前任务不匹配');
      }
      return file;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelTaskConfigSubmission> saveTaskConfig(
    PanelTaskConfigSnapshot file, {
    required String content,
    required String requestId,
  }) async {
    final path = _configPath(file.taskId);
    final payload = await _api.postJson(path, {
      'request_id': requestId,
      'path': file.path,
      'expected_revision': file.revision,
      'content': content,
    });
    final result = _configSubmission(payload, path, file.taskId, requestId);
    if (result.path != file.path) {
      throw PanelApiException('提交回执与配置路径不匹配', path: path);
    }
    return result;
  }

  Future<PanelTaskConfigSubmission> fetchTaskConfigRequest(
    String taskId,
    String requestId,
  ) async {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(requestId)) {
      throw ArgumentError('配置提交 ID 无效');
    }
    final path = '${_configPath(taskId)}/requests/$requestId';
    return _configSubmission(await _api.getJson(path), path, taskId, requestId);
  }

  PanelTaskConfigSubmission _configSubmission(
    Object? payload,
    String path,
    String taskId,
    String requestId,
  ) {
    try {
      final result = PanelTaskConfigSubmission.fromJson(payload);
      if (result.taskId != taskId || result.requestId != requestId) {
        throw const FormatException('提交回执与原请求不匹配');
      }
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelCollectionPage> fetchCollections({
    String query = '',
    int page = 1,
    int limit = 50,
  }) async {
    final queryString = Uri(
      queryParameters: {'q': query, 'page': '$page', 'limit': '$limit'},
    ).query;
    const path = '/api/collections';
    final payload = await _api.getJson('$path?$queryString');
    try {
      return PanelCollectionPage.fromJson(payload);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelCollectionTaskPage> fetchCollectionTasks(
    String collectionId, {
    String view = 'members',
    String query = '',
    int page = 1,
    int limit = 50,
  }) async {
    if (!const {'members', 'available'}.contains(view)) {
      throw ArgumentError.value(view, 'view', '合集任务视图无效');
    }
    final path = '/api/collection/${Uri.encodeComponent(collectionId)}';
    final queryString = Uri(
      queryParameters: {
        'view': view,
        'q': query,
        'page': '$page',
        'limit': '$limit',
      },
    ).query;
    final payload = await _api.getJson('$path?$queryString');
    try {
      return PanelCollectionTaskPage.fromJson(payload);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<Map<String, dynamic>> saveCollection({
    required String requestId,
    required String name,
    required String remark,
    String collectionId = '',
    String? collectionVersion,
  }) async {
    final payload = await _api.postJson('/api/collection/save', {
      'request_id': requestId,
      'collection_id': collectionId,
      'name': name,
      'remark': remark,
      ...?collectionVersion == null
          ? null
          : {'collection_version': collectionVersion},
    });
    return _collectionMutationPayload(payload, '/api/collection/save');
  }

  Future<Map<String, dynamic>> addTasksToCollection({
    required String collectionId,
    required List<String> taskIds,
    required Map<String, String> expectedCollections,
    required String requestId,
  }) async {
    final path =
        '/api/collection/add-task/${Uri.encodeComponent(collectionId)}';
    try {
      final payload = await _api.postJson(path, {
        'request_id': requestId,
        'task_ids': taskIds,
        'expected_collections': expectedCollections,
      });
      return _collectionMutationPayload(payload, path);
    } on PanelApiException catch (error) {
      if (error.data != null) {
        return Map<String, dynamic>.unmodifiable(error.data!);
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> removeTasksFromCollections({
    required List<String> taskIds,
    required Map<String, String> expectedCollections,
    required String requestId,
  }) async {
    const path = '/api/task/bulk-action';
    try {
      final payload = await _api.postJson(path, {
        'action': 'clear_collection',
        'task_ids': taskIds,
        'request_id': requestId,
        'expected_collections': expectedCollections,
      });
      return _collectionMutationPayload(payload, path);
    } on PanelApiException catch (error) {
      if (error.data != null) {
        return Map<String, dynamic>.unmodifiable(error.data!);
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> removeTaskFromCollection({
    required String taskId,
    required String collectionId,
    required String requestId,
  }) async {
    final path =
        '/api/task/action/clear_collection/${Uri.encodeComponent(taskId)}';
    final payload = await _api.postJson(path, {
      'request_id': requestId,
      'expected_collection': collectionId,
    });
    return _collectionMutationPayload(payload, path);
  }

  Future<Map<String, dynamic>> deleteCollection({
    required String collectionId,
    required List<String> expectedMembers,
    required String collectionVersion,
    required String requestId,
  }) async {
    final path = '/api/collection/delete/${Uri.encodeComponent(collectionId)}';
    final payload = await _api.postJson(path, {
      'request_id': requestId,
      'expected_members': expectedMembers,
      'collection_version': collectionVersion,
    });
    return _collectionMutationPayload(payload, path);
  }

  static String newRequestId() {
    final random = Random.secure();
    return List<int>.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  Map<String, dynamic> _collectionMutationPayload(
    Object? payload,
    String path,
  ) {
    if (payload is! Map<String, dynamic>) {
      throw PanelApiException('合集操作响应格式无效', path: path);
    }
    if (payload['ok'] != true && payload['msg'] == null) {
      final message = payload['msg']?.toString();
      throw PanelApiException(
        message?.trim().isNotEmpty == true ? message!.trim() : '合集操作失败',
        path: path,
      );
    }
    return Map<String, dynamic>.unmodifiable(payload);
  }

  Future<PanelTaskFormOptions> fetchTaskFormOptions() async {
    final payload = await _api.getJson('/api/tasks/form-options');
    try {
      return PanelTaskFormOptions.fromJson(payload);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: '/api/tasks/form-options');
    }
  }

  Future<Map<String, dynamic>> createTask(
    PanelTaskDraft task, {
    required String requestId,
    void Function()? beforeDispatch,
  }) async {
    final guard = _api.captureMutationDispatch();
    final recorded = await _taskSaveSupported();
    _lastTaskSaveProtocol = (requestId: requestId, recorded: recorded);
    void check() {
      guard();
      beforeDispatch?.call();
    }

    check();
    final payload = await _api.postJson('/api/tasks', {
      'request_id': requestId,
      'task': task.toJson(),
      if (recorded) 'record_result': true,
    }, beforeSend: check);
    if (recorded) _validateSavedTask(payload, requestId, 'create', requestId);
    return _savedTaskPayload(payload, '/api/tasks');
  }

  Future<Map<String, dynamic>> updateTask(
    String taskId,
    PanelTaskDraft task, {
    required String expectedUpdatedAt,
    String? requestId,
    void Function()? beforeDispatch,
  }) async {
    final guard = _api.captureMutationDispatch();
    final recorded = await _taskSaveSupported();
    void check() {
      guard();
      beforeDispatch?.call();
    }

    check();
    final id = requestId ?? newRequestId();
    _lastTaskSaveProtocol = (requestId: id, recorded: recorded);
    final path = '/api/tasks/${Uri.encodeComponent(taskId)}';
    final payload = await _api.putJson(path, {
      'expected_updated_at': expectedUpdatedAt,
      'task': task.toJson(),
      if (recorded) 'record_result': true,
      if (recorded) 'request_id': id,
    }, beforeSend: check);
    if (recorded) _validateSavedTask(payload, id, 'edit', taskId);
    return _savedTaskPayload(payload, path);
  }

  void _validateSavedTask(
    Object? payload,
    String requestId,
    String action,
    String taskId,
  ) {
    try {
      final receipt = PanelTaskSaveReceipt.fromJson(
        payload is Map<String, dynamic> ? payload['receipt'] : null,
        requestId,
      );
      if (receipt.action != action ||
          receipt.taskId != taskId ||
          receipt.state != 'recorded' ||
          receipt.saved != true ||
          receipt.reloadStatus != 'succeeded') {
        throw const FormatException('任务保存响应与原请求不匹配');
      }
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }

  Future<Map<String, dynamic>> reloadScheduler() async {
    const path = '/api/scheduler/reload';
    final payload = await _api.postJson(path, const {});
    if (payload is! Map<String, dynamic> || payload['ok'] != true) {
      final message = payload is Map<String, dynamic>
          ? payload['msg']?.toString()
          : null;
      throw PanelApiException(
        message?.trim().isNotEmpty == true ? message!.trim() : '调度器重载失败',
        path: path,
      );
    }
    return payload;
  }

  Map<String, dynamic> _savedTaskPayload(Object? payload, String path) {
    if (payload is! Map<String, dynamic> || payload['ok'] != true) {
      final message = payload is Map<String, dynamic>
          ? payload['msg']?.toString()
          : null;
      throw PanelApiException(
        message?.trim().isNotEmpty == true ? message!.trim() : '保存任务失败',
        path: path,
      );
    }
    return payload;
  }

  Future<List<PanelTaskSummary>> fetchTasks() async {
    final payload = await _api.getJson('/api/status');
    if (payload is! List) throw const FormatException('任务列表格式无效');
    return payload.map(PanelTaskSummary.fromJson).toList();
  }

  Future<PanelTaskPage> fetchTaskPage({
    String query = '',
    String status = 'all',
    String sort = 'default',
    String order = 'desc',
    int page = 1,
    int limit = 50,
  }) async {
    const statuses = {'all', 'running', 'enabled', 'disabled'};
    const sorts = {'default', 'name', 'recent_run', 'last_run', 'created'};
    if (!statuses.contains(status)) {
      throw ArgumentError.value(status, 'status', '任务状态筛选无效');
    }
    if (!sorts.contains(sort)) {
      throw ArgumentError.value(sort, 'sort', '任务排序字段无效');
    }
    if (!const {'asc', 'desc'}.contains(order)) {
      throw ArgumentError.value(order, 'order', '排序方向无效');
    }
    if (page < 1 || limit < 1 || limit > 100) {
      throw ArgumentError('任务分页参数无效');
    }
    const path = '/api/tasks';
    final queryString = Uri(
      queryParameters: {
        'q': query,
        'status': status,
        'sort': sort,
        'order': order,
        'page': '$page',
        'limit': '$limit',
      },
    ).query;
    final payload = await _api.getJson('$path?$queryString');
    try {
      return PanelTaskPage.fromJson(payload);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelTaskDetail> fetchTaskDetail(String taskId) async {
    final path = '/api/task/${Uri.encodeComponent(taskId)}';
    final payload = await _api.getJson(path);
    try {
      return PanelTaskDetail.fromJson(payload);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<String> fetchTaskLog(String taskId, {int lines = 300}) async {
    if (lines < 1 || lines > 1000) {
      throw ArgumentError.value(lines, 'lines', '必须在 1 到 1000 之间');
    }
    final path = '/api/task/${Uri.encodeComponent(taskId)}/log?lines=$lines';
    final payload = await _api.getJson(path);
    if (payload is! Map<String, dynamic> || payload['ok'] != true) {
      final message = payload is Map<String, dynamic>
          ? payload['msg']?.toString()
          : null;
      throw PanelApiException(
        message?.trim().isNotEmpty == true ? message!.trim() : '任务日志格式无效',
        path: path,
      );
    }
    final log = payload['log'];
    if (log is! String) throw const FormatException('任务日志格式无效');
    return log;
  }

  Future<Map<String, dynamic>> performAction(
    String action,
    String taskId, {
    bool? enabled,
    bool? pinned,
    String? requestId,
  }) async {
    if (!const {
      'run',
      'stop',
      'toggle',
      'pin',
      'delete',
      'copy',
    }.contains(action)) {
      throw ArgumentError.value(action, 'action', '不支持的任务操作');
    }
    if (action == 'toggle') {
      if (enabled == null) throw ArgumentError('启停任务必须指定目标状态');
      final payload = await _api.postJson(
        '/api/task/action/toggle/${Uri.encodeComponent(taskId)}',
        {'enabled': enabled, 'request_id': requestId ?? newRequestId()},
      );
      return _actionPayload(payload, '/api/task/action/toggle/$taskId');
    }
    if (action == 'pin') {
      if (pinned == null) throw ArgumentError('置顶操作必须指定目标状态');
      final path = '/api/task/action/pin/${Uri.encodeComponent(taskId)}';
      final payload = await _api.postJson(path, {
        'pinned': pinned,
        'request_id': requestId ?? newRequestId(),
      });
      return _actionPayload(payload, path);
    }
    return performBulkAction(action, [taskId], requestId: requestId);
  }

  Future<Map<String, dynamic>> performBulkAction(
    String action,
    List<String> taskIds, {
    String? requestId,
  }) async {
    const actions = {
      'enable',
      'disable',
      'run',
      'stop',
      'delete',
      'copy',
      'pin',
      'unpin',
    };
    if (!actions.contains(action)) {
      throw ArgumentError.value(action, 'action', '不支持的批量任务操作');
    }
    final ids = taskIds.toSet().toList(growable: false);
    if (ids.isEmpty || (action == 'copy' && ids.length != 1)) {
      throw ArgumentError('任务选择无效');
    }
    final id = requestId ?? newRequestId();
    const path = '/api/task/bulk-action';
    try {
      final payload = await _api.postJson(path, {
        'action': action,
        'task_ids': ids,
        'request_id': id,
      });
      return _actionPayload(payload, path);
    } on PanelApiException catch (error) {
      if (error.statusCode == 401 ||
          error.statusCode == 403 ||
          error.data == null) {
        rethrow;
      }
      return Map<String, dynamic>.unmodifiable(error.data!);
    }
  }

  Map<String, dynamic> _actionPayload(Object? payload, String path) {
    if (payload is! Map<String, dynamic>) {
      throw PanelApiException('任务操作响应格式无效', path: path);
    }
    if (payload['ok'] != true && payload['msg'] == null) {
      throw PanelApiException('任务操作失败', path: path, data: payload);
    }
    return Map<String, dynamic>.unmodifiable(payload);
  }
}
