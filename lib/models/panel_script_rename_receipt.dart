class PanelScriptRenameReceipt {
  const PanelScriptRenameReceipt({
    required this.requestId,
    required this.operationId,
    required this.action,
    required this.state,
    required this.saved,
    required this.reloadStatus,
    required this.code,
  });

  final String requestId;
  final String operationId;
  final String action;
  final String state;
  final bool? saved;
  final String reloadStatus;
  final String code;

  static const success = {
    'rename': 'renamed',
    'resume': 'resumed',
    'rollback': 'rolled_back',
    'reload': 'reloaded',
  };
  static const rejections = {
    'invalid_body',
    'invalid_references',
    'invalid_action',
    'not_found',
    'rename_conflict',
    'operation_conflict',
    'rename_revision_conflict',
    'operation_finished',
    'reload_unavailable',
  };

  factory PanelScriptRenameReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'operation_id',
      'action',
      'state',
      'saved',
      'reload_status',
      'code',
    };
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'script_rename' ||
        value['operation_id'] is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(value['operation_id'] as String) ||
        !success.containsKey(value['action']) ||
        value['action'] == 'rename' && value['operation_id'] != requestId) {
      throw const FormatException('原改名回执身份无效');
    }
    final state = value['state'];
    final saved = value['saved'];
    final reload = value['reload_status'];
    final code = value['code'];
    final valid =
        state == 'unknown' &&
            saved == null &&
            reload == 'unknown' &&
            code == 'interrupted' ||
        state == 'recorded' &&
            saved == true &&
            (reload == 'succeeded' && code == success[value['action']] ||
                reload == 'failed' && code == 'reload_failed') ||
        state == 'recorded' &&
            saved == false &&
            reload == 'not_attempted' &&
            rejections.contains(code);
    if (!valid) throw const FormatException('原改名结论无效');
    return PanelScriptRenameReceipt(
      requestId: requestId,
      operationId: value['operation_id'] as String,
      action: value['action'] as String,
      state: state as String,
      saved: saved as bool?,
      reloadStatus: reload as String,
      code: code as String,
    );
  }

  String get actionLabel => switch (action) {
    'rename' => '原请求改名',
    'resume' => '原请求继续改名',
    'rollback' => '原请求回滚改名',
    _ => '原请求重载调度器',
  };

  String get resultLabel => saved == true
      ? action == 'reload'
            ? '原次重载检查点已保存'
            : '原次文件和任务引用已保存'
      : saved == false
      ? '原请求未执行写入'
      : '原请求结果仍未知';

  String get reloadLabel => switch (reloadStatus) {
    'succeeded' => '原次调度器重载已完成',
    'failed' => '原次调度器重载失败',
    'not_attempted' => '原次未尝试重载调度器',
    _ => '原次调度器重载结果未知',
  };
}
