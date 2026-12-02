class PanelOnlineInstallReceipt {
  const PanelOnlineInstallReceipt._({
    required this.requestId,
    required this.action,
    required this.state,
    required this.status,
    required this.installId,
    required this.childInstallId,
    required this.stop,
    required this.publication,
    required this.scheduler,
    required this.code,
  });

  static const actions = {
    'install',
    'install_stop',
    'install_retry',
    'install_start_retry',
    'install_task_confirm',
    'install_task_retry',
    'install_reload',
  };
  static const _outcomes = {
    'install': {
      ('accepted', 'not_applicable', 'unknown', 'unknown', 'install_accepted'),
    },
    'install_stop': {
      (
        'requested',
        'persisted',
        'not_applicable',
        'not_applicable',
        'stop_requested',
      ),
      (
        'unchanged',
        'already_requested',
        'not_applicable',
        'not_applicable',
        'stop_already_requested',
      ),
    },
    'install_retry': {
      ('accepted', 'not_applicable', 'unknown', 'unknown', 'retry_accepted'),
      (
        'unchanged',
        'not_applicable',
        'unknown',
        'unknown',
        'retry_already_exists',
      ),
    },
    'install_start_retry': {
      (
        'accepted',
        'not_applicable',
        'unknown',
        'unknown',
        'start_retry_accepted',
      ),
    },
    'install_task_confirm': {
      (
        'confirmed',
        'not_applicable',
        'published',
        'not_attempted',
        'published',
      ),
      (
        'confirmed',
        'not_applicable',
        'not_published',
        'not_attempted',
        'not_published',
      ),
    },
    'install_task_retry': {
      ('imported', 'not_applicable', 'published', 'applied', 'tasks_imported'),
      (
        'unchanged',
        'not_applicable',
        'unchanged',
        'not_attempted',
        'tasks_already_present',
      ),
      (
        'scheduler_pending',
        'not_applicable',
        'published',
        'failed',
        'scheduler_reload_failed',
      ),
      (
        'unknown',
        'not_applicable',
        'published',
        'unknown',
        'operation_unavailable',
      ),
    },
    'install_reload': {
      (
        'applied',
        'not_applicable',
        'published',
        'applied',
        'scheduler_applied',
      ),
      ('applied', 'not_applicable', 'unknown', 'applied', 'scheduler_applied'),
      (
        'scheduler_pending',
        'not_applicable',
        'published',
        'failed',
        'scheduler_reload_failed',
      ),
      (
        'scheduler_pending',
        'not_applicable',
        'unknown',
        'failed',
        'scheduler_reload_failed',
      ),
    },
  };

  final String requestId, action, state, status, installId;
  final String? childInstallId;
  final String stop, publication, scheduler, code;

  factory PanelOnlineInstallReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'status',
      'install_id',
      'child_install_id',
      'stop',
      'publication',
      'scheduler',
      'code',
    };
    bool validId(Object? id) =>
        id is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(id);
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !validId(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'online_script_install' ||
        !actions.contains(value['action']) ||
        !validId(value['install_id'])) {
      throw const FormatException('原安装回执身份无效');
    }
    final action = value['action'] as String;
    final installId = value['install_id'] as String;
    if ((action == 'install') != (installId == requestId)) {
      throw const FormatException('原安装回执关联无效');
    }
    final state = value['state'];
    final outcome = (
      value['status'],
      value['stop'],
      value['publication'],
      value['scheduler'],
      value['code'],
    );
    final known = _outcomes[action]!.contains(outcome);
    final valid =
        state == 'unknown' &&
            outcome ==
                ('unknown', 'unknown', 'unknown', 'unknown', 'interrupted') ||
        state == 'recorded' &&
            (known ||
                outcome.$1 == 'unknown' &&
                    outcome.$2 == 'unknown' &&
                    outcome.$3 == 'unknown' &&
                    outcome.$4 == 'unknown' &&
                    const {
                      'operation_unavailable',
                      'legacy_request_exists',
                    }.contains(outcome.$5) ||
                outcome.$1 == 'rejected' &&
                    outcome.$2 == 'not_attempted' &&
                    outcome.$3 == 'not_attempted' &&
                    outcome.$4 == 'not_attempted' &&
                    const {
                      'invalid_request',
                      'not_found',
                      'conflict',
                      'overwrite_confirmation_required',
                    }.contains(outcome.$5));
    final child = value['child_install_id'];
    final hasChild = action == 'install_retry' && state == 'recorded' && known;
    if (!valid ||
        (hasChild
            ? !validId(child) || child == requestId || child == installId
            : child != null)) {
      throw const FormatException('原安装回执结论无效');
    }
    return PanelOnlineInstallReceipt._(
      requestId: requestId,
      action: action,
      state: state as String,
      status: outcome.$1 as String,
      installId: installId,
      childInstallId: child as String?,
      stop: outcome.$2 as String,
      publication: outcome.$3 as String,
      scheduler: outcome.$4 as String,
      code: outcome.$5 as String,
    );
  }

  String get currentInstallId => childInstallId ?? installId;
  String get actionLabel => switch (action) {
    'install' => '安装或更新脚本',
    'install_stop' => '请求停止安装',
    'install_retry' => '新建安装重试',
    'install_start_retry' => '恢复原安装启动',
    'install_task_confirm' => '核对安装任务发布',
    'install_task_retry' => '恢复安装任务导入',
    _ => '重载安装任务调度器',
  };
  String get resultLabel => switch (code) {
    'install_accepted' => '原安装请求已受理',
    'retry_accepted' => '原重试已受理新安装',
    'retry_already_exists' => '原安装已有关联重试，本次未新建',
    'start_retry_accepted' => '原安装的启动恢复已受理',
    'stop_requested' => '原停止请求已保存',
    'stop_already_requested' => '原安装已请求停止，本次未新增',
    'published' => '原核对当时确认任务已发布',
    'not_published' => '原核对当时未确认任务发布',
    'tasks_imported' => '原操作已保存任务并应用调度器',
    'tasks_already_present' => '任务已存在，原操作未新增或重载',
    'scheduler_reload_failed' => '原调度器重载失败',
    'scheduler_applied' => '原调度器重载已完成',
    'overwrite_confirmation_required' => '原请求需要确认覆盖，尚未执行',
    'invalid_request' || 'not_found' || 'conflict' => '原安装操作请求已拒绝',
    _ => '原安装操作结果仍未知',
  };
  String get stopLabel => switch (stop) {
    'persisted' => '停止请求已落盘，进程退出尚未确认',
    'already_requested' => '此前已请求停止，进程退出尚未确认',
    'not_applicable' => '本操作不请求停止安装',
    'not_attempted' => '原操作未尝试停止安装',
    _ => '原停止请求保存结果未知',
  };
  String get publicationLabel => switch (publication) {
    'published' => '任务文件：原操作已确认发布',
    'not_published' => '任务文件：原核对未确认发布',
    'unchanged' => '任务文件：原操作未改变',
    'not_applicable' => '本操作不发布任务',
    'not_attempted' => '原操作未尝试发布任务',
    _ => '原任务发布结果未知',
  };
  String get schedulerLabel => switch (scheduler) {
    'applied' => '调度器：原操作已应用',
    'failed' => '调度器：原调用失败，可能存在部分变更',
    'not_applicable' => '本操作不应用调度器',
    'not_attempted' => '调度器：原操作未尝试应用',
    _ => '原调度器应用结果未知',
  };
  String get explanation => '受理不表示安装完成，停止请求不表示进程已退出；此结果只对应原操作当时';
}
