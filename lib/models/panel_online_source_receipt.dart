class PanelOnlineSourceReceipt {
  const PanelOnlineSourceReceipt._({
    required this.requestId,
    required this.action,
    required this.state,
    required this.status,
    required this.refreshRequestId,
    required this.originalRequestId,
    required this.code,
  });

  static const actions = {
    'source_save',
    'refresh',
    'refresh_retry',
    'refresh_confirm',
    'refresh_recover',
  };

  final String requestId, action, state, status, code;
  final String? refreshRequestId, originalRequestId;

  factory PanelOnlineSourceReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'status',
      'refresh_request_id',
      'original_request_id',
      'code',
    };
    bool validId(Object? id) =>
        id is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(id);
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !validId(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'online_script_source' ||
        !actions.contains(value['action'])) {
      throw const FormatException('原源管理回执身份无效');
    }
    final action = value['action'] as String;
    final refresh = value['refresh_request_id'],
        original = value['original_request_id'];
    final linked = switch (action) {
      'source_save' => refresh == null && original == null,
      'refresh' => refresh == requestId && original == null,
      'refresh_retry' =>
        refresh == requestId && validId(original) && original != requestId,
      _ => validId(refresh) && refresh != requestId && original == refresh,
    };
    if (!linked) throw const FormatException('原源管理回执关联无效');
    final state = value['state'],
        status = value['status'],
        code = value['code'];
    final valid =
        state == 'unknown' && status == 'unknown' && code == 'interrupted' ||
        state == 'recorded' &&
            (status == 'unknown' &&
                    const {
                      'operation_unavailable',
                      'legacy_request_exists',
                    }.contains(code) ||
                status == 'rejected' &&
                    const {
                      'invalid_request',
                      'not_found',
                      'conflict',
                    }.contains(code) ||
                action == 'source_save' &&
                    status == 'saved' &&
                    code == 'source_saved' ||
                action == 'refresh' &&
                    status == 'accepted' &&
                    code == 'refresh_accepted' ||
                action == 'refresh_retry' &&
                    status == 'accepted' &&
                    code == 'retry_accepted' ||
                action == 'refresh_confirm' &&
                    status == 'confirmed' &&
                    const {'published', 'not_published'}.contains(code) ||
                action == 'refresh_recover' &&
                    status == 'repaired' &&
                    code == 'receipt_recovered');
    if (!valid) throw const FormatException('原源管理回执结论无效');
    return PanelOnlineSourceReceipt._(
      requestId: requestId,
      action: action,
      state: state as String,
      status: status as String,
      refreshRequestId: refresh as String?,
      originalRequestId: original as String?,
      code: code as String,
    );
  }

  String get actionLabel => switch (action) {
    'source_save' => '保存脚本源 JSON',
    'refresh' => '同步脚本源',
    'refresh_retry' => '重试脚本源同步',
    'refresh_confirm' => '核对脚本源发布结果',
    _ => '修复脚本源刷新回执',
  };

  String get resultLabel => switch (code) {
    'source_saved' => '原脚本源保存已确认',
    'refresh_accepted' => '原刷新请求已受理',
    'retry_accepted' => '原刷新重试已受理',
    'published' => '原核对当时确认缓存已发布',
    'not_published' => '原核对当时未确认缓存发布',
    'receipt_recovered' => '原刷新回执修复已完成',
    'invalid_request' || 'not_found' || 'conflict' => '原源管理请求已拒绝',
    _ => '原源管理操作结果仍未知',
  };

  String get explanation => switch (action) {
    'source_save' => '此结果不代表服务器当前缓存内容',
    'refresh' || 'refresh_retry' => '刷新受理不代表缓存发布或任务源同步成功',
    'refresh_confirm' => '此结论只对应原核对当时的缓存状态',
    _ => '回执修复不代表原刷新发布或任务源同步成功',
  };
}
