import '../models/panel_log_cleanup.dart';
import '../models/panel_log_cleanup_receipt.dart';
import 'panel_action_recovery.dart';
import 'panel_action_store.dart';
import 'panel_api_client.dart';

class PanelLogCleanupActions {
  PanelLogCleanupActions(this.api);

  final PanelApiClient api;
  final _protocols = <String, bool>{};
  final _dispatchAttempts = <String>{};

  bool? usesReceipts(String requestId) => _protocols[requestId];
  bool dispatchAttempted(String requestId) =>
      _dispatchAttempts.contains(requestId);
  void markDispatchAttempt(String requestId) =>
      _dispatchAttempts.add(requestId);

  Future<bool> prepare(
    String requestId, {
    void Function()? beforeDispatch,
    String? expectedInstallation,
  }) async {
    if (!PanelActionRecord.validId(requestId)) {
      throw ArgumentError.value(requestId, 'requestId');
    }
    final guard = api.captureMutationDispatch();
    void check() {
      guard();
      beforeDispatch?.call();
    }

    check();
    var recorded = false;
    if (api.actionStore != null) {
      Object? payload;
      try {
        payload = await api.getJson(
          '/api/logs/cleanup/action-capabilities',
          expectedInstallation: expectedInstallation,
          beforeAcceptResponse: check,
        );
        recorded = true;
      } on PanelApiException catch (error) {
        if (error.statusCode != 404) rethrow;
      }
      check();
      if (recorded) {
        final caps = payload is Map<String, dynamic>
            ? payload['capabilities']
            : null;
        if (payload is! Map<String, dynamic> ||
            payload['ok'] != true ||
            caps is! Map<String, dynamic> ||
            caps['version'] is! int ||
            caps['version'] != 1 ||
            caps['original_results'] != true ||
            caps['actions'] is! List ||
            (caps['actions'] as List).length != 2 ||
            (caps['actions'] as List).toSet().length != 2 ||
            !const {
              'delete',
              'reconcile',
            }.containsAll(caps['actions'] as List) ||
            caps['max_records'] is! int ||
            caps['max_records'] != 4096 ||
            caps['max_record_bytes'] is! int ||
            caps['max_record_bytes'] != 16384 ||
            caps['max_items'] is! int ||
            caps['max_items'] != 200 ||
            caps['automatic_expiry'] != false) {
          throw const PanelApiException('日志清理恢复能力响应无效，未提交操作');
        }
      }
    }
    check();
    _protocols[requestId] = recorded;
    return recorded;
  }

  Future<PanelActionRecord> record(String requestId) async {
    final store = api.actionStore;
    if (store == null || !PanelActionRecord.validId(requestId)) {
      throw const PanelApiException('手机日志清理操作记录不可用');
    }
    final rows = (await store.load(api.panelId))
        .where((r) => r.kind == 'log_cleanup' && r.requestId == requestId)
        .toList();
    if (rows.length != 1) throw const PanelApiException('原操作记录缺失或身份不明确，结果仍未知');
    return rows.single;
  }

  Future<PanelLogCleanupReceipt> original(
    String requestId, {
    String? expectedInstallation,
    void Function()? beforeAcceptResponse,
  }) async {
    final saved = await record(requestId);
    beforeAcceptResponse?.call();
    if (expectedInstallation != null &&
        saved.installationId != expectedInstallation) {
      throw const PanelApiException('原操作记录的面板身份已变化');
    }
    return (await PanelActionRecoveryManager(
      api,
      api.actionStore!,
    ).query(saved, beforeAcceptResponse: beforeAcceptResponse)).logCleanup!;
  }

  Future<PanelLogCleanupResult> current(
    String cleanupId, {
    required String expectedInstallation,
    void Function()? beforeAcceptResponse,
  }) async {
    if (!validLogCleanupId(cleanupId)) {
      throw ArgumentError.value(cleanupId, 'cleanupId');
    }
    const prefix = '/api/logs/cleanup/requests/';
    try {
      return PanelLogCleanupResult.fromJson(
        await api.getJson(
          '$prefix$cleanupId',
          expectedInstallation: expectedInstallation,
          beforeAcceptResponse: beforeAcceptResponse,
        ),
        requestId: cleanupId,
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: '$prefix$cleanupId');
    }
  }

  Future<PanelLogCleanupReceipt> reconcile(
    String cleanupId,
    String requestId, {
    required String expectedInstallation,
    void Function()? beforeDispatch,
  }) async {
    if (!validLogCleanupId(cleanupId) || cleanupId == requestId) {
      throw ArgumentError('现场核对需要独立的新请求标识');
    }
    if (dispatchAttempted(requestId)) throw StateError('请查询原核对请求，不能重复提交');
    final guard = api.captureMutationDispatch();
    void check() {
      guard();
      beforeDispatch?.call();
    }

    final recorded = await prepare(
      requestId,
      expectedInstallation: expectedInstallation,
      beforeDispatch: check,
    );
    if (!recorded) throw const PanelApiException('当前面板不支持独立现场核对，请升级 FLS');
    final payload = await api.postJson(
      '/api/logs/cleanup/requests/$cleanupId/reconcile',
      {'request_id': requestId, 'record_result': true},
      expectedInstallation: expectedInstallation,
      beforeSend: check,
      beforeAcceptResponse: check,
      onDispatch: () => markDispatchAttempt(requestId),
    );
    return parse(payload, requestId, 'reconcile', cleanupId);
  }

  PanelLogCleanupReceipt parse(
    Object? payload,
    String requestId,
    String action,
    String cleanupId,
  ) {
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('原日志清理响应无效');
      }
      final receipt = PanelLogCleanupReceipt.fromJson(
        payload['receipt'],
        requestId,
      );
      if (receipt.action != action || receipt.cleanupId != cleanupId) {
        throw const FormatException('原日志清理回执与提交不匹配');
      }
      return receipt;
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }
}
