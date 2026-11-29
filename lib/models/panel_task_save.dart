class PanelTaskSaveReceipt {
  const PanelTaskSaveReceipt({
    required this.requestId,
    required this.action,
    required this.taskId,
    required this.state,
    required this.saved,
    required this.reloadStatus,
    required this.code,
  });

  final String requestId;
  final String action;
  final String taskId;
  final String state;
  final bool? saved;
  final String reloadStatus;
  final String code;

  factory PanelTaskSaveReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'task_id',
      'state',
      'saved',
      'reload_status',
      'code',
    };
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        value['request_id'] != requestId ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(requestId) ||
        value['kind'] != 'task_save' ||
        !{'create', 'edit'}.contains(value['action']) ||
        value['task_id'] is! String ||
        (value['task_id'] as String).isEmpty ||
        (value['task_id'] as String).length > 200 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(value['task_id'] as String) ||
        value['action'] == 'create' && value['task_id'] != requestId) {
      throw const FormatException('原任务保存回执身份无效');
    }
    final state = value['state'];
    final saved = value['saved'];
    final reload = value['reload_status'];
    final code = value['code'];
    final valid =
        state == 'unknown' &&
            (saved == null || saved == true) &&
            reload == 'unknown' &&
            code == 'interrupted' ||
        state == 'recorded' &&
            saved == true &&
            (reload == 'succeeded' && code == 'saved' ||
                reload == 'failed' && code == 'reload_failed') ||
        state == 'recorded' &&
            saved == false &&
            reload == 'not_attempted' &&
            {'conflict', 'missing', 'invalid'}.contains(code);
    if (!valid) throw const FormatException('原任务保存结论无效');
    return PanelTaskSaveReceipt(
      requestId: requestId,
      action: value['action'] as String,
      taskId: value['task_id'] as String,
      state: state as String,
      saved: saved as bool?,
      reloadStatus: reload as String,
      code: code as String,
    );
  }
}
