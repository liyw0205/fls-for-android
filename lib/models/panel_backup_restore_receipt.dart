class PanelBackupRestoreReceipt {
  const PanelBackupRestoreReceipt._({
    required this.requestId,
    required this.action,
    required this.state,
    required this.status,
    required this.restoreId,
    required this.code,
  });

  final String requestId;
  final String action;
  final String state;
  final String status;
  final String restoreId;
  final String code;

  factory PanelBackupRestoreReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'status',
      'restore_id',
      'code',
    };
    final validId = RegExp(r'^[a-f0-9]{32}$');
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !validId.hasMatch(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'backup_restore' ||
        !const {
          'submit',
          'resolve',
          'recover_directories',
        }.contains(value['action']) ||
        value['restore_id'] is! String ||
        !validId.hasMatch(value['restore_id'] as String)) {
      throw const FormatException('原恢复回执身份无效');
    }
    final action = value['action'] as String;
    final target = value['restore_id'] as String;
    if ((action == 'submit') != (target == requestId)) {
      throw const FormatException('原恢复目标身份无效');
    }
    final outcomes = switch (action) {
      'submit' => const {
        ('accepted', 'restore_submitted'),
        ('failed', 'restore_start_failed'),
        ('rejected', 'restore_id_conflict'),
        ('rejected', 'restore_busy'),
        ('rejected', 'directory_recovery_required'),
        ('rejected', 'dependency_cleanup_required'),
        ('rejected', 'preflight_not_found'),
        ('rejected', 'preflight_not_ready'),
        ('rejected', 'preflight_expired'),
        ('rejected', 'preflight_identity_conflict'),
        ('rejected', 'dependency_file_missing'),
        ('rejected', 'restore_history_full'),
        ('rejected', 'preflight_already_used'),
        ('rejected', 'restore_previous_unresolved'),
        ('rejected', 'insufficient_restore_storage'),
        ('rejected', 'preflight_archive_changed'),
        ('rejected', 'live_restore_target_invalid'),
      },
      'resolve' => const {
        ('completed', 'operator_confirmed_restored'),
        ('completed', 'operator_confirmed_not_applied'),
        ('rejected', 'restore_still_active'),
        ('rejected', 'directory_recovery_required'),
        ('rejected', 'restore_not_found'),
        ('rejected', 'restore_already_resolved'),
      },
      _ => const {
        ('completed', 'directories_rolled_back'),
        ('completed', 'directory_cleanup_restored'),
        ('completed', 'directory_cleanup_not_applied'),
        ('rejected', 'restore_still_active'),
        ('rejected', 'restore_not_found'),
        ('rejected', 'restore_identity_conflict'),
      },
    };
    final state = value['state'];
    final status = value['status'];
    final code = value['code'];
    if (!(state == 'unknown' && status == 'unknown' && code == 'interrupted' ||
        state == 'recorded' &&
            (outcomes.contains((status, code)) ||
                status == 'unknown' && code == 'legacy_result_unavailable'))) {
      throw const FormatException('原恢复结论无效');
    }
    return PanelBackupRestoreReceipt._(
      requestId: requestId,
      action: action,
      state: state as String,
      status: status as String,
      restoreId: target,
      code: code as String,
    );
  }

  String get resultLabel => switch (code) {
    'restore_submitted' => '恢复提交已受理',
    'restore_start_failed' => '恢复启动失败',
    'operator_confirmed_restored' => '已保存人工确认：目录已恢复',
    'operator_confirmed_not_applied' => '已保存人工确认：恢复未应用',
    'directories_rolled_back' => '本次已回滚未完成的目录替换',
    'directory_cleanup_restored' => '已清理现场，保留既有恢复结果',
    'directory_cleanup_not_applied' => '已清理现场，保留原目录',
    _ => status == 'rejected' ? '原请求未执行' : '原请求结果仍未知',
  };

  String get detailLabel => switch (code) {
    'restore_submitted' => '目录和后续处理完成情况待核对',
    'restore_start_failed' => '本次未能启动恢复作业',
    'operator_confirmed_restored' ||
    'operator_confirmed_not_applied' => '此结果仅记录人工声明',
    'directories_rolled_back' => '依赖和调度器结果需单独核对',
    'directory_cleanup_restored' ||
    'directory_cleanup_not_applied' => '本次仅收尾已有目录事务',
    'restore_id_conflict' => '恢复身份与既有记录冲突',
    'restore_busy' || 'restore_still_active' => '面板仍有恢复作业运行',
    'directory_recovery_required' => '需先处理未完成的目录现场',
    'dependency_cleanup_required' => '需先清理依赖资源',
    'preflight_not_found' => '原预检查不存在',
    'preflight_not_ready' => '原预检查尚未就绪',
    'preflight_expired' => '原预检查已过期',
    'preflight_identity_conflict' ||
    'restore_identity_conflict' => '面板或目录身份已变化',
    'dependency_file_missing' => '归档缺少所选依赖文件',
    'restore_history_full' => '恢复记录容量已满',
    'preflight_already_used' => '原预检查已用于其他恢复',
    'restore_previous_unresolved' => '需先核对上次恢复结果',
    'insufficient_restore_storage' => '恢复所需存储空间不足',
    'preflight_archive_changed' => '原预检查归档已变化',
    'live_restore_target_invalid' => '目标目录不可用于恢复',
    'restore_not_found' => '原恢复记录不存在',
    'restore_already_resolved' => '原恢复已有人工确认',
    'legacy_result_unavailable' => '原次执行缺少独立结果',
    _ => '原次执行中断，结果未确认',
  };
}
