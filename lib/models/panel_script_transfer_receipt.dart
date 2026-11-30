class PanelScriptTransferReceipt {
  const PanelScriptTransferReceipt({
    required this.requestId,
    required this.transport,
    required this.action,
    required this.state,
    required this.status,
    required this.jobId,
    required this.code,
  });

  final String requestId;
  final String transport;
  final String action;
  final String state;
  final String status;
  final String? jobId;
  final String code;

  factory PanelScriptTransferReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'transport',
      'action',
      'state',
      'status',
      'job_id',
      'code',
    };
    const failures = {
      'file': {'download_failed', 'too_large', 'target_exists', 'path_changed'},
      'repo': {'clone_failed', 'target_exists', 'path_changed'},
      'import': {'import_failed', 'too_large', 'target_exists'},
    };
    final id = RegExp(r'^[a-f0-9]{32}$');
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !id.hasMatch(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'script_transfer' ||
        !failures.containsKey(value['transport']) ||
        !{'start', 'cancel'}.contains(value['action']) ||
        value['job_id'] != null &&
            (value['job_id'] is! String ||
                !id.hasMatch(value['job_id'] as String))) {
      throw const FormatException('原拉取或导入回执身份无效');
    }
    final state = value['state'],
        status = value['status'],
        code = value['code'];
    final valid =
        state == 'unknown' && status == 'unknown' && code == 'interrupted' ||
        state == 'recorded' &&
            (status == 'unknown' &&
                    {
                      'interrupted',
                      'job_persistence_failed',
                      'cleanup_failed',
                      'publish_unknown',
                    }.contains(code) ||
                status == 'rejected' &&
                    {
                      'invalid_request',
                      'target_exists',
                      'not_found',
                      'not_cancellable',
                      'busy',
                      'worker_start_failed',
                    }.contains(code) ||
                value['job_id'] != null &&
                    (value['action'] == 'cancel' &&
                            status == 'accepted' &&
                            code == 'cancel_requested' ||
                        value['action'] == 'start' &&
                            (status == 'completed' && code == 'published' ||
                                status == 'cancelled' && code == 'cancelled' ||
                                status == 'failed' &&
                                    failures[value['transport']]!.contains(
                                      code,
                                    ))));
    if (!valid) throw const FormatException('原拉取或导入结论无效');
    return PanelScriptTransferReceipt(
      requestId: requestId,
      transport: value['transport'] as String,
      action: value['action'] as String,
      state: state as String,
      status: status as String,
      jobId: value['job_id'] as String?,
      code: code as String,
    );
  }

  String get actionLabel =>
      '${switch (transport) {
        'file' => '文件拉取',
        'repo' => 'Git 拉取',
        _ => '上传导入',
      }} · ${action == 'cancel' ? '原取消请求' : '原开始请求'}';

  String get resultLabel => switch (status) {
    'completed' => '原操作已完成',
    'cancelled' => '原作业已确认取消',
    'accepted' => '原取消请求已受理，作业停止状态需另行核对',
    'rejected' => '原请求未启动操作',
    'failed' => '原操作失败，未发布目标',
    _ => '原操作结果仍未知',
  };
}
