import '../models/panel_backup_preflight_receipt.dart';
import 'panel_action_recovery.dart';
import 'panel_action_store.dart';
import 'panel_api_client.dart';

class PanelBackupPreflightActions {
  PanelBackupPreflightActions(this.api);

  final PanelApiClient api;

  Future<bool> prepare({void Function()? beforeDispatch}) async {
    final guard = api.captureMutationDispatch();
    void check() {
      guard();
      beforeDispatch?.call();
    }

    check();
    if (api.actionStore == null) return false;
    Object? payload;
    try {
      payload = await api.getJson(
        '/api/backup/native/preflight-action-capabilities',
        beforeAcceptResponse: check,
      );
    } on PanelApiException catch (error) {
      if (error.statusCode != 404) rethrow;
      check();
      return false;
    }
    check();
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
        !const {'upload', 'cancel'}.containsAll(caps['actions'] as List) ||
        caps['max_records'] is! int ||
        caps['max_records'] != 4096 ||
        caps['max_record_bytes'] is! int ||
        caps['max_record_bytes'] != 16384 ||
        caps['automatic_expiry'] != false) {
      throw const PanelApiException('预检查恢复能力响应无效，未提交操作');
    }
    return true;
  }

  Future<PanelActionRecord> record(String requestId) async {
    final store = api.actionStore;
    if (store == null || !PanelActionRecord.validId(requestId)) {
      throw const PanelApiException('手机预检查操作记录不可用');
    }
    final rows = (await store.load(api.panelId))
        .where(
          (row) => row.kind == 'backup_preflight' && row.requestId == requestId,
        )
        .toList();
    if (rows.length != 1) {
      throw const PanelApiException('原操作记录缺失或身份不明确，结果仍未知');
    }
    return rows.single;
  }

  Future<PanelBackupPreflightReceipt> original(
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
    return (await PanelActionRecoveryManager(api, api.actionStore!).query(
      saved,
      beforeAcceptResponse: beforeAcceptResponse,
    )).backupPreflight!;
  }

  PanelBackupPreflightReceipt parse(
    Object? payload,
    String requestId,
    String action,
    String preflightId,
  ) {
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('原预检查响应无效');
      }
      final receipt = PanelBackupPreflightReceipt.fromJson(
        payload['receipt'],
        requestId,
      );
      if (receipt.action != action || receipt.preflightId != preflightId) {
        throw const FormatException('原预检查回执与提交不匹配');
      }
      return receipt;
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }
}
