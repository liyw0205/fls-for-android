import 'dart:math';

import '../models/panel_script_debug.dart';
import '../models/panel_script_debug_receipt.dart';
import 'panel_action_recovery.dart';
import 'panel_action_store.dart';
import 'panel_api_client.dart';

class PanelScriptDebugManager {
  PanelScriptDebugManager(this._api, {this.expectedInstallation});

  final PanelApiClient _api;
  final String? expectedInstallation;
  PanelApiClient get api => _api;
  final _attempted = <String>{};
  final _submitted = <String>{};
  final _receipts = <String, PanelScriptDebugReceipt>{};
  int _generation = 0;

  void invalidate() => _generation++;
  bool dispatchAttempted(String id) => _submitted.contains(id);
  PanelScriptDebugReceipt? receiptFor(String id) => _receipts[id];

  Future<PanelActionRecord> record(String requestId) async {
    _requireId(requestId, 'requestId');
    final store = _api.actionStore;
    if (store == null) throw const PanelApiException('手机调试操作记录不可用');
    final rows = (await store.load(_api.panelId))
        .where((r) => r.kind == 'script_debug' && r.requestId == requestId)
        .toList();
    if (rows.length != 1) {
      throw const PanelApiException('原调试操作记录缺失或身份不明确，结果仍未知');
    }
    if (expectedInstallation != null &&
        rows.single.installationId != expectedInstallation) {
      throw const PanelApiException('原调试操作的面板身份已变化');
    }
    return rows.single;
  }

  Future<PanelScriptDebugReceipt> original(
    String requestId, {
    void Function()? beforeAcceptResponse,
  }) async {
    _requireId(requestId, 'requestId');
    final guard = _api.captureMutationDispatch(), epoch = _generation;
    void check() {
      guard();
      if (epoch != _generation) {
        throw const PanelApiException('调试页面已变化，已忽略迟到响应');
      }
      beforeAcceptResponse?.call();
    }

    check();
    final saved = await record(requestId);
    check();
    final receipt = (await PanelActionRecoveryManager(
      _api,
      _api.actionStore!,
    ).query(saved, beforeAcceptResponse: check)).scriptDebug!;
    check();
    _receipts[requestId] = receipt;
    return receipt;
  }

  Future<Object?> _submit(
    String action,
    String debugId,
    String requestId,
    Map<String, Object?> body, {
    void Function()? beforeDispatch,
  }) async {
    final guard = _api.captureMutationDispatch(), epoch = _generation;
    void check() {
      guard();
      if (epoch != _generation) throw const PanelApiException('调试页面已变化，未提交操作');
      beforeDispatch?.call();
    }

    check();
    if (_attempted.contains(requestId)) throw StateError('请查询原调试请求，不能重复提交');
    if (_attempted.length >= 500) throw StateError('调试操作记录已满');
    _attempted.add(requestId);
    if (_api.actionStore == null) {
      throw const PanelApiException('无法保存操作记录，未提交操作');
    }
    const capabilitiesPath = '/api/scripts/debug-action-capabilities';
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
        '面板尚不支持调试原结果，请先更新面板',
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
        (caps['actions'] as List).length != 2 ||
        (caps['actions'] as List).toSet().length != 2 ||
        !const {'start', 'stop'}.containsAll(caps['actions'] as List) ||
        caps['max_records'] is! int ||
        caps['max_records'] != 4096 ||
        caps['max_record_bytes'] is! int ||
        caps['max_record_bytes'] != 16384 ||
        caps['automatic_expiry'] != false) {
      throw const PanelApiException('调试恢复能力响应无效，未提交操作');
    }
    final endpoint = action == 'start'
        ? '/api/scripts/debug-runs'
        : '/api/scripts/debug-runs/$debugId/stop';
    final result = await _api.postJson(
      endpoint,
      {...body, 'request_id': requestId, 'record_result': true},
      expectedInstallation: expectedInstallation,
      beforeSend: check,
      beforeAcceptResponse: check,
      onDispatch: () => _submitted.add(requestId),
    );
    check();
    try {
      if (result is! Map<String, dynamic> || result['ok'] != true) {
        throw const FormatException('原调试响应无效');
      }
      final receipt = PanelScriptDebugReceipt.fromJson(
        result['receipt'],
        requestId,
      );
      if (receipt.action != action || receipt.debugId != debugId) {
        throw const FormatException('原调试回执与请求不一致');
      }
      _receipts[requestId] = receipt;
      if (!const {'accepted', 'unchanged'}.contains(receipt.status)) {
        throw PanelApiException(receipt.resultLabel, path: endpoint);
      }
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: endpoint);
    }
  }

  static String newRequestId() {
    final random = Random.secure();
    return List<int>.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<PanelScriptDebugRun> start({
    required String path,
    required String requestId,
    void Function()? beforeDispatch,
  }) async {
    _requirePath(path);
    _requireId(requestId, 'requestId');
    const endpoint = '/api/scripts/debug-runs';
    final payload = await _submit('start', requestId, requestId, {
      'path': path,
    }, beforeDispatch: beforeDispatch);
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('脚本调试启动响应格式无效');
      }
      final run = PanelScriptDebugRun.fromJson(
        payload['run'],
        replayed: payload['replayed'] == true,
      );
      if (run.id != requestId ||
          run.path != path ||
          run.requestId != requestId) {
        throw const FormatException('脚本调试启动响应与原请求不一致');
      }
      return run;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: endpoint);
    }
  }

  Future<PanelScriptDebugHistory> fetchHistory({
    int limit = 20,
    void Function()? beforeAcceptResponse,
  }) async {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    final path = '/api/scripts/debug-runs?limit=$limit';
    try {
      return PanelScriptDebugHistory.fromJson(
        await _api.getJson(
          path,
          expectedInstallation: expectedInstallation,
          beforeAcceptResponse: beforeAcceptResponse,
        ),
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelScriptDebugDetail> fetchRun(
    String debugId, {
    int lines = 1200,
    void Function()? beforeAcceptResponse,
  }) async {
    _requireId(debugId, 'debugId');
    if (lines < 1 || lines > 1200) throw ArgumentError.value(lines, 'lines');
    final path = '/api/scripts/debug-runs/$debugId?lines=$lines';
    try {
      final detail = PanelScriptDebugDetail.fromJson(
        await _api.getJson(
          path,
          expectedInstallation: expectedInstallation,
          beforeAcceptResponse: beforeAcceptResponse,
        ),
      );
      if (detail.run.id != debugId) {
        throw const FormatException('脚本调试状态返回了其他作业');
      }
      return detail;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelScriptDebugRun> fetchRequest(
    String requestId, {
    void Function()? beforeAcceptResponse,
  }) async {
    _requireId(requestId, 'requestId');
    final path = '/api/scripts/debug-requests/$requestId';
    try {
      final payload = await _api.getJson(
        path,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      );
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('原调试提交响应格式无效');
      }
      final run = PanelScriptDebugRun.fromJson(payload['run']);
      if (run.requestId != requestId) {
        throw const FormatException('原调试提交返回了其他请求');
      }
      return run;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelScriptDebugRun> stop(
    String debugId, {
    String? requestId,
    void Function()? beforeDispatch,
  }) async {
    _requireId(debugId, 'debugId');
    requestId ??= newRequestId();
    _requireId(requestId, 'requestId');
    if (requestId == debugId) throw ArgumentError('停止请求必须使用独立标识');
    final path = '/api/scripts/debug-runs/$debugId/stop';
    final payload = await _submit(
      'stop',
      debugId,
      requestId,
      const {},
      beforeDispatch: beforeDispatch,
    );
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('脚本调试停止响应格式无效');
      }
      final run = PanelScriptDebugRun.fromJson(payload['run']);
      if (run.id != debugId) {
        throw const FormatException('停止响应返回了其他调试作业');
      }
      return run;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  static void _requireId(String value, String name) {
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(value)) {
      throw ArgumentError.value(value, name);
    }
  }

  static void _requirePath(String path) {
    if (path.isEmpty ||
        path.length > 4096 ||
        path.startsWith('/') ||
        path.contains('\\') ||
        path.contains('\u0000') ||
        path
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw ArgumentError.value(path, 'path', '脚本路径无效');
    }
  }
}
