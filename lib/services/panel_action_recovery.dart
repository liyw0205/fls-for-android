import '../models/panel_proxy_check.dart';
import '../models/panel_source_job.dart';
import '../models/panel_control.dart';
import '../models/panel_time.dart';
import '../models/panel_notify_delivery.dart';
import '../models/panel_task_save.dart';
import '../models/panel_script_file_receipt.dart';
import '../models/panel_script_debug_receipt.dart';
import '../models/panel_online_source_receipt.dart';
import '../models/panel_online_task_receipt.dart';
import '../models/panel_online_install_receipt.dart';
import '../models/panel_script_rename_receipt.dart';
import '../models/panel_directory_delete.dart';
import '../models/panel_script_transfer_receipt.dart';
import '../models/panel_environment_receipt.dart';
import '../models/panel_log_cleanup_receipt.dart';
import '../models/panel_backup_receipt.dart';
import '../models/panel_backup_preflight_receipt.dart';
import '../models/panel_backup_restore_receipt.dart';
import '../models/panel_backup_followup_receipt.dart';
import '../models/panel_backup_maintenance_receipt.dart';
import 'panel_action_store.dart';
import 'panel_api_client.dart';

class PanelActionReceipt {
  const PanelActionReceipt({
    required this.record,
    required this.state,
    required this.saved,
    required this.results,
    this.action,
    this.reloadRequired = false,
    this.cleanupRequired = false,
    this.changedCount,
    this.skippedCount,
    this.applyStatus,
    this.reauthRequired = false,
    this.proxyCheck,
    this.notifyDelivery,
    this.taskSave,
    this.scriptFile,
    this.scriptRename,
    this.directoryDelete,
    this.scriptTransfer,
    this.environment,
    this.logCleanup,
    this.backup,
    this.backupPreflight,
    this.backupRestore,
    this.backupFollowup,
    this.backupMaintenance,
    this.sourceJob,
    this.control,
    this.time,
    this.scriptDebug,
    this.onlineSource,
    this.onlineTask,
    this.onlineInstall,
  });

  final PanelActionRecord record;
  final String state;
  final bool? saved;
  final String? action;
  final bool reloadRequired;
  final bool cleanupRequired;
  final int? changedCount;
  final int? skippedCount;
  final String? applyStatus;
  final bool reauthRequired;
  final PanelProxyCheckReceipt? proxyCheck;
  final PanelNotifyDeliveryReceipt? notifyDelivery;
  final PanelTaskSaveReceipt? taskSave;
  final PanelScriptFileReceipt? scriptFile;
  final PanelScriptRenameReceipt? scriptRename;
  final PanelDirectoryDeleteReceipt? directoryDelete;
  final PanelScriptTransferReceipt? scriptTransfer;
  final PanelEnvironmentReceipt? environment;
  final PanelLogCleanupReceipt? logCleanup;
  final PanelBackupReceipt? backup;
  final PanelBackupPreflightReceipt? backupPreflight;
  final PanelBackupRestoreReceipt? backupRestore;
  final PanelBackupFollowupReceipt? backupFollowup;
  final PanelBackupMaintenanceReceipt? backupMaintenance;
  final PanelSourceJob? sourceJob;
  final PanelControlResult? control;
  final PanelTimeJob? time;
  final PanelScriptDebugReceipt? scriptDebug;
  final PanelOnlineSourceReceipt? onlineSource;
  final PanelOnlineTaskReceipt? onlineTask;
  final PanelOnlineInstallReceipt? onlineInstall;
  final List<({String targetId, String status})> results;

  factory PanelActionReceipt.fromJson(Object? value, PanelActionRecord record) {
    if (value is! Map<String, dynamic> || value['ok'] != true) {
      throw const FormatException('原操作查询响应无效');
    }
    final row = value['receipt'];
    if (record.kind == 'online_script_install') {
      final install = PanelOnlineInstallReceipt.fromJson(row, record.requestId);
      return PanelActionReceipt(
        record: record,
        state: install.status == 'unknown' ? 'unknown' : install.state,
        saved: null,
        results: const [],
        action: install.action,
        onlineInstall: install,
      );
    }
    if (record.kind == 'online_script_task') {
      final task = PanelOnlineTaskReceipt.fromJson(row, record.requestId);
      return PanelActionReceipt(
        record: record,
        state: task.status == 'unknown' ? 'unknown' : task.state,
        saved: null,
        results: const [],
        action: task.action,
        onlineTask: task,
      );
    }
    if (record.kind == 'online_script_source') {
      final source = PanelOnlineSourceReceipt.fromJson(row, record.requestId);
      return PanelActionReceipt(
        record: record,
        state: source.status == 'unknown' ? 'unknown' : source.state,
        saved: source.action == 'source_save' && source.status == 'saved'
            ? true
            : null,
        results: const [],
        action: source.action,
        onlineSource: source,
      );
    }
    if (record.kind == 'script_debug') {
      final debug = PanelScriptDebugReceipt.fromJson(row, record.requestId);
      return PanelActionReceipt(
        record: record,
        state: debug.status == 'unknown' ? 'unknown' : debug.state,
        saved: null,
        results: const [],
        action: debug.action,
        scriptDebug: debug,
      );
    }
    if (record.kind == 'panel_time') {
      final job = PanelTimeJob.fromJson(value['job']);
      if (job.requestId != record.requestId) {
        throw const FormatException('时间回执请求标识不匹配');
      }
      return PanelActionReceipt(
        record: record,
        state: job.phase,
        saved: job.saved,
        results: const [],
        action: job.mode,
        applyStatus: job.applyStatus,
        time: job,
      );
    }
    if (record.kind == 'panel_control') {
      final control = PanelControlResult.fromJson(value['operation']);
      if (control.requestId != record.requestId) {
        throw const FormatException('控制回执请求标识不匹配');
      }
      return PanelActionReceipt(
        record: record,
        state: control.phase,
        saved: null,
        results: const [],
        action: control.action,
        control: control,
      );
    }
    if (record.kind == 'source_job') {
      final job = PanelSourceJob.fromJson(value['job']);
      if (job.requestId != record.requestId) {
        throw const FormatException('源码作业请求标识不匹配');
      }
      return PanelActionReceipt(
        record: record,
        state: job.checkpointStatus ?? 'unknown',
        saved: null,
        results: const [],
        action: job.action,
        sourceJob: job,
      );
    }
    if (record.kind == 'backup_maintenance') {
      final maintenance = PanelBackupMaintenanceReceipt.fromJson(
        row,
        record.requestId,
      );
      return PanelActionReceipt(
        record: record,
        state: maintenance.status == 'unknown' ? 'unknown' : maintenance.state,
        saved: null,
        results: const [],
        action: maintenance.action,
        backupMaintenance: maintenance,
      );
    }
    if (record.kind == 'backup_followup') {
      final followup = PanelBackupFollowupReceipt.fromJson(
        row,
        record.requestId,
      );
      return PanelActionReceipt(
        record: record,
        state: followup.status == 'unknown' ? 'unknown' : followup.state,
        saved: null,
        results: const [],
        action: followup.action,
        backupFollowup: followup,
      );
    }
    if (record.kind == 'backup_restore') {
      final restore = PanelBackupRestoreReceipt.fromJson(row, record.requestId);
      return PanelActionReceipt(
        record: record,
        state: restore.status == 'unknown' ? 'unknown' : restore.state,
        saved: null,
        results: const [],
        action: restore.action,
        backupRestore: restore,
      );
    }
    if (record.kind == 'backup_preflight') {
      final preflight = PanelBackupPreflightReceipt.fromJson(
        row,
        record.requestId,
      );
      return PanelActionReceipt(
        record: record,
        state: preflight.status == 'unknown' ? 'unknown' : preflight.state,
        saved: null,
        results: const [],
        action: preflight.action,
        backupPreflight: preflight,
      );
    }
    if (record.kind == 'backup') {
      final backup = PanelBackupReceipt.fromJson(row, record.requestId);
      return PanelActionReceipt(
        record: record,
        state: backup.status == 'unknown' ? 'unknown' : backup.state,
        saved: null,
        results: const [],
        action: backup.action,
        backup: backup,
      );
    }
    if (record.kind == 'log_cleanup') {
      final cleanup = PanelLogCleanupReceipt.fromJson(row, record.requestId);
      return PanelActionReceipt(
        record: record,
        state: cleanup.status == 'unknown' ? 'unknown' : cleanup.state,
        saved: null,
        results: const [],
        action: cleanup.action,
        logCleanup: cleanup,
      );
    }
    if (record.kind == 'environment') {
      final environment = PanelEnvironmentReceipt.fromJson(
        row,
        record.requestId,
      );
      return PanelActionReceipt(
        record: record,
        state: environment.status == 'unknown' ? 'unknown' : environment.state,
        saved: null,
        results: const [],
        action: environment.action,
        environment: environment,
      );
    }
    if (record.kind == 'script_transfer') {
      final transfer = PanelScriptTransferReceipt.fromJson(
        row,
        record.requestId,
      );
      return PanelActionReceipt(
        record: record,
        state: transfer.status == 'unknown' ? 'unknown' : transfer.state,
        saved: null,
        results: const [],
        action: transfer.action,
        scriptTransfer: transfer,
      );
    }
    if (record.kind == 'script_directory_delete') {
      final deletion = PanelDirectoryDeleteReceipt.fromJson(
        row,
        record.requestId,
      );
      return PanelActionReceipt(
        record: record,
        state: deletion.status == 'unknown' ? 'unknown' : 'recorded',
        saved: null,
        results: const [],
        action: deletion.action,
        directoryDelete: deletion,
      );
    }
    if (record.kind == 'script_rename') {
      final rename = PanelScriptRenameReceipt.fromJson(row, record.requestId);
      return PanelActionReceipt(
        record: record,
        state: rename.state,
        saved: rename.saved,
        results: const [],
        action: rename.action,
        scriptRename: rename,
      );
    }
    if (record.kind == 'script_file') {
      final file = PanelScriptFileReceipt.fromJson(row, record.requestId);
      return PanelActionReceipt(
        record: record,
        state: file.state,
        saved: file.saved,
        results: const [],
        action: file.action,
        scriptFile: file,
      );
    }
    if (record.kind == 'task_save') {
      final save = PanelTaskSaveReceipt.fromJson(row, record.requestId);
      return PanelActionReceipt(
        record: record,
        state: save.state,
        saved: save.saved,
        results: const [],
        action: save.action,
        reloadRequired: save.reloadStatus == 'failed',
        taskSave: save,
      );
    }
    if (record.kind == 'notify_delivery') {
      final delivery = PanelNotifyDeliveryReceipt.fromJson(
        row,
        record.requestId,
      );
      return PanelActionReceipt(
        record: record,
        state: delivery.state,
        saved: null,
        results: const [],
        action: delivery.action,
        notifyDelivery: delivery,
      );
    }
    if (record.kind == 'proxy_check') {
      final check = PanelProxyCheckReceipt.fromJson(row, record.requestId);
      return PanelActionReceipt(
        record: record,
        state: (row as Map<String, dynamic>)['state'] as String,
        saved: null,
        results: const [],
        proxyCheck: check,
      );
    }
    if (row is! Map<String, dynamic> ||
        row['request_id'] != record.requestId ||
        row['kind'] != record.kind ||
        !{'recorded', 'unknown'}.contains(row['state']) ||
        !row.containsKey('saved') ||
        (row['saved'] != null && row['saved'] is! bool) ||
        row['results'] is! List ||
        (!{
              'global_env',
              'config_save',
              'config_apply',
              'notify_config',
            }.contains(record.kind) &&
            (row['results'] as List).isEmpty) ||
        (row['results'] as List).length > 10000 ||
        (row.containsKey('reload_required') &&
            row['reload_required'] is! bool) ||
        (row.containsKey('cleanup_required') &&
            row['cleanup_required'] is! bool)) {
      throw const FormatException('原操作回执与记录不匹配');
    }
    if (record.kind == 'task' &&
        !const {
          'enable',
          'disable',
          'run',
          'stop',
          'delete',
          'copy',
          'pin',
          'unpin',
          'assign_collection',
          'clear_collection',
        }.contains(row['action'])) {
      throw const FormatException('原任务操作无效');
    }
    if (record.kind == 'global_env' &&
        (!const {
              'new',
              'edit',
              'delete',
              'replace',
              'import',
            }.contains(row['action']) ||
            (row['results'] as List).isNotEmpty ||
            (row['state'] == 'recorded'
                ? row['saved'] != true ||
                      row['changed_count'] is! int ||
                      (row['changed_count'] as int) < 0 ||
                      row['skipped_count'] is! int ||
                      (row['skipped_count'] as int) < 0
                : row['saved'] != null ||
                      row['changed_count'] != null ||
                      row['skipped_count'] != null))) {
      throw const FormatException('原变量操作结论无效');
    }
    final config = {'config_save', 'config_apply'}.contains(record.kind);
    if (config &&
        ((row['results'] as List).isNotEmpty ||
            row['reauth_required'] is! bool ||
            !{'succeeded', 'failed', 'unknown'}.contains(row['apply_status']) ||
            row['saved'] == false ||
            (record.kind == 'config_apply' &&
                (row['saved'] != true || row['reauth_required'] != false)) ||
            (row['state'] == 'recorded'
                ? row['saved'] != true || row['apply_status'] == 'unknown'
                : row['apply_status'] != 'unknown'))) {
      throw const FormatException('原应用配置结论无效');
    }
    if (record.kind == 'notify_config' &&
        (!{
              'request_id',
              'kind',
              'action',
              'state',
              'saved',
              'results',
            }.containsAll(row.keys) ||
            !{
              'new',
              'edit',
              'toggle',
              'delete',
              'default',
            }.contains(row['action']) ||
            (row['state'] == 'recorded'
                ? row['saved'] != true
                : row['saved'] != null))) {
      throw const FormatException('原通知配置结论无效');
    }
    final results = <({String targetId, String status})>[];
    final ids = <String>{};
    for (final item in row['results'] as List) {
      if (item is! Map<String, dynamic> ||
          (record.kind == 'notify_config' &&
              !{'target_id', 'status'}.containsAll(item.keys)) ||
          item['target_id'] is! String ||
          (item['target_id'] as String).isEmpty ||
          (item['target_id'] as String).contains('\u0000') ||
          !ids.add(item['target_id'] as String) ||
          !{
            'succeeded',
            'skipped',
            'failed',
            'unknown',
            'not_attempted',
          }.contains(item['status']) ||
          (row['state'] == 'recorded' && item['status'] == 'unknown')) {
        throw const FormatException('原操作逐项结果无效');
      }
      results.add((
        targetId: item['target_id'] as String,
        status: item['status'] as String,
      ));
    }
    if (record.kind == 'task_config' &&
        (results.length != 1 ||
            (row['state'] == 'unknown' &&
                (row['saved'] != null || results.single.status != 'unknown')) ||
            (row['state'] == 'recorded' &&
                (row['saved'] == null ||
                    results.single.status !=
                        (row['saved'] == true ? 'succeeded' : 'failed'))))) {
      throw const FormatException('原配置保存结论无效');
    }
    if (record.kind == 'proxy_config' &&
        (!{'new', 'edit', 'toggle', 'delete'}.contains(row['action']) ||
            results.length != 1 ||
            results.single.targetId.length > 200 ||
            RegExp(r'[\x00-\x1f]').hasMatch(results.single.targetId) ||
            (row['state'] == 'recorded'
                ? row['saved'] != true || results.single.status != 'succeeded'
                : row['saved'] != null ||
                      results.single.status != 'unknown'))) {
      throw const FormatException('原代理操作结论无效');
    }
    if (record.kind == 'notify_config' &&
        (row['action'] == 'default'
            ? results.isNotEmpty
            : results.length != 1 ||
                  results.single.targetId.length > 200 ||
                  RegExp(r'[\x00-\x1f]').hasMatch(results.single.targetId) ||
                  results.single.status !=
                      (row['state'] == 'recorded' ? 'succeeded' : 'unknown'))) {
      throw const FormatException('原通知配置目标无效');
    }
    return PanelActionReceipt(
      record: record,
      state: row['state'] as String,
      saved: row['saved'] as bool?,
      action:
          {
            'task',
            'global_env',
            'proxy_config',
            'notify_config',
          }.contains(record.kind)
          ? row['action'] as String
          : null,
      changedCount: record.kind == 'global_env'
          ? row['changed_count'] as int?
          : null,
      skippedCount: record.kind == 'global_env'
          ? row['skipped_count'] as int?
          : null,
      applyStatus: config ? row['apply_status'] as String : null,
      reauthRequired: config && row['reauth_required'] == true,
      reloadRequired: row['reload_required'] == true,
      cleanupRequired: row['cleanup_required'] == true,
      results: List.unmodifiable(results),
    );
  }
}

class PanelActionRecoveryManager {
  PanelActionRecoveryManager(this.api, this.store);

  final PanelApiClient api;
  final PanelActionStore store;

  Future<List<PanelActionRecord>> load() => store.load(api.panelId);

  Future<PanelActionReceipt> query(
    PanelActionRecord record, {
    void Function()? beforeAcceptResponse,
  }) async {
    final guard =
        const {
          'config_save',
          'config_apply',
          'backup_restore',
          'backup_maintenance',
          'source_job',
          'panel_control',
          'panel_time',
          'script_debug',
          'online_script_source',
          'online_script_task',
          'online_script_install',
        }.contains(record.kind)
        ? api.captureMutationDispatch()
        : null;
    void check() {
      guard?.call();
      beforeAcceptResponse?.call();
    }

    check();
    if (record.panelId != PanelActionRecord.canonicalPanelId(api.panelId)) {
      throw const PanelApiException('操作记录属于其他面板');
    }
    final path = switch (record.kind) {
      'task' => '/api/task/requests/${record.requestId}',
      'script_debug' =>
        '/api/scripts/debug-action-requests/${record.requestId}',
      'online_script_source' =>
        '/api/online-scripts/source-action-requests/${record.requestId}',
      'online_script_task' =>
        '/api/online-scripts/task-action-requests/${record.requestId}',
      'online_script_install' =>
        '/api/online-scripts/install-action-requests/${record.requestId}',
      'source_job' => '/api/about/native/source-jobs/${record.requestId}',
      'panel_control' =>
        '/api/about/native/control-requests/${record.requestId}',
      'panel_time' => '/api/about/native/time-requests/${record.requestId}',
      'task_config' => '/api/task/config-requests/${record.requestId}',
      'task_save' => '/api/task/save-requests/${record.requestId}',
      'script_file' => '/api/script-file-actions/requests/${record.requestId}',
      'script_rename' =>
        '/api/script-rename-actions/requests/${record.requestId}',
      'script_directory_delete' =>
        '/api/scripts/directory-delete/requests/${record.requestId}',
      'script_transfer' =>
        '/api/scripts/transfer-action-requests/${record.requestId}',
      'environment' => '/api/deps/action-requests/${record.requestId}',
      'log_cleanup' => '/api/logs/cleanup/action-requests/${record.requestId}',
      'backup' => '/api/backup/native/action-requests/${record.requestId}',
      'backup_preflight' =>
        '/api/backup/native/preflight-action-requests/${record.requestId}',
      'backup_restore' =>
        '/api/backup/native/restore-action-requests/${record.requestId}',
      'backup_followup' =>
        '/api/backup/native/followup-action-requests/${record.requestId}',
      'backup_maintenance' =>
        '/api/backup/native/maintenance-action-requests/${record.requestId}',
      'global_env' => '/api/env/action-requests/${record.requestId}',
      'config_save' => '/api/config/action-requests/save/${record.requestId}',
      'config_apply' => '/api/config/action-requests/apply/${record.requestId}',
      'proxy_config' => '/api/proxy/action-requests/${record.requestId}',
      'proxy_check' => '/api/proxy/check-requests/${record.requestId}',
      'notify_config' => '/api/notify/action-requests/${record.requestId}',
      'notify_delivery' =>
        '/api/notify/delivery-action-requests/${record.requestId}',
      'collection_save' => '/api/collection/requests/save/${record.requestId}',
      _ => '/api/collection/requests/delete/${record.requestId}',
    };
    String? installation;
    try {
      installation = await api.fetchInstallationIdentity(
        beforeAcceptResponse:
            const {
              'config_save',
              'config_apply',
              'script_debug',
              'online_script_source',
              'online_script_task',
              'online_script_install',
            }.contains(record.kind)
            ? check
            : null,
      );
    } on PanelApiException catch (error) {
      check();
      if (error.statusCode != 503 ||
          error.data?['code'] != 'panel_storage_busy' ||
          !const {
            'backup_restore',
            'backup_maintenance',
          }.contains(record.kind)) {
        rethrow;
      }
      return _queryPendingData(record, path, check);
    }
    check();
    _checkInstallation(installation, record);
    return _original(record, path, check);
  }

  void _checkInstallation(String? installation, PanelActionRecord record) {
    if (installation == null) {
      throw const PanelApiException('当前面板尚不支持原操作查询，请升级 FLS');
    }
    if (installation != record.installationId) {
      throw const PanelApiException('此地址的面板已更换，原操作结果仍未知');
    }
  }

  Future<PanelActionReceipt> _queryPendingData(
    PanelActionRecord record,
    String path,
    void Function()? beforeAcceptResponse,
  ) async {
    final guard = api.captureMutationDispatch();
    void check() {
      guard();
      beforeAcceptResponse?.call();
    }

    check();
    final result = await _original(record, path, check);
    final restore = result.backupRestore;
    final maintenance = result.backupMaintenance;
    final target = restore?.restoreId ?? maintenance?.restoreId;
    if (target == null ||
        !(restore != null &&
                const {
                  'submit',
                  'recover_directories',
                }.contains(restore.action) ||
            maintenance != null &&
                const {
                  'recover_directories',
                  'finalize_directories',
                }.contains(maintenance.action))) {
      throw const PanelApiException('当前会话只能处理绑定的目录恢复，原结果仍未知');
    }
    final installation = await api.fetchInstallationIdentity(
      recoveryRestoreId: target,
      beforeAcceptResponse: check,
    );
    check();
    _checkInstallation(installation, record);
    return result;
  }

  Future<PanelActionReceipt> _original(
    PanelActionRecord record,
    String path,
    void Function()? beforeAcceptResponse,
  ) async {
    Object? payload;
    try {
      payload = await api.getJson(
        path,
        expectedInstallation: record.installationId,
        beforeAcceptResponse: beforeAcceptResponse,
      );
    } on PanelApiException catch (error) {
      if (error.statusCode == 404) {
        throw const PanelApiException('未找到原回执，操作结果仍未知，请核对面板状态');
      }
      rethrow;
    }
    try {
      return PanelActionReceipt.fromJson(payload, record);
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }
}
