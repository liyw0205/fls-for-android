import 'dart:convert';
import 'dart:math';

import '../models/panel_online_script.dart';
import '../models/panel_online_source_receipt.dart';
import '../models/panel_online_task_receipt.dart';
import '../models/panel_online_install_receipt.dart';
import 'panel_action_recovery.dart';
import 'panel_api_client.dart';

class PanelOnlineScriptsManager {
  PanelOnlineScriptsManager(this._api, {this.expectedInstallation});

  final PanelApiClient _api;
  final String? expectedInstallation;
  final _sourceAttempts = <String>{};
  final _sourceDispatched = <String>{};
  final _sourceReceipts = <String, PanelOnlineSourceReceipt>{};
  int _sourceGeneration = 0;
  final _taskAttempts = <String>{};
  final _taskDispatched = <String>{};
  final _taskReceipts = <String, PanelOnlineTaskReceipt>{};
  int _taskGeneration = 0;
  final _installAttempts = <String>{};
  final _installDispatched = <String>{};
  final _installReceipts = <String, PanelOnlineInstallReceipt>{};
  int _installGeneration = 0;

  PanelApiClient get api => _api;
  void invalidateSourceOperations() => _sourceGeneration++;
  bool sourceDispatchAttempted(String id) => _sourceDispatched.contains(id);
  PanelOnlineSourceReceipt? sourceReceiptFor(String id) => _sourceReceipts[id];
  void invalidateTaskOperations() {
    _taskGeneration++;
    _taskReceipts.clear();
  }

  bool taskDispatchAttempted(String id) => _taskDispatched.contains(id);
  PanelOnlineTaskReceipt? taskReceiptFor(String id) => _taskReceipts[id];

  void invalidateInstallOperations() {
    _installGeneration++;
    _installReceipts.clear();
  }

  bool installDispatchAttempted(String id) => _installDispatched.contains(id);
  PanelOnlineInstallReceipt? installReceiptFor(String id) =>
      _installReceipts[id];

  Future<PanelOnlineInstallReceipt> originalInstall(
    String requestId, {
    void Function()? beforeAcceptResponse,
  }) async {
    _installId(requestId);
    _installReceipts.remove(requestId);
    final guard = _api.captureMutationDispatch(),
        generation = _installGeneration;
    void check() {
      guard();
      if (generation != _installGeneration) {
        throw const PanelApiException('安装会话已变化，已忽略迟到响应');
      }
      beforeAcceptResponse?.call();
    }

    check();
    final store = _api.actionStore;
    if (store == null) throw const PanelApiException('手机安装操作记录不可用');
    final records = (await store.load(_api.panelId))
        .where(
          (r) => r.kind == 'online_script_install' && r.requestId == requestId,
        )
        .toList();
    check();
    if (records.length != 1 ||
        expectedInstallation != null &&
            records.single.installationId != expectedInstallation) {
      throw const PanelApiException('原安装记录缺失或面板身份已变化');
    }
    final receipt = (await PanelActionRecoveryManager(
      _api,
      store,
    ).query(records.single, beforeAcceptResponse: check)).onlineInstall!;
    check();
    _installReceipts[requestId] = receipt;
    return receipt;
  }

  Future<Map<String, dynamic>> _installWrite(
    String action,
    String requestId,
    String installId,
    String path,
    Map<String, Object?> body, {
    void Function()? beforeDispatch,
  }) async {
    _installId(requestId);
    _installId(installId);
    if ((action == 'install') != (requestId == installId)) {
      throw ArgumentError('安装操作关联无效');
    }
    final intent = {...body, 'request_id': requestId, 'record_result': true};
    if (utf8.encode(jsonEncode(intent)).length > 16384) {
      throw ArgumentError('安装请求超过大小限制');
    }
    final guard = _api.captureMutationDispatch(),
        generation = _installGeneration;
    void check() {
      guard();
      if (generation != _installGeneration) {
        throw const PanelApiException('安装会话已变化，已停止本次操作');
      }
      beforeDispatch?.call();
    }

    check();
    if (_installAttempts.contains(requestId)) {
      throw const PanelApiException('请查询原安装操作，不能重复提交');
    }
    if (_installAttempts.length >= 500) {
      throw const PanelApiException('安装操作记录已满，未提交操作');
    }
    _installAttempts.add(requestId);
    if (_api.actionStore == null) {
      throw const PanelApiException('无法保存手机操作记录，未提交操作');
    }
    const capabilitiesPath = '/api/online-scripts/install-action-capabilities';
    Object? payload;
    try {
      payload = await _api.getJson(
        capabilitiesPath,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: check,
      );
    } on PanelApiException catch (error) {
      check();
      if (error.statusCode != 404) rethrow;
      throw const PanelApiException(
        '面板尚不支持安装原结果，请先更新面板',
        statusCode: 404,
        path: capabilitiesPath,
      );
    }
    check();
    final caps = payload is Map<String, dynamic>
        ? payload['capabilities']
        : null;
    if (payload is! Map<String, dynamic> ||
        payload['ok'] != true ||
        caps is! Map<String, dynamic> ||
        caps.length != 6 ||
        !const {
          'version',
          'original_results',
          'actions',
          'max_records',
          'max_record_bytes',
          'automatic_expiry',
        }.containsAll(caps.keys) ||
        caps['version'] is! int ||
        caps['version'] != 1 ||
        caps['original_results'] != true ||
        caps['actions'] is! List ||
        (caps['actions'] as List).length != 7 ||
        (caps['actions'] as List).toSet().length != 7 ||
        !PanelOnlineInstallReceipt.actions.containsAll(
          caps['actions'] as List,
        ) ||
        caps['max_records'] is! int ||
        caps['max_records'] != 4096 ||
        caps['max_record_bytes'] is! int ||
        caps['max_record_bytes'] != 16384 ||
        caps['automatic_expiry'] != false) {
      throw const PanelApiException('安装恢复能力响应无效，未提交操作');
    }
    PanelOnlineInstallReceipt parse(Object? value) {
      final receipt = PanelOnlineInstallReceipt.fromJson(value, requestId);
      if (receipt.action != action || receipt.installId != installId) {
        throw const FormatException('原安装回执与本次操作不一致');
      }
      return receipt;
    }

    Object? result;
    try {
      result = await _api.postJson(
        path,
        intent,
        expectedInstallation: expectedInstallation,
        beforeSend: check,
        beforeAcceptResponse: check,
        onDispatch: () => _installDispatched.add(requestId),
      );
    } on PanelApiException catch (error) {
      check();
      if (const {401, 403}.contains(error.statusCode)) rethrow;
      if (error.data?['receipt'] case final value?) {
        try {
          _installReceipts[requestId] = parse(value);
        } on FormatException {
          // A mismatched error receipt cannot establish this action's result.
        }
      }
      rethrow;
    }
    check();
    try {
      if (result is! Map<String, dynamic> || result['ok'] != true) {
        throw const FormatException('原安装操作响应无效');
      }
      _installReceipts[requestId] = parse(result['receipt']);
      return Map<String, dynamic>.unmodifiable(result);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  static void _installId(String id) {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) {
      throw ArgumentError.value(id, 'requestId', '安装操作标识无效');
    }
  }

  Future<PanelOnlineTaskReceipt> originalTask(
    String requestId, {
    void Function()? beforeAcceptResponse,
  }) async {
    _taskId(requestId);
    _taskReceipts.remove(requestId);
    final guard = _api.captureMutationDispatch(), generation = _taskGeneration;
    void check() {
      guard();
      if (generation != _taskGeneration) {
        throw const PanelApiException('在线任务会话已变化，已忽略迟到响应');
      }
      beforeAcceptResponse?.call();
    }

    check();
    final store = _api.actionStore;
    if (store == null) throw const PanelApiException('手机在线任务操作记录不可用');
    final records = (await store.load(_api.panelId))
        .where(
          (r) => r.kind == 'online_script_task' && r.requestId == requestId,
        )
        .toList();
    check();
    if (records.length != 1 ||
        expectedInstallation != null &&
            records.single.installationId != expectedInstallation) {
      throw const PanelApiException('原在线任务记录缺失或面板身份已变化');
    }
    final receipt = (await PanelActionRecoveryManager(
      _api,
      store,
    ).query(records.single, beforeAcceptResponse: check)).onlineTask!;
    check();
    _taskReceipts[requestId] = receipt;
    return receipt;
  }

  Future<Map<String, dynamic>> _taskWrite(
    String action,
    String requestId,
    String path,
    Map<String, Object?> body, {
    required String operationId,
    String? refreshId,
    void Function()? beforeDispatch,
  }) async {
    _taskId(requestId);
    _taskId(operationId);
    if (refreshId != null) _taskId(refreshId);
    if (const {'import_tasks', 'task_link'}.contains(action)
        ? operationId != requestId || refreshId != null
        : operationId == requestId ||
              (action == 'refresh_task_link'
                  ? refreshId == null ||
                        refreshId == requestId ||
                        refreshId == operationId
                  : refreshId != null)) {
      throw ArgumentError('在线任务操作关联无效');
    }
    final guard = _api.captureMutationDispatch(), generation = _taskGeneration;
    void check() {
      guard();
      if (generation != _taskGeneration) {
        throw const PanelApiException('在线任务会话已变化，已停止本次操作');
      }
      beforeDispatch?.call();
    }

    check();
    if (_taskAttempts.contains(requestId)) {
      throw const PanelApiException('请查询原在线任务请求，不能重复提交');
    }
    if (_taskAttempts.length >= 500) {
      throw const PanelApiException('在线任务操作记录已满，未提交操作');
    }
    _taskAttempts.add(requestId);
    if (_api.actionStore == null) {
      throw const PanelApiException('无法保存手机操作记录，未提交操作');
    }
    const capabilitiesPath = '/api/online-scripts/task-action-capabilities';
    Object? payload;
    try {
      payload = await _api.getJson(
        capabilitiesPath,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: check,
      );
    } on PanelApiException catch (error) {
      check();
      if (error.statusCode != 404) rethrow;
      throw const PanelApiException(
        '面板尚不支持在线任务原结果，请先更新面板',
        statusCode: 404,
        path: capabilitiesPath,
      );
    }
    check();
    final caps = payload is Map<String, dynamic>
        ? payload['capabilities']
        : null;
    if (payload is! Map<String, dynamic> ||
        payload['ok'] != true ||
        caps is! Map<String, dynamic> ||
        caps.length != 6 ||
        !const {
          'version',
          'original_results',
          'actions',
          'max_records',
          'max_record_bytes',
          'automatic_expiry',
        }.containsAll(caps.keys) ||
        caps['version'] is! int ||
        caps['version'] != 1 ||
        caps['original_results'] != true ||
        caps['actions'] is! List ||
        (caps['actions'] as List).length != 8 ||
        (caps['actions'] as List).toSet().length != 8 ||
        !PanelOnlineTaskReceipt.actions.containsAll(caps['actions'] as List) ||
        caps['max_records'] is! int ||
        caps['max_records'] != 4096 ||
        caps['max_record_bytes'] is! int ||
        caps['max_record_bytes'] != 16384 ||
        caps['automatic_expiry'] != false) {
      throw const PanelApiException('在线任务恢复能力响应无效，未提交操作');
    }
    PanelOnlineTaskReceipt parse(Object? value) {
      final receipt = PanelOnlineTaskReceipt.fromJson(value, requestId);
      if (receipt.action != action ||
          receipt.operationRequestId != operationId ||
          receipt.refreshRequestId != refreshId) {
        throw const FormatException('在线任务原回执与本次操作不一致');
      }
      return receipt;
    }

    Object? result;
    try {
      result = await _api.postJson(
        path,
        {...body, 'request_id': requestId, 'record_result': true},
        expectedInstallation: expectedInstallation,
        beforeSend: check,
        beforeAcceptResponse: check,
        onDispatch: () => _taskDispatched.add(requestId),
      );
    } on PanelApiException catch (error) {
      check();
      if (const {401, 403}.contains(error.statusCode)) rethrow;
      if (error.data?['receipt'] case final value?) {
        try {
          _taskReceipts[requestId] = parse(value);
        } on FormatException {
          // A mismatched error receipt cannot establish this action's result.
        }
      }
      rethrow;
    }
    check();
    try {
      if (result is! Map<String, dynamic> || result['ok'] != true) {
        throw const FormatException('在线任务原操作响应无效');
      }
      _taskReceipts[requestId] = parse(result['receipt']);
      return Map<String, dynamic>.unmodifiable(result);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  static void _taskId(String id) {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) {
      throw ArgumentError.value(id, 'requestId', '在线任务请求标识无效');
    }
  }

  Future<PanelOnlineSourceReceipt> originalSource(
    String requestId, {
    void Function()? beforeAcceptResponse,
  }) async {
    _sourceId(requestId);
    final guard = _api.captureMutationDispatch(),
        generation = _sourceGeneration;
    void check() {
      guard();
      if (generation != _sourceGeneration) {
        throw const PanelApiException('源管理会话已变化，已忽略迟到响应');
      }
      beforeAcceptResponse?.call();
    }

    check();
    final store = _api.actionStore;
    if (store == null) throw const PanelApiException('手机源管理操作记录不可用');
    final records = (await store.load(_api.panelId))
        .where(
          (r) => r.kind == 'online_script_source' && r.requestId == requestId,
        )
        .toList();
    check();
    if (records.length != 1 ||
        expectedInstallation != null &&
            records.single.installationId != expectedInstallation) {
      throw const PanelApiException('原源管理操作记录缺失或面板身份已变化');
    }
    final receipt = (await PanelActionRecoveryManager(
      _api,
      store,
    ).query(records.single, beforeAcceptResponse: check)).onlineSource!;
    check();
    _sourceReceipts[requestId] = receipt;
    return receipt;
  }

  Future<Map<String, dynamic>> _sourceWrite(
    String action,
    String requestId,
    String path,
    Map<String, Object?> body, {
    String? originalId,
    void Function()? beforeDispatch,
  }) async {
    _sourceId(requestId);
    if (originalId != null) {
      _sourceId(originalId);
      if (requestId == originalId) throw ArgumentError('操作 ID 必须与原刷新不同');
    }
    final guard = _api.captureMutationDispatch(),
        generation = _sourceGeneration;
    void check() {
      guard();
      if (generation != _sourceGeneration) {
        throw const PanelApiException('源管理会话已变化，已停止本次操作');
      }
      beforeDispatch?.call();
    }

    check();
    if (_sourceAttempts.contains(requestId)) {
      throw const PanelApiException('请查询原源管理请求，不能重复提交');
    }
    if (_sourceAttempts.length >= 500) {
      throw const PanelApiException('源管理操作记录已满，未提交操作');
    }
    _sourceAttempts.add(requestId);
    if (_api.actionStore == null) {
      throw const PanelApiException('无法保存手机操作记录，未提交操作');
    }
    const capabilitiesPath = '/api/online-scripts/source-action-capabilities';
    Object? payload;
    try {
      payload = await _api.getJson(
        capabilitiesPath,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: check,
      );
    } on PanelApiException catch (error) {
      check();
      if (error.statusCode != 404) rethrow;
      throw const PanelApiException(
        '面板尚不支持源管理原结果，请先更新面板',
        statusCode: 404,
        path: capabilitiesPath,
      );
    }
    check();
    final caps = payload is Map<String, dynamic>
        ? payload['capabilities']
        : null;
    final supportedActions = PanelOnlineSourceReceipt.actions;
    if (payload is! Map<String, dynamic> ||
        payload['ok'] != true ||
        caps is! Map<String, dynamic> ||
        caps.length != 6 ||
        !const {
          'version',
          'original_results',
          'actions',
          'max_records',
          'max_record_bytes',
          'automatic_expiry',
        }.containsAll(caps.keys) ||
        caps['version'] is! int ||
        caps['version'] != 1 ||
        caps['original_results'] != true ||
        caps['actions'] is! List ||
        (caps['actions'] as List).length != 5 ||
        (caps['actions'] as List).toSet().length != 5 ||
        !supportedActions.containsAll(caps['actions'] as List) ||
        caps['max_records'] is! int ||
        caps['max_records'] != 4096 ||
        caps['max_record_bytes'] is! int ||
        caps['max_record_bytes'] != 16384 ||
        caps['automatic_expiry'] != false) {
      throw const PanelApiException('源管理恢复能力响应无效，未提交操作');
    }
    final request = {...body, 'request_id': requestId, 'record_result': true};
    final result = action == 'source_save'
        ? await _api.putJson(
            path,
            request,
            expectedInstallation: expectedInstallation,
            beforeSend: check,
            beforeAcceptResponse: check,
            onDispatch: () => _sourceDispatched.add(requestId),
          )
        : await _api.postJson(
            path,
            request,
            expectedInstallation: expectedInstallation,
            beforeSend: check,
            beforeAcceptResponse: check,
            onDispatch: () => _sourceDispatched.add(requestId),
          );
    check();
    try {
      if (result is! Map<String, dynamic> || result['ok'] != true) {
        throw const FormatException('源管理原操作响应无效');
      }
      final receipt = PanelOnlineSourceReceipt.fromJson(
        result['receipt'],
        requestId,
      );
      if (receipt.action != action || receipt.originalRequestId != originalId) {
        throw const FormatException('源管理原回执与本次操作不一致');
      }
      _sourceReceipts[requestId] = receipt;
      return Map<String, dynamic>.unmodifiable(result);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  static void _sourceId(String id) {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) {
      throw ArgumentError.value(id, 'requestId', '源管理请求标识无效');
    }
  }

  Future<PanelOnlineScriptPage> fetchCatalog({
    String query = '',
    int page = 1,
    int limit = 20,
  }) async {
    final path = _queryPath('/api/online-scripts/catalog', {
      'q': query,
      'page': '$page',
      'limit': '$limit',
    });
    final payload = await _api.getJson(path);
    try {
      return PanelOnlineScriptPage.fromJson(payload);
    } on FormatException catch (error) {
      throw PanelApiException(
        error.message,
        path: '/api/online-scripts/catalog',
      );
    }
  }

  Future<Map<String, dynamic>> fetchSourceCache({
    void Function()? beforeAcceptResponse,
  }) async {
    const path = '/api/online-scripts/source';
    return _readMap(
      await _api.getJson(
        path,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      ),
      path,
    );
  }

  Future<Map<String, dynamic>> saveSourceCache({
    required String requestId,
    required String jsonText,
    required String cacheRevision,
    void Function()? beforeDispatch,
  }) => _sourceWrite('source_save', requestId, '/api/online-scripts/source', {
    'json_text': jsonText,
    'cache_revision': cacheRevision,
  }, beforeDispatch: beforeDispatch);

  Future<Map<String, dynamic>> fetchRefreshOptions({
    void Function()? beforeAcceptResponse,
  }) async {
    const path = '/api/online-scripts/refresh-options';
    return _readMap(
      await _api.getJson(
        path,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      ),
      path,
    );
  }

  Future<Map<String, dynamic>> startRefresh({
    required String requestId,
    String proxyId = '',
    void Function()? beforeDispatch,
  }) => _sourceWrite('refresh', requestId, '/api/online-scripts/refresh', {
    'proxy_id': proxyId,
  }, beforeDispatch: beforeDispatch);

  Future<Map<String, dynamic>> fetchRefreshState(
    String requestId, {
    void Function()? beforeAcceptResponse,
  }) async {
    final path = '/api/online-scripts/refresh-status/${_segment(requestId)}';
    final state = _readMap(
      await _api.getJson(
        path,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      ),
      path,
      requireOk: false,
    );
    if (state['ok'] == false ||
        state['request_id'] != requestId ||
        state['status'] is! String ||
        state['running'] is! bool ||
        (state.containsKey('active') && state['active'] is! bool)) {
      throw PanelApiException('刷新状态身份或字段无效', path: path);
    }
    return state;
  }

  Future<Map<String, dynamic>> fetchRefreshHistory({
    int limit = 10,
    int offset = 0,
    String? snapshot,
    void Function()? beforeAcceptResponse,
  }) async {
    final query = <String, String>{'limit': '$limit', 'offset': '$offset'};
    if (snapshot != null) query['snapshot'] = snapshot;
    final path = _queryPath('/api/online-scripts/refresh-history', query);
    return _readMap(
      await _api.getJson(
        path,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      ),
      path,
    );
  }

  Future<String> fetchRefreshLog(
    String requestId, {
    void Function()? beforeAcceptResponse,
  }) async {
    final path = '/api/online-scripts/refresh-log/${_segment(requestId)}';
    final payload = _readMap(
      await _api.getJson(
        path,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      ),
      path,
      requireOk: false,
    );
    final log = payload['log'];
    if (log is! String) throw PanelApiException('刷新日志响应格式无效', path: path);
    return sanitizeDiagnostic(log);
  }

  static String sanitizeDiagnostic(String value) => value
      .replaceAllMapped(
        RegExp(r'(https?://)[^/\s:@]+(?::[^/\s@]*)?@', caseSensitive: false),
        (match) => '${match[1]}[已隐藏]@',
      )
      .replaceAllMapped(
        RegExp(
          r'''(["']?(?:access[_-]?token|refresh[_-]?token|token|api[_-]?key|key|secret|password|passwd|pwd|cookie)["']\s*:\s*["']?)([^"'\s,}]+)(["']?)''',
          caseSensitive: false,
        ),
        (match) => '${match[1]}[已隐藏]${match[3]}',
      )
      .replaceAllMapped(
        RegExp(
          r'''([?&](?:access[_-]?token|refresh[_-]?token|token|api[_-]?key|key|secret|password|passwd|pwd|authorization|cookie)=)[^&#\s<>"']+''',
          caseSensitive: false,
        ),
        (match) => '${match[1]}[已隐藏]',
      )
      .replaceAllMapped(
        RegExp(
          r'(authorization\s*:\s*bearer\s+)[A-Za-z0-9._~+/=-]+',
          caseSensitive: false,
        ),
        (match) => '${match[1]}[已隐藏]',
      )
      .replaceAllMapped(
        RegExp(
          r'''((?:access[_-]?token|refresh[_-]?token|token|api[_-]?key|key|secret|password|passwd|pwd|cookie)\s*[:=]\s*)[^\s,;&<>"']+''',
          caseSensitive: false,
        ),
        (match) => '${match[1]}[已隐藏]',
      );

  Future<Map<String, dynamic>> fetchRefreshTaskLinkFailures(
    String requestId, {
    int limit = 100,
    int offset = 0,
    void Function()? beforeAcceptResponse,
  }) async {
    final path = _queryPath(
      '/api/online-scripts/refresh-task-link-failures/${_segment(requestId)}',
      {'limit': '$limit', 'offset': '$offset'},
    );
    final page = _readMap(
      await _api.getJson(
        path,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      ),
      path,
    );
    final total = page['total'];
    final items = page['items'];
    if (page['request_id'] != requestId ||
        page['offset'] != offset ||
        total is! int ||
        total < 0 ||
        total > 5000 ||
        page['digest'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(page['digest'] as String) ||
        items is! List ||
        items.length > limit ||
        offset + items.length > total ||
        page['has_more'] is! bool) {
      throw PanelApiException('刷新失败项分页响应无效', path: path);
    }
    return page;
  }

  Future<Map<String, dynamic>> recoverRefresh(
    String refreshId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _sourceWrite(
    'refresh_recover',
    requestId,
    '/api/online-scripts/refresh-recover/${_segment(refreshId)}',
    {},
    originalId: refreshId,
    beforeDispatch: beforeDispatch,
  );

  Future<Map<String, dynamic>> confirmRefresh(
    String refreshId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _sourceWrite(
    'refresh_confirm',
    requestId,
    '/api/online-scripts/refresh-confirm/${_segment(refreshId)}',
    {},
    originalId: refreshId,
    beforeDispatch: beforeDispatch,
  );

  Future<Map<String, dynamic>> retryRefresh({
    required String requestId,
    required String retryRequestId,
    String proxyId = '',
    void Function()? beforeDispatch,
  }) => _sourceWrite(
    'refresh_retry',
    retryRequestId,
    '/api/online-scripts/refresh-retry/${_segment(requestId)}',
    {'proxy_id': proxyId},
    originalId: requestId,
    beforeDispatch: beforeDispatch,
  );

  Future<Map<String, dynamic>> importTasks({
    required String scriptId,
    required String requestId,
    required List<int> taskIndexes,
    bool enableTasks = false,
    void Function()? beforeDispatch,
  }) {
    if (taskIndexes.isEmpty ||
        taskIndexes.any((index) => index < 1) ||
        taskIndexes.toSet().length != taskIndexes.length) {
      throw ArgumentError('请选择有效且不重复的任务');
    }
    return _taskWrite(
      'import_tasks',
      requestId,
      '/api/online-scripts/import-tasks/${_segment(scriptId)}',
      {
        'task_indexes': taskIndexes.map((index) => '$index').toList(),
        'enable_task': enableTasks,
      },
      operationId: requestId,
      beforeDispatch: beforeDispatch,
    );
  }

  Future<Map<String, dynamic>> fetchTaskImportState(
    String requestId, {
    void Function()? beforeAcceptResponse,
  }) async {
    final path =
        '/api/online-scripts/import-tasks-status/${_segment(requestId)}';
    return _readMap(
      await _api.getJson(
        path,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      ),
      path,
    );
  }

  Future<Map<String, dynamic>> fetchTaskImportHistory({
    int limit = 25,
    int offset = 0,
    bool recoveryOnly = false,
    String scriptId = '',
  }) async {
    final path = _queryPath('/api/online-scripts/import-tasks-history', {
      'limit': '$limit',
      'offset': '$offset',
      'recovery': recoveryOnly ? '1' : '0',
      'script_id': scriptId,
    });
    return _readMap(await _api.getJson(path), path);
  }

  Future<Map<String, dynamic>> confirmTaskImport(
    String operationId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _taskWrite(
    'import_confirm',
    requestId,
    '/api/online-scripts/import-tasks-confirm/${_segment(operationId)}',
    {},
    operationId: operationId,
    beforeDispatch: beforeDispatch,
  );

  Future<Map<String, dynamic>> reloadTaskImportScheduler(
    String operationId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _taskWrite(
    'import_reload',
    requestId,
    '/api/online-scripts/import-tasks-reload/${_segment(operationId)}',
    {},
    operationId: operationId,
    beforeDispatch: beforeDispatch,
  );

  Future<Map<String, dynamic>> archiveTaskImport(
    String operationId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _taskWrite(
    'import_archive',
    requestId,
    '/api/online-scripts/import-tasks-archive/${_segment(operationId)}',
    {'acknowledge': 'archive'},
    operationId: operationId,
    beforeDispatch: beforeDispatch,
  );

  Future<Map<String, dynamic>> linkTasks({
    required String scriptId,
    required String requestId,
    String proxyId = '',
    String refreshRequestId = '',
    String? taskLinkRequestId,
    void Function()? beforeDispatch,
  }) {
    final path = refreshRequestId.isEmpty
        ? '/api/online-scripts/task-link/${_segment(scriptId)}'
        : '/api/online-scripts/refresh-task-link/${_segment(refreshRequestId)}/task-link/${_segment(scriptId)}';
    if (refreshRequestId.isNotEmpty && taskLinkRequestId == null ||
        refreshRequestId.isEmpty && taskLinkRequestId != null) {
      throw ArgumentError('刷新失败项必须保留固定同步标识');
    }
    return _taskWrite(
      refreshRequestId.isEmpty ? 'task_link' : 'refresh_task_link',
      requestId,
      path,
      {'proxy_id': proxyId, 'task_link_request_id': ?taskLinkRequestId},
      operationId: taskLinkRequestId ?? requestId,
      refreshId: refreshRequestId.isEmpty ? null : refreshRequestId,
      beforeDispatch: beforeDispatch,
    );
  }

  Future<Map<String, dynamic>> fetchTaskLinkState(
    String requestId, {
    void Function()? beforeAcceptResponse,
  }) async {
    final path = '/api/online-scripts/task-link-status/${_segment(requestId)}';
    return _readMap(
      await _api.getJson(
        path,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      ),
      path,
    );
  }

  Future<Map<String, dynamic>> fetchTaskLinkHistory({
    int limit = 25,
    int offset = 0,
    bool recoveryOnly = false,
    String scriptId = '',
  }) async {
    final path = _queryPath('/api/online-scripts/task-link-history', {
      'limit': '$limit',
      'offset': '$offset',
      'recovery': recoveryOnly ? '1' : '0',
      'script_id': scriptId,
    });
    return _readMap(await _api.getJson(path), path);
  }

  Future<Map<String, dynamic>> confirmTaskLink(
    String operationId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _taskWrite(
    'task_link_confirm',
    requestId,
    '/api/online-scripts/task-link-confirm/${_segment(operationId)}',
    {},
    operationId: operationId,
    beforeDispatch: beforeDispatch,
  );

  Future<Map<String, dynamic>> archiveTaskLink(
    String operationId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _taskWrite(
    'task_link_archive',
    requestId,
    '/api/online-scripts/task-link-archive/${_segment(operationId)}',
    {'acknowledge': 'archive'},
    operationId: operationId,
    beforeDispatch: beforeDispatch,
  );

  Future<PanelOnlineScript> fetchDetail(String scriptId) async {
    final path = '/api/online-scripts/detail/${_segment(scriptId)}';
    final payload = await _api.getJson(path);
    if (payload is! Map<String, dynamic> ||
        payload['ok'] != true ||
        payload['item'] is! Map<String, dynamic>) {
      throw PanelApiException('在线脚本详情响应格式无效', path: path);
    }
    try {
      return PanelOnlineScript.fromJson(payload['item']);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelOnlineScriptInstallOptions> fetchInstallOptions(
    String scriptId, {
    String query = '',
    int page = 1,
    int limit = 20,
    void Function()? beforeAcceptResponse,
  }) async {
    final path = _queryPath(
      '/api/online-scripts/install-options/${_segment(scriptId)}',
      {'q': query, 'page': '$page', 'limit': '$limit'},
    );
    final payload = await _api.getJson(
      path,
      expectedInstallation: expectedInstallation,
      beforeAcceptResponse: beforeAcceptResponse,
    );
    try {
      return PanelOnlineScriptInstallOptions.fromJson(payload);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelOnlineScriptDocument> fetchDocument(
    String scriptId, {
    String proxyId = '',
  }) async {
    final path = _queryPath('/api/online-scripts/doc/${_segment(scriptId)}', {
      'proxy_id': proxyId,
    });
    final payload = await _api.getJson(path);
    try {
      return PanelOnlineScriptDocument.fromJson(payload);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<Map<String, dynamic>> startInstall({
    required String scriptId,
    required String requestId,
    String proxyId = '',
    bool importTasks = false,
    bool enableTasks = false,
    bool force = false,
    List<int> taskIndexes = const [],
    void Function()? beforeDispatch,
  }) async {
    if (enableTasks && !importTasks) {
      throw ArgumentError('未启用任务导入时不能启用导入任务');
    }
    if (!importTasks && taskIndexes.isNotEmpty) {
      throw ArgumentError('未启用任务导入时不能选择任务');
    }
    if (proxyId.length > 200 ||
        taskIndexes.length > 4096 ||
        taskIndexes.toSet().length != taskIndexes.length ||
        taskIndexes.any((index) => index <= 0) ||
        importTasks && taskIndexes.isEmpty) {
      throw ArgumentError('安装代理或任务选择无效');
    }
    final path = '/api/online-scripts/install/${_segment(scriptId)}';
    return _installWrite('install', requestId, requestId, path, {
      'proxy_id': proxyId,
      'import_task': importTasks,
      'enable_task': enableTasks,
      'force': force,
      'task_indexes': taskIndexes.map((index) => '$index').toList(),
    }, beforeDispatch: beforeDispatch);
  }

  Future<PanelOnlineInstallState> fetchInstallState(
    String installId, {
    bool includeLog = false,
    void Function()? beforeAcceptResponse,
  }) async {
    final path = _queryPath(
      '/api/online-scripts/log/${_segment(installId)}',
      includeLog ? {'lines': '300'} : {'state_only': '1'},
    );
    final payload = await _api.getJson(
      path,
      expectedInstallation: expectedInstallation,
      beforeAcceptResponse: beforeAcceptResponse,
    );
    try {
      final state = PanelOnlineInstallState.fromJson(payload);
      if (state.installId != installId) {
        throw const FormatException('当前安装状态身份不匹配');
      }
      return state;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<String> fetchInstallLog(
    String installId, {
    void Function()? beforeAcceptResponse,
  }) async {
    final path = _queryPath('/api/online-scripts/log/${_segment(installId)}', {
      'lines': '300',
    });
    final payload = await _api.getJson(
      path,
      expectedInstallation: expectedInstallation,
      beforeAcceptResponse: beforeAcceptResponse,
    );
    if (payload is! Map<String, dynamic> ||
        payload['log'] is! String ||
        payload['install_id'] != installId) {
      throw PanelApiException('安装日志响应格式无效', path: path);
    }
    return payload['log'] as String;
  }

  Future<PanelOnlineInstallHistoryPage> fetchInstallHistory({
    String scriptId = '',
    String status = '',
    int limit = 30,
    int offset = 0,
    String? snapshot,
  }) async {
    final parameters = <String, String>{
      'script_id': scriptId,
      'status': status,
      'limit': '$limit',
      'offset': '$offset',
    };
    if (snapshot != null) parameters['snapshot'] = snapshot;
    final path = _queryPath('/api/online-scripts/install-history', parameters);
    final payload = await _api.getJson(path);
    try {
      return PanelOnlineInstallHistoryPage.fromJson(payload);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<Map<String, dynamic>> stopInstall(
    String installId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _installWrite(
    'install_stop',
    requestId,
    installId,
    '/api/online-scripts/install-stop/${_segment(installId)}',
    {},
    beforeDispatch: beforeDispatch,
  );

  Future<Map<String, dynamic>> retryInstall(
    String installId, {
    required String requestId,
    String proxyId = '',
    bool force = false,
    void Function()? beforeDispatch,
  }) {
    if (proxyId.length > 200) throw ArgumentError('安装代理选择无效');
    return _installWrite(
      'install_retry',
      requestId,
      installId,
      '/api/online-scripts/install-retry/${_segment(installId)}',
      {'force': force, 'proxy_id': proxyId},
      beforeDispatch: beforeDispatch,
    );
  }

  Future<Map<String, dynamic>> retryInstallStart(
    String installId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _installWrite(
    'install_start_retry',
    requestId,
    installId,
    '/api/online-scripts/install-start-retry/${_segment(installId)}',
    {},
    beforeDispatch: beforeDispatch,
  );

  Future<Map<String, dynamic>> confirmImportedTasks(
    String installId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _installWrite(
    'install_task_confirm',
    requestId,
    installId,
    '/api/online-scripts/install-task-confirm/${_segment(installId)}',
    {},
    beforeDispatch: beforeDispatch,
  );

  Future<Map<String, dynamic>> retryImportedTasks(
    String installId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _installWrite(
    'install_task_retry',
    requestId,
    installId,
    '/api/online-scripts/install-task-retry/${_segment(installId)}',
    {},
    beforeDispatch: beforeDispatch,
  );

  Future<Map<String, dynamic>> reloadScheduler(
    String installId, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _installWrite(
    'install_reload',
    requestId,
    installId,
    '/api/online-scripts/install-reload/${_segment(installId)}',
    {},
    beforeDispatch: beforeDispatch,
  );

  static String newRequestId() {
    final random = Random.secure();
    return List<int>.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  Map<String, dynamic> _readMap(
    Object? payload,
    String path, {
    bool requireOk = true,
  }) {
    if (payload is! Map<String, dynamic> ||
        (requireOk && payload['ok'] != true)) {
      throw PanelApiException('在线脚本响应格式无效', path: path);
    }
    return Map<String, dynamic>.unmodifiable(payload);
  }

  String _segment(String value) {
    final input = value.trim();
    if (input.isEmpty ||
        input.length > 200 ||
        input.contains('/') ||
        input.contains('\\')) {
      throw ArgumentError.value(value, 'value', '在线脚本标识无效');
    }
    return Uri.encodeComponent(input);
  }

  String _queryPath(String path, Map<String, String> values) {
    final parameters = Map<String, String>.fromEntries(
      values.entries.where((entry) => entry.value.isNotEmpty),
    );
    if (parameters.isEmpty) return path;
    return '$path?${Uri(queryParameters: parameters).query}';
  }
}
