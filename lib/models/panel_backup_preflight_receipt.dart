class PanelBackupPreflightReceipt {
  const PanelBackupPreflightReceipt._({
    required this.requestId,
    required this.action,
    required this.state,
    required this.status,
    required this.preflightId,
    required this.code,
  });

  final String requestId;
  final String action;
  final String state;
  final String status;
  final String preflightId;
  final String code;

  factory PanelBackupPreflightReceipt.fromJson(
    Object? value,
    String requestId,
  ) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'status',
      'preflight_id',
      'code',
    };
    final validId = RegExp(r'^[a-f0-9]{32}$');
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !validId.hasMatch(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'backup_preflight' ||
        !const {'upload', 'cancel'}.contains(value['action']) ||
        value['preflight_id'] is! String ||
        !validId.hasMatch(value['preflight_id'] as String)) {
      throw const FormatException('原预检查回执身份无效');
    }
    final action = value['action'] as String;
    final target = value['preflight_id'] as String;
    if (action == 'upload' && target != requestId ||
        action == 'cancel' && target == requestId) {
      throw const FormatException('原预检查目标身份无效');
    }
    final state = value['state'];
    final status = value['status'];
    final code = value['code'];
    final outcomes = action == 'upload'
        ? const {
            ('accepted', 'preflight_submitted'),
            ('rejected', 'capacity'),
            ('rejected', 'busy'),
          }
        : const {
            ('accepted', 'cancel_requested'),
            ('rejected', 'not_found'),
            ('rejected', 'not_cancellable'),
          };
    if (!(state == 'unknown' && status == 'unknown' && code == 'interrupted' ||
        state == 'recorded' &&
            (outcomes.contains((status, code)) ||
                status == 'unknown' && code == 'legacy_result_unavailable'))) {
      throw const FormatException('原预检查结论无效');
    }
    return PanelBackupPreflightReceipt._(
      requestId: requestId,
      action: action,
      state: state as String,
      status: status as String,
      preflightId: target,
      code: code as String,
    );
  }

  String get resultLabel => switch ((action, status)) {
    ('upload', 'accepted') => '预检查上传已受理',
    ('cancel', 'accepted') => '预检查取消信号已发出',
    (_, 'rejected') => '原请求未执行',
    _ => '原请求结果仍未知',
  };
}
