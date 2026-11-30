class PanelBackupReceipt {
  const PanelBackupReceipt._({
    required this.requestId,
    required this.action,
    required this.state,
    required this.status,
    required this.jobId,
    required this.code,
  });

  final String requestId;
  final String action;
  final String state;
  final String status;
  final String? jobId;
  final String code;

  factory PanelBackupReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'status',
      'job_id',
      'code',
    };
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'backup' ||
        !const {'create', 'delete', 'cancel'}.contains(value['action'])) {
      throw const FormatException('原备份回执身份无效');
    }
    final action = value['action'] as String;
    final jobId = value['job_id'];
    if (action == 'create' && jobId != requestId ||
        action == 'delete' && jobId != null ||
        action == 'cancel' &&
            (jobId is! String ||
                !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(jobId) ||
                jobId == requestId)) {
      throw const FormatException('原备份作业身份无效');
    }
    final state = value['state'];
    final status = value['status'];
    final code = value['code'];
    final outcomes = switch (action) {
      'create' => const {
        ('accepted', 'backup_submitted'),
        ('rejected', 'busy'),
      },
      'delete' => const {
        ('completed', 'deleted'),
        ('failed', 'not_deleted'),
        ('rejected', 'not_found'),
        ('rejected', 'stale_file'),
      },
      _ => const {
        ('accepted', 'cancel_requested'),
        ('rejected', 'not_found'),
        ('rejected', 'not_cancellable'),
      },
    };
    if (!(state == 'unknown' && status == 'unknown' && code == 'interrupted' ||
        state == 'recorded' &&
            (outcomes.contains((status, code)) ||
                status == 'unknown' && code == 'legacy_result_unavailable'))) {
      throw const FormatException('原备份结论无效');
    }
    return PanelBackupReceipt._(
      requestId: requestId,
      action: action,
      state: state as String,
      status: status as String,
      jobId: jobId as String?,
      code: code as String,
    );
  }

  String get resultLabel => switch ((action, status)) {
    ('create', 'accepted') => '备份请求已受理',
    ('cancel', 'accepted') => '取消信号已发出',
    ('delete', 'completed') => '原次备份删除已完成',
    (_, 'rejected') => '原请求未执行',
    ('delete', 'failed') => '原次删除未成功',
    _ => '原请求结果仍未知',
  };
}
