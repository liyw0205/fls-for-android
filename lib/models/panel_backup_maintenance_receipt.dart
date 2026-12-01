class PanelBackupMaintenanceReceipt {
  const PanelBackupMaintenanceReceipt._({
    required this.requestId,
    required this.action,
    required this.state,
    required this.status,
    required this.restoreId,
    required this.operationId,
    required this.eventId,
    required this.code,
  });

  final String requestId;
  final String action;
  final String state;
  final String status;
  final String? restoreId;
  final String? operationId;
  final String? eventId;
  final String code;

  static const actions = {
    'cleanup_dependencies',
    'recover_directories',
    'finalize_directories',
    'acknowledge_archive',
  };

  static bool validTargets(
    String requestId,
    String action,
    String? restoreId,
    String? operationId,
    String? eventId,
  ) {
    final id = RegExp(r'^[a-f0-9]{32}$');
    bool target(String? value) =>
        value != null && id.hasMatch(value) && value != requestId;
    return id.hasMatch(requestId) &&
        actions.contains(action) &&
        (action == 'acknowledge_archive'
            ? restoreId == null && operationId == null && target(eventId)
            : target(restoreId) &&
                  eventId == null &&
                  (action == 'cleanup_dependencies'
                      ? target(operationId)
                      : operationId == null));
  }

  factory PanelBackupMaintenanceReceipt.fromJson(
    Object? value,
    String requestId,
  ) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'status',
      'restore_id',
      'operation_id',
      'event_id',
      'code',
    };
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        value['request_id'] != requestId ||
        value['kind'] != 'backup_maintenance' ||
        value['action'] is! String ||
        [
          value['restore_id'],
          value['operation_id'],
          value['event_id'],
        ].any((id) => id != null && id is! String)) {
      throw const FormatException('原现场维护回执身份无效');
    }
    final action = value['action'] as String;
    final restoreId = value['restore_id'] as String?;
    final operationId = value['operation_id'] as String?;
    final eventId = value['event_id'] as String?;
    if (!validTargets(requestId, action, restoreId, operationId, eventId)) {
      throw const FormatException('原现场维护目标身份无效');
    }
    final outcomes = switch (action) {
      'cleanup_dependencies' => const {
        ('accepted', 'dependency_maintenance_requested'),
        ('completed', 'dependency_evidence_finalized'),
        ('rejected', 'dependency_evidence_not_found'),
        ('rejected', 'dependency_evidence_changed'),
        ('rejected', 'dependency_cleanup_blocked'),
        ('rejected', 'restore_busy'),
      },
      'recover_directories' => const {
        ('completed', 'directories_rolled_back'),
        ('rejected', 'restore_still_active'),
        ('rejected', 'directory_evidence_not_found'),
        ('rejected', 'directory_evidence_changed'),
        ('rejected', 'restore_receipt_available'),
        ('rejected', 'directory_finalization_started'),
      },
      'finalize_directories' => const {
        ('completed', 'directory_evidence_finalized'),
        ('rejected', 'restore_still_active'),
        ('rejected', 'directory_evidence_not_found'),
        ('rejected', 'directory_evidence_changed'),
        ('rejected', 'directory_finalization_blocked'),
      },
      _ => const {
        ('completed', 'archive_maintenance_acknowledged'),
        ('rejected', 'archive_maintenance_changed'),
        ('rejected', 'archive_maintenance_required'),
      },
    };
    final state = value['state'];
    final status = value['status'];
    final code = value['code'];
    if (!(state == 'unknown' && status == 'unknown' && code == 'interrupted' ||
        state == 'recorded' &&
            (outcomes.contains((status, code)) ||
                status == 'unknown' && code == 'legacy_result_unavailable'))) {
      throw const FormatException('原现场维护结论无效');
    }
    return PanelBackupMaintenanceReceipt._(
      requestId: requestId,
      action: action,
      state: state as String,
      status: status as String,
      restoreId: restoreId,
      operationId: operationId,
      eventId: eventId,
      code: code as String,
    );
  }

  String get actionLabel => switch (action) {
    'cleanup_dependencies' => '清理依赖现场',
    'recover_directories' => '恢复目录现场',
    'finalize_directories' => '结束目录维护',
    _ => '确认归档维护',
  };

  String get resultLabel => switch (code) {
    'dependency_maintenance_requested' => '依赖清理请求已受理',
    'dependency_evidence_finalized' => '本次已完成依赖证据归档',
    'directories_rolled_back' => '本次已回滚目录替换',
    'directory_evidence_finalized' => '本次已完成目录证据归档',
    'archive_maintenance_acknowledged' => '本次已确认归档维护',
    _ => status == 'rejected' ? '原请求未执行' : '原请求结果仍未知',
  };

  String get detailLabel => switch (code) {
    'dependency_maintenance_requested' => '资源清理与归档进度需单独核对；原安装结果仍未知',
    'dependency_evidence_finalized' => '续办原始证据归档；原安装与恢复结果仍未知',
    'directories_rolled_back' => '目录副本保留，结束维护前仍限制写入',
    'directory_evidence_finalized' => '原始证据和副本保留；未执行依赖安装或调度器重载',
    'archive_maintenance_acknowledged' => '仅记录本次归档维护确认',
    'dependency_evidence_not_found' ||
    'directory_evidence_not_found' => '原现场不存在',
    'dependency_evidence_changed' ||
    'directory_evidence_changed' ||
    'archive_maintenance_changed' => '现场已变化，需重新查询并确认',
    'dependency_cleanup_blocked' => '原作业仍在运行或需通过原恢复记录处理',
    'restore_busy' || 'restore_still_active' => '面板仍有恢复作业运行',
    'restore_receipt_available' => '原恢复记录可读，请从原请求处理',
    'directory_finalization_started' => '现场已进入归档流程',
    'directory_finalization_blocked' => '尚不满足结束维护的条件',
    'archive_maintenance_required' => '恢复归档仍待维护',
    'legacy_result_unavailable' => '原次执行缺少独立结果',
    _ => '原次执行中断，结果未确认',
  };
}
