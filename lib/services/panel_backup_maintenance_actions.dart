import '../models/panel_backup.dart';
import '../models/panel_backup_maintenance_receipt.dart';
import '../models/panel_directory_maintenance.dart';
import '../models/panel_dependency_maintenance.dart';
import 'panel_action_recovery.dart';
import 'panel_action_store.dart';
import 'panel_api_client.dart';

class PanelBackupMaintenanceActions {
  PanelBackupMaintenanceActions(
    this.api, {
    this.generation,
    this.recoveryRestoreId,
    this.expectedInstallation,
  });

  final PanelApiClient api;
  final int Function()? generation;
  final String? recoveryRestoreId;
  final String? expectedInstallation;

  void Function() _guard(void Function()? additional) {
    final apiGuard = api.captureMutationDispatch();
    final current = generation?.call();
    return () {
      apiGuard();
      if (current != generation?.call()) {
        throw const PanelApiException('备份页面状态已改变，已忽略操作');
      }
      additional?.call();
    };
  }

  Future<bool> prepare({void Function()? beforeDispatch}) async {
    final check = _guard(beforeDispatch);
    check();
    if (api.actionStore == null) return false;
    Object? payload;
    try {
      payload = await api.getJson(
        '/api/backup/native/maintenance-action-capabilities',
        recoveryRestoreId: recoveryRestoreId,
        expectedInstallation: expectedInstallation,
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
        (caps['actions'] as List).length != 4 ||
        (caps['actions'] as List).toSet().length != 4 ||
        !PanelBackupMaintenanceReceipt.actions.containsAll(
          caps['actions'] as List,
        ) ||
        caps['max_records'] is! int ||
        caps['max_records'] != 4096 ||
        caps['max_record_bytes'] is! int ||
        caps['max_record_bytes'] != 16384 ||
        caps['automatic_expiry'] != false) {
      throw const PanelApiException('现场维护原结果能力响应无效，未提交操作');
    }
    return true;
  }

  Future<PanelActionRecord> record(String requestId) async {
    final store = api.actionStore;
    if (store == null || !PanelActionRecord.validId(requestId)) {
      throw const PanelApiException('手机现场维护记录不可用');
    }
    final rows = (await store.load(api.panelId))
        .where(
          (row) =>
              row.kind == 'backup_maintenance' && row.requestId == requestId,
        )
        .toList();
    if (rows.length != 1) throw const PanelApiException('原操作记录缺失或身份不明确，结果仍未知');
    return rows.single;
  }

  Future<PanelBackupMaintenanceReceipt> original(
    String requestId, {
    String? expectedInstallation,
    void Function()? beforeAcceptResponse,
  }) async {
    final check = _guard(beforeAcceptResponse);
    final saved = await record(requestId);
    check();
    if (expectedInstallation != null &&
        saved.installationId != expectedInstallation) {
      throw const PanelApiException('原操作记录的面板身份已变化');
    }
    return (await PanelActionRecoveryManager(
      api,
      api.actionStore!,
    ).query(saved, beforeAcceptResponse: check)).backupMaintenance!;
  }

  Future<PanelBackupMaintenanceReceipt> submit({
    required String requestId,
    required String action,
    String? restoreId,
    String? operationId,
    String? eventId,
    String? version,
    void Function()? beforeDispatch,
    void Function()? onDispatch,
  }) async {
    if (!PanelBackupMaintenanceReceipt.validTargets(
          requestId,
          action,
          restoreId,
          operationId,
          eventId,
        ) ||
        (action == 'acknowledge_archive'
            ? version != null
            : version == null ||
                  !RegExp(r'^[a-f0-9]{64}$').hasMatch(version))) {
      throw ArgumentError('现场维护请求、目标或确认版本无效');
    }
    if (recoveryRestoreId != null &&
        (restoreId != recoveryRestoreId ||
            !const {
              'recover_directories',
              'finalize_directories',
            }.contains(action))) {
      throw const PanelApiException('当前页面只能处理绑定的目录现场');
    }
    final check = _guard(beforeDispatch);
    check();
    if (!await prepare(beforeDispatch: check)) {
      throw const PanelApiException('当前面板不支持独立现场维护结果，请升级 FLS');
    }
    check();
    final path = switch (action) {
      'cleanup_dependencies' =>
        'dependency-maintenance/$restoreId/$operationId/cleanup',
      'recover_directories' => 'directory-maintenance/$restoreId/recover',
      'finalize_directories' => 'directory-maintenance/$restoreId/finalize',
      _ => 'restore-maintenance/$eventId/ack',
    };
    final payload = await api.postJson(
      '/api/backup/native/$path',
      {
        'request_id': requestId,
        'record_result': true,
        if (action != 'acknowledge_archive') ...{
          'confirm': true,
          'version': version,
        },
      },
      beforeSend: check,
      recoveryRestoreId: recoveryRestoreId,
      expectedInstallation: expectedInstallation,
      beforeAcceptResponse: check,
      onDispatch: onDispatch,
    );
    check();
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('原现场维护响应无效');
      }
      final result = PanelBackupMaintenanceReceipt.fromJson(
        payload['receipt'],
        requestId,
      );
      if (result.action != action ||
          result.restoreId != restoreId ||
          result.operationId != operationId ||
          result.eventId != eventId) {
        throw const FormatException('原现场维护回执与提交不匹配');
      }
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }

  Future<Object> current(
    PanelBackupMaintenanceReceipt original, {
    String? expectedInstallation,
    void Function()? beforeAcceptResponse,
  }) async {
    final check = _guard(beforeAcceptResponse);
    final saved = await record(original.requestId);
    check();
    if (expectedInstallation != null &&
        expectedInstallation != saved.installationId) {
      throw const PanelApiException('原操作记录的面板身份已变化');
    }
    final directory = const {
      'recover_directories',
      'finalize_directories',
    }.contains(original.action);
    final target = directory ? original.restoreId : null;
    if (recoveryRestoreId != null && recoveryRestoreId != target) {
      throw const PanelApiException('原现场不属于当前恢复');
    }
    final installation = await api.fetchInstallationIdentity(
      recoveryRestoreId: target,
    );
    check();
    if (installation != saved.installationId) {
      throw const PanelApiException('此地址的面板已更换，不能核对原现场');
    }
    final path = switch (original.action) {
      'cleanup_dependencies' =>
        'dependency-maintenance/${original.restoreId}/${original.operationId}',
      'acknowledge_archive' => 'restore-maintenance',
      _ => 'directory-maintenance/${original.restoreId}',
    };
    final payload = await api.getJson(
      '/api/backup/native/$path',
      expectedInstallation: saved.installationId,
      recoveryRestoreId: target,
      beforeAcceptResponse: check,
    );
    check();
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('现场查询响应无效');
      }
      if (original.action == 'acknowledge_archive') {
        return PanelBackupMaintenance.fromJson(payload);
      }
      if (original.action == 'cleanup_dependencies') {
        final result = PanelDependencyMaintenance.fromJson(
          payload['dependency'],
        );
        if (result.requestId != original.restoreId ||
            result.operationId != original.operationId) {
          throw const FormatException('当前依赖现场身份与原目标不一致');
        }
        return result;
      }
      final result = PanelDirectoryMaintenance.fromJson(payload['directory']);
      if (result.requestId != original.restoreId) {
        throw const FormatException('当前目录现场身份与原目标不一致');
      }
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }
}
