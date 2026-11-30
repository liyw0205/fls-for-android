class PanelEnvironmentReceipt {
  const PanelEnvironmentReceipt({
    required this.requestId,
    required this.action,
    required this.state,
    required this.status,
    required this.installId,
    required this.code,
    required this.returnCode,
  });

  static const actions = {
    'install',
    'uninstall',
    'runtime',
    'cancel',
    'retry',
    'confirm_stopped',
  };
  final String requestId;
  final String action;
  final String state;
  final String status;
  final String? installId;
  final String code;
  final int? returnCode;

  factory PanelEnvironmentReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'status',
      'install_id',
      'code',
      'returncode',
    };
    final id = RegExp(r'^[a-f0-9]{32}$');
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !id.hasMatch(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'environment' ||
        !actions.contains(value['action']) ||
        value['install_id'] != null &&
            (value['install_id'] is! String ||
                !id.hasMatch(value['install_id'] as String))) {
      throw const FormatException('原运行环境回执身份无效');
    }
    final action = value['action'],
        state = value['state'],
        status = value['status'],
        code = value['code'],
        rc = value['returncode'];
    final valid =
        state == 'unknown' &&
            status == 'unknown' &&
            code == 'interrupted' &&
            rc == null ||
        state == 'recorded' &&
            (rc == null &&
                    (status == 'unknown' &&
                            const {
                              'interrupted',
                              'supervisor_failed',
                              'receipt_persistence_failed',
                              'stop_unconfirmed',
                            }.contains(code) ||
                        status == 'rejected' &&
                            const {
                              'invalid_request',
                              'not_found',
                              'busy',
                              'not_cancellable',
                              'confirmation_required',
                              'unsupported',
                              'launch_failed',
                            }.contains(code)) ||
                value['install_id'] != null &&
                    (const {
                              'install',
                              'uninstall',
                              'runtime',
                              'retry',
                            }.contains(action) &&
                            rc is int &&
                            rc >= -2147483648 &&
                            rc < 4294967296 &&
                            (status == 'succeeded' &&
                                    code == 'exit_zero' &&
                                    rc == 0 ||
                                status == 'failed' &&
                                    code == 'exit_nonzero' &&
                                    rc != 0) ||
                        rc == null &&
                            (action == 'cancel' &&
                                    status == 'accepted' &&
                                    code == 'cancel_requested' ||
                                action == 'confirm_stopped' &&
                                    status == 'confirmed' &&
                                    code == 'stop_acknowledged')));
    if (!valid) throw const FormatException('原运行环境结论无效');
    return PanelEnvironmentReceipt(
      requestId: requestId,
      action: action as String,
      state: state as String,
      status: status as String,
      installId: value['install_id'] as String?,
      code: code as String,
      returnCode: rc as int?,
    );
  }

  String get actionLabel => switch (action) {
    'install' => '原依赖安装请求',
    'uninstall' => '原依赖卸载请求',
    'runtime' => '原运行器安装请求',
    'cancel' => '原取消请求',
    'retry' => '原重试请求',
    _ => '原进程停止确认',
  };

  String get resultLabel => switch (status) {
    'succeeded' => '原安装或卸载进程已成功退出',
    'failed' => '原安装或卸载进程以非零状态退出，可能已修改部分环境',
    'accepted' => '原取消请求已受理，进程是否停止需另行核对',
    'confirmed' => '已保存原次停止确认，不代表安装成功',
    'rejected' => '原请求未启动操作',
    _ => '原操作结果仍未知',
  };
}
