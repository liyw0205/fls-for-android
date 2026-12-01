class PanelScriptDebugReceipt {
  const PanelScriptDebugReceipt._({
    required this.requestId,
    required this.action,
    required this.state,
    required this.status,
    required this.debugId,
    required this.code,
  });

  final String requestId, action, state, status, debugId, code;

  factory PanelScriptDebugReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'status',
      'debug_id',
      'code',
    };
    bool validId(Object? id) =>
        id is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(id);
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !validId(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'script_debug' ||
        !const {'start', 'stop'}.contains(value['action']) ||
        !validId(value['debug_id']) ||
        (value['action'] == 'start') != (value['debug_id'] == requestId)) {
      throw const FormatException('原调试回执身份无效');
    }
    final action = value['action'],
        state = value['state'],
        status = value['status'],
        code = value['code'];
    final valid =
        state == 'unknown' && status == 'unknown' && code == 'interrupted' ||
        state == 'recorded' &&
            (status == 'unknown' &&
                    const {
                      'interrupted',
                      'operation_unavailable',
                      'legacy_request_exists',
                    }.contains(code) ||
                status == 'rejected' &&
                    const {
                      'invalid_request',
                      'not_found',
                      'busy',
                      'unsupported',
                    }.contains(code) ||
                action == 'start' &&
                    status == 'accepted' &&
                    code == 'start_accepted' ||
                action == 'stop' &&
                    (status == 'accepted' && code == 'stop_requested' ||
                        status == 'unchanged' &&
                            const {
                              'already_terminal',
                              'stop_already_requested',
                            }.contains(code)));
    if (!valid) throw const FormatException('原调试回执结论无效');
    return PanelScriptDebugReceipt._(
      requestId: requestId,
      action: action as String,
      state: state as String,
      status: status as String,
      debugId: value['debug_id'] as String,
      code: code as String,
    );
  }

  String get actionLabel => action == 'start' ? '启动调试' : '停止调试';
  String get resultLabel => switch (code) {
    'start_accepted' => '原启动请求已受理',
    'stop_requested' => '原停止意图已保存',
    'already_terminal' => '原请求未新增停止意图：作业当时已结束',
    'stop_already_requested' => '原请求未新增停止意图：当时已有停止请求',
    'invalid_request' || 'not_found' || 'busy' || 'unsupported' => '原调试请求已拒绝',
    _ => '原调试操作结果仍未知',
  };
  String get explanation =>
      action == 'start' ? '启动受理不代表脚本执行成功' : '停止意图保存不代表进程树已经退出';
}
