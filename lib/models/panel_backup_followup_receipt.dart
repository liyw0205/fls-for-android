class PanelBackupFollowupReceipt {
  const PanelBackupFollowupReceipt._({
    required this.requestId,
    required this.action,
    required this.state,
    required this.status,
    required this.restoreId,
    required this.operationId,
    required this.code,
  });

  final String requestId;
  final String action;
  final String state;
  final String status;
  final String restoreId;
  final String operationId;
  final String code;

  factory PanelBackupFollowupReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'status',
      'restore_id',
      'operation_id',
      'code',
    };
    final validId = RegExp(r'^[a-f0-9]{32}$');
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !validId.hasMatch(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'backup_followup' ||
        !const {
          'reload_scheduler',
          'install_dependencies',
          'cleanup_dependencies',
        }.contains(value['action']) ||
        value['restore_id'] is! String ||
        !validId.hasMatch(value['restore_id'] as String) ||
        value['operation_id'] is! String ||
        !validId.hasMatch(value['operation_id'] as String)) {
      throw const FormatException('原后续处理回执身份无效');
    }
    final action = value['action'] as String;
    final restoreId = value['restore_id'] as String;
    final operationId = value['operation_id'] as String;
    if (restoreId == requestId ||
        (action == 'cleanup_dependencies') == (operationId == requestId)) {
      throw const FormatException('原后续处理目标身份无效');
    }
    const rejections = {
      ('rejected', 'restore_not_found'),
      ('rejected', 'restore_not_committed'),
      ('rejected', 'restore_outcome_unknown'),
      ('rejected', 'operation_id_conflict'),
      ('rejected', 'restore_busy'),
      ('rejected', 'directory_recovery_required'),
      ('rejected', 'restore_operation_capacity'),
      ('rejected', 'dependency_cleanup_required'),
    };
    final outcomes = switch (action) {
      'reload_scheduler' => {
        ...rejections,
        ('completed', 'scheduler_reloaded'),
        ('failed', 'scheduler_reload_failed'),
        ('rejected', 'scheduler_not_required'),
        ('rejected', 'scheduler_retry_confirmation_required'),
      },
      'install_dependencies' => {
        ...rejections,
        ('accepted', 'dependency_submitted'),
        ('failed', 'dependency_start_failed'),
        ('rejected', 'dependencies_not_requested'),
        ('rejected', 'dependency_retry_confirmation_required'),
        ('rejected', 'dependency_archive_unavailable'),
      },
      _ => const {
        ('accepted', 'dependency_cleanup_requested'),
        ('completed', 'dependency_resources_cleaned'),
        ('rejected', 'restore_not_found'),
        ('rejected', 'operation_id_conflict'),
        ('rejected', 'restore_busy'),
        ('rejected', 'dependency_busy'),
      },
    };
    final state = value['state'];
    final status = value['status'];
    final code = value['code'];
    if (!(state == 'unknown' && status == 'unknown' && code == 'interrupted' ||
        state == 'recorded' &&
            (outcomes.contains((status, code)) ||
                status == 'unknown' && code == 'legacy_result_unavailable'))) {
      throw const FormatException('原后续处理结论无效');
    }
    return PanelBackupFollowupReceipt._(
      requestId: requestId,
      action: action,
      state: state as String,
      status: status as String,
      restoreId: restoreId,
      operationId: operationId,
      code: code as String,
    );
  }

  String get resultLabel => switch (code) {
    'scheduler_reloaded' => '本次调度器已重新加载',
    'scheduler_reload_failed' => '本次调度器加载失败',
    'dependency_submitted' => '依赖安装请求已受理',
    'dependency_start_failed' => '依赖安装启动失败',
    'dependency_cleanup_requested' => '依赖清理请求已受理',
    'dependency_resources_cleaned' => '本次已清理依赖资源',
    _ => status == 'rejected' ? '原请求未执行' : '原请求结果仍未知',
  };

  String get detailLabel => switch (code) {
    'scheduler_reloaded' => '仅记录本次调度器调用结果',
    'scheduler_reload_failed' => '本次调度器调用返回失败',
    'dependency_submitted' => '安装是否完成及命令结果需单独核对',
    'dependency_start_failed' => '本次未能启动依赖安装作业',
    'dependency_cleanup_requested' => '资源是否已清理需单独核对；不代表安装成功',
    'dependency_resources_cleaned' => '清理结果不代表原依赖安装成功',
    'restore_not_found' => '原恢复记录不存在',
    'restore_not_committed' => '原恢复尚未提交目录',
    'restore_outcome_unknown' => '需先核对原恢复结果',
    'operation_id_conflict' => '目标后续操作身份已变化',
    'restore_busy' => '面板仍有恢复作业运行',
    'directory_recovery_required' => '需先处理未完成的目录现场',
    'restore_operation_capacity' => '后续操作记录容量已满',
    'dependency_cleanup_required' => '需先清理依赖资源',
    'scheduler_not_required' => '原恢复无需重新加载调度器',
    'scheduler_retry_confirmation_required' ||
    'dependency_retry_confirmation_required' => '需明确确认新的尝试',
    'dependencies_not_requested' => '原恢复未选择安装依赖',
    'dependency_archive_unavailable' => '原依赖归档不可用',
    'dependency_busy' => '原依赖作业仍在运行',
    'legacy_result_unavailable' => '原次执行缺少独立结果',
    _ => '原次执行中断，结果未确认',
  };
}
