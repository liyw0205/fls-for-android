class PanelControlResult {
  const PanelControlResult({
    required this.requestId,
    required this.action,
    required this.instanceId,
    required this.bootId,
    required this.phase,
    required this.status,
    required this.dispatcherActive,
    required this.createdAt,
    required this.updatedAt,
    required this.errorCode,
    required this.message,
    this.observedBootId,
  });

  final String requestId, action, instanceId, bootId, phase, status;
  final bool dispatcherActive;
  final int createdAt, updatedAt;
  final String errorCode, message;
  final String? observedBootId;

  String get label => switch (status) {
    'accepted' => '已受理',
    'dispatched' => '已派发，等待核对',
    'restart_observed' => '已观察到面板新启动',
    'rejected' => '未获执行授权',
    _ => '结果未知',
  };

  factory PanelControlResult.fromJson(Object? value) {
    const phases = {
      'accepted',
      'ready',
      'dispatched',
      'armed',
      'start_requested',
      'start_returned',
      'owner_released',
      'rejected',
      'unknown',
    };
    if (value is! Map<String, dynamic> ||
        ![
          'request_id',
          'expected_instance_id',
          'expected_boot_id',
        ].every((key) => validControlId(value[key])) ||
        !const {'restart', 'stop'}.contains(value['action']) ||
        !phases.contains(value['phase']) ||
        !const {
          'accepted',
          'dispatched',
          'restart_observed',
          'rejected',
          'unknown',
        }.contains(value['status']) ||
        value['dispatcher_active'] is! bool ||
        value['created_at'] is! int ||
        value['updated_at'] is! int ||
        (value['created_at'] as int) < 0 ||
        (value['updated_at'] as int) < (value['created_at'] as int) ||
        (value['updated_at'] as int) > 253402300799 ||
        value['error_code'] is! String ||
        (value['error_code'] as String).length > 64 ||
        value['message'] is! String ||
        (value['message'] as String).length > 256) {
      throw const FormatException('面板控制回执格式无效');
    }
    final observed = value['observed_boot_id'];
    final status = value['status'] as String;
    final phase = value['phase'] as String;
    if ((status == 'restart_observed' &&
            (value['action'] != 'restart' ||
                phase != 'start_returned' ||
                !validControlId(observed) ||
                observed == value['expected_boot_id'])) ||
        (status != 'restart_observed' && observed != null) ||
        (status == 'rejected' && phase != 'rejected') ||
        (status == 'accepted' &&
            !const {'accepted', 'ready'}.contains(phase)) ||
        (status == 'dispatched' &&
            const {
              'accepted',
              'ready',
              'rejected',
              'unknown',
            }.contains(phase)) ||
        (value['action'] == 'stop' &&
            const {'start_requested', 'start_returned'}.contains(phase)) ||
        (value['action'] == 'restart' && phase == 'owner_released')) {
      throw const FormatException('面板控制状态与启动证据不一致');
    }
    return PanelControlResult(
      requestId: value['request_id'] as String,
      action: value['action'] as String,
      instanceId: value['expected_instance_id'] as String,
      bootId: value['expected_boot_id'] as String,
      phase: phase,
      status: status,
      dispatcherActive: value['dispatcher_active'] as bool,
      createdAt: value['created_at'] as int,
      updatedAt: value['updated_at'] as int,
      errorCode: value['error_code'] as String,
      message: value['message'] as String,
      observedBootId: observed as String?,
    );
  }
}

bool validControlId(Object? value) =>
    value is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(value);
