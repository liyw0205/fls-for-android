class PanelScriptFileReceipt {
  const PanelScriptFileReceipt({
    required this.requestId,
    required this.action,
    required this.state,
    required this.saved,
    required this.changed,
    required this.code,
  });

  final String requestId;
  final String action;
  final String state;
  final bool? saved;
  final bool? changed;
  final String code;

  static const rejections = {
    'invalid_body',
    'invalid_content',
    'invalid_revision',
    'invalid_path',
    'file_too_large',
    'target_exists',
    'parent_not_found',
    'recovery_required',
    'revision_conflict',
    'not_file',
    'not_found',
    'references_ack_required',
    'script_busy_or_recovery_required',
    'too_many_references',
    'not_utf8_text',
  };

  factory PanelScriptFileReceipt.fromJson(Object? value, String requestId) {
    const success = {
      'create_file': 'created',
      'create_directory': 'created',
      'edit': 'saved',
      'delete': 'deleted',
    };
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'saved',
      'changed',
      'code',
    };
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'script_file' ||
        !success.containsKey(value['action'])) {
      throw const FormatException('原文件操作回执身份无效');
    }
    final state = value['state'];
    final saved = value['saved'];
    final changed = value['changed'];
    final code = value['code'];
    final valid =
        state == 'unknown' &&
            saved == null &&
            changed == null &&
            code == 'interrupted' ||
        state == 'recorded' &&
            saved == true &&
            changed is bool &&
            (changed || value['action'] == 'edit') &&
            code == success[value['action']] ||
        state == 'recorded' &&
            saved == false &&
            changed == false &&
            rejections.contains(code);
    if (!valid) throw const FormatException('原文件操作结论无效');
    return PanelScriptFileReceipt(
      requestId: requestId,
      action: value['action'] as String,
      state: state as String,
      saved: saved as bool?,
      changed: changed as bool?,
      code: code as String,
    );
  }

  String get actionLabel => switch (action) {
    'create_file' => '原请求新建文件',
    'create_directory' => '原请求新建目录',
    'edit' => '原请求编辑文件',
    _ => '原请求删除文件',
  };

  String get resultLabel => saved == true
      ? changed == false
            ? '原操作已完成，内容未变化'
            : '原操作已完成'
      : saved == false
      ? '原操作未写入'
      : '原操作结果仍未知';
}
