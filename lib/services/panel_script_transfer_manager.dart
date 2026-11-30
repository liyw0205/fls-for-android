import '../models/panel_script_transfer_receipt.dart';
import 'panel_action_recovery.dart';
import 'panel_action_store.dart';
import 'panel_api_client.dart';

class PanelScriptTransferManager {
  PanelScriptTransferManager(this.api);

  final PanelApiClient api;
  ({String requestId, bool recorded})? _lastProtocol;

  bool? usesReceipts(String requestId) =>
      _lastProtocol?.requestId == requestId ? _lastProtocol?.recorded : null;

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
          '/api/scripts/transfer-action-capabilities',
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
            caps['transports'] is! List ||
            (caps['transports'] as List).length != 3 ||
            (caps['transports'] as List).toSet().length != 3 ||
            !{
              'file',
              'repo',
              'import',
            }.containsAll(caps['transports'] as List) ||
            caps['actions'] is! List ||
            (caps['actions'] as List).length != 2 ||
            (caps['actions'] as List).toSet().length != 2 ||
            !{'start', 'cancel'}.containsAll(caps['actions'] as List) ||
            caps['max_records'] != 4096 ||
            caps['max_record_bytes'] != 16384 ||
            caps['automatic_expiry'] != false) {
          throw const PanelApiException('拉取与导入恢复能力响应无效，未提交操作');
        }
      }
    }
    check();
    _lastProtocol = (requestId: requestId, recorded: recorded);
    return recorded;
  }

  Future<PanelActionRecord> record(String requestId) async {
    final store = api.actionStore;
    if (store == null || !PanelActionRecord.validId(requestId)) {
      throw const PanelApiException('手机拉取或导入操作记录不可用');
    }
    final rows = (await store.load(api.panelId))
        .where(
          (row) => row.kind == 'script_transfer' && row.requestId == requestId,
        )
        .toList();
    if (rows.length != 1) throw const PanelApiException('原操作记录缺失或身份不明确，结果仍未知');
    return rows.single;
  }

  Future<PanelScriptTransferReceipt> original(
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
    ).query(saved, beforeAcceptResponse: beforeAcceptResponse)).scriptTransfer!;
  }
}
