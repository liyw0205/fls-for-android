class PanelOnlineTaskReceipt {
  const PanelOnlineTaskReceipt._({
    required this.requestId,
    required this.action,
    required this.state,
    required this.status,
    required this.operationRequestId,
    required this.refreshRequestId,
    required this.publication,
    required this.scheduler,
    required this.code,
  });

  static const actions = {
    'import_tasks',
    'import_confirm',
    'import_reload',
    'import_archive',
    'task_link',
    'refresh_task_link',
    'task_link_confirm',
    'task_link_archive',
  };

  static const _linkOutcomes = {
    ('synchronized', 'merged', 'not_applicable', 'tasks_synchronized'),
    ('unchanged', 'unchanged', 'not_applicable', 'task_source_already_present'),
    ('failed', 'not_merged', 'not_applicable', 'task_source_unavailable'),
  };
  static const _outcomes = {
    'import_tasks': {
      ('imported', 'published', 'applied', 'tasks_imported'),
      ('unchanged', 'unchanged', 'not_attempted', 'tasks_already_present'),
      ('scheduler_pending', 'published', 'failed', 'scheduler_reload_failed'),
    },
    'import_confirm': {
      ('confirmed', 'published', 'not_attempted', 'published'),
      ('confirmed', 'not_published', 'not_attempted', 'not_published'),
    },
    'import_reload': {
      ('applied', 'published', 'applied', 'scheduler_applied'),
      ('applied', 'unknown', 'applied', 'scheduler_applied'),
      ('scheduler_pending', 'published', 'failed', 'scheduler_reload_failed'),
      ('scheduler_pending', 'unknown', 'failed', 'scheduler_reload_failed'),
    },
    'import_archive': {
      ('archived', 'unknown', 'not_attempted', 'request_archived'),
    },
    'task_link': _linkOutcomes,
    'refresh_task_link': _linkOutcomes,
    'task_link_confirm': {
      ('confirmed', 'merged', 'not_applicable', 'merged'),
      ('confirmed', 'not_merged', 'not_applicable', 'not_merged'),
    },
    'task_link_archive': {
      ('archived', 'unknown', 'not_applicable', 'request_archived'),
    },
  };

  final String requestId, action, state, status, operationRequestId;
  final String? refreshRequestId;
  final String publication, scheduler, code;

  factory PanelOnlineTaskReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'status',
      'operation_request_id',
      'refresh_request_id',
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
        value['kind'] != 'online_script_task' ||
        !actions.contains(value['action']) ||
        !validId(value['operation_request_id'])) {
      throw const FormatException('原在线任务回执身份无效');
    }
    final action = value['action'] as String;
    final operation = value['operation_request_id'] as String;
    final refresh = value['refresh_request_id'];
    final linked = switch (action) {
      'import_tasks' ||
      'task_link' => operation == requestId && refresh == null,
      'refresh_task_link' =>
        validId(refresh) &&
            operation != requestId &&
            refresh != requestId &&
            refresh != operation,
      _ => operation != requestId && refresh == null,
    };
    if (!linked) throw const FormatException('原在线任务回执关联无效');
    final state = value['state'];
    final outcome = (
      value['status'],
      value['publication'],
      value['scheduler'],
      value['code'],
    );
    final valid =
        state == 'unknown' &&
            outcome == ('unknown', 'unknown', 'unknown', 'interrupted') ||
        state == 'recorded' &&
            (_outcomes[action]!.contains(outcome) ||
                outcome.$1 == 'unknown' &&
                    outcome.$2 == 'unknown' &&
                    outcome.$3 == 'unknown' &&
                    const {
                      'operation_unavailable',
                      'legacy_request_exists',
                    }.contains(outcome.$4) ||
                outcome.$1 == 'rejected' &&
                    outcome.$2 == 'not_attempted' &&
                    outcome.$3 == 'not_attempted' &&
                    const {
                      'invalid_request',
                      'not_found',
                      'conflict',
                    }.contains(outcome.$4));
    if (!valid) throw const FormatException('原在线任务回执结论无效');
    return PanelOnlineTaskReceipt._(
      requestId: requestId,
      action: action,
      state: state as String,
      status: outcome.$1 as String,
      operationRequestId: operation,
      refreshRequestId: refresh as String?,
      publication: outcome.$2 as String,
      scheduler: outcome.$3 as String,
      code: outcome.$4 as String,
    );
  }

  String get actionLabel => switch (action) {
    'import_tasks' => '导入面板任务',
    'import_confirm' => '核对任务发布',
    'import_reload' => '重载任务调度器',
    'import_archive' => '归档任务导入记录',
    'task_link' => '同步任务源',
    'refresh_task_link' => '重试刷新失败项的任务源同步',
    'task_link_confirm' => '核对任务源合并',
    _ => '归档任务源同步记录',
  };

  String get resultLabel => switch (code) {
    'tasks_imported' => '原操作已保存任务并应用调度器',
    'tasks_already_present' => '任务已存在，原操作未新增或重载',
    'scheduler_reload_failed' => '原调度器重载失败',
    'scheduler_applied' => '原调度器重载已完成',
    'published' => '原核对当时确认任务已发布',
    'not_published' => '原核对当时未确认任务发布',
    'tasks_synchronized' => '原任务源缓存合并已完成',
    'task_source_already_present' => '任务源已存在，原操作未改变缓存',
    'task_source_unavailable' => '原任务源同步失败，未合并缓存',
    'merged' => '原核对当时确认任务源已合并',
    'not_merged' => '原核对当时未确认任务源合并',
    'request_archived' => '原记录归档已完成',
    'invalid_request' || 'not_found' || 'conflict' => '原在线任务请求已拒绝',
    _ => '原在线任务操作结果仍未知',
  };

  String get publicationLabel => switch (publication) {
    'published' => '任务文件：原操作已确认发布',
    'not_published' => '任务文件：原核对未确认发布',
    'merged' => '任务源缓存：原操作已确认合并',
    'not_merged' => '任务源缓存：原操作未合并',
    'unchanged' => '原操作未改变任务或缓存',
    'not_attempted' => '原操作未尝试发布或合并',
    _ => '原任务发布或缓存合并结果未知',
  };

  String get schedulerLabel => switch (scheduler) {
    'applied' => '调度器：原操作已应用',
    'failed' => '调度器：原调用失败，可能存在部分变更',
    'not_attempted' => '调度器：原操作未尝试应用',
    'not_applicable' => '任务源同步不导入面板任务或应用调度器',
    _ => '原调度器应用结果未知',
  };

  String get explanation => action.endsWith('archive')
      ? '归档不撤销任务或缓存，也不修复调度器'
      : '此结果只对应原操作当时，不代表当前任务、缓存或调度状态';
}
