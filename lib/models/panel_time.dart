bool validTimeId(Object? value) =>
    value is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(value);

bool validTimeRevision(Object? value) =>
    value is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(value);

bool validTimeOffset(Object? value) =>
    value is int && value >= -23 && value <= 23;

bool validCustomTime(Object? value) {
  if (value is! String ||
      !RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$').hasMatch(value)) {
    return false;
  }
  final parsed = DateTime.tryParse('${value}Z');
  return parsed != null &&
      parsed.year >= 1 &&
      parsed.year <= 9999 &&
      parsed.toIso8601String().substring(0, 19) == value;
}

DateTime _timestamp(Object? value) {
  if (value is! String ||
      value.length > 64 ||
      !RegExp(
        r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}:\d{2})$',
      ).hasMatch(value)) {
    throw const FormatException('时间格式无效');
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null || !validCustomTime(value.substring(0, 19))) {
    throw const FormatException('时间格式无效');
  }
  return parsed;
}

class PanelTimeSnapshot {
  const PanelTimeSnapshot({
    required this.systemUtc,
    required this.panelTime,
    required this.timezoneOffsetHours,
    required this.panelTimeOffsetSeconds,
    required this.revision,
  });
  final String systemUtc, panelTime, revision;
  final int timezoneOffsetHours, panelTimeOffsetSeconds;

  factory PanelTimeSnapshot.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        value['ok'] != true ||
        !validTimeRevision(value['revision']) ||
        !validTimeOffset(value['timezone_offset_hours']) ||
        value['panel_time_offset_seconds'] is! int) {
      throw const FormatException('面板时间响应无效');
    }
    final system = _timestamp(value['system_utc']);
    final panel = _timestamp(value['panel_time']);
    final offset = value['timezone_offset_hours'] as int;
    final zone =
        '${offset < 0 ? '-' : '+'}${offset.abs().toString().padLeft(2, '0')}:00';
    if (!(value['system_utc'] as String).endsWith('+00:00') &&
            !(value['system_utc'] as String).endsWith('Z') ||
        !(value['panel_time'] as String).endsWith(zone) ||
        panel.difference(system).inMicroseconds !=
            (value['panel_time_offset_seconds'] as int) * 1000000) {
      throw const FormatException('面板时间与偏移不一致');
    }
    return PanelTimeSnapshot(
      systemUtc: value['system_utc'] as String,
      panelTime: value['panel_time'] as String,
      timezoneOffsetHours: offset,
      panelTimeOffsetSeconds: value['panel_time_offset_seconds'] as int,
      revision: value['revision'] as String,
    );
  }
}

String timeModeLabel(String mode) => switch (mode) {
  'beijing' => '北京时间',
  'utc_offset' => 'UTC 偏移',
  'custom' => '自定义时间',
  'reset' => '重置校准',
  'apply' => '应用当前调度',
  _ => throw ArgumentError('时间模式无效'),
};

class PanelTimeJob {
  const PanelTimeJob({
    required this.requestId,
    required this.mode,
    required this.inputRevision,
    required this.timezoneOffsetHours,
    required this.customTime,
    required this.status,
    required this.phase,
    required this.saved,
    required this.applyStatus,
    required this.savedRevision,
    required this.timezoneAfter,
    required this.offsetAfter,
    required this.ownerActive,
    required this.errorCode,
    required this.message,
    required this.createdAt,
    required this.updatedAt,
  });
  final String requestId, mode, inputRevision, customTime;
  final String status, phase, applyStatus, savedRevision, errorCode, message;
  final int timezoneOffsetHours,
      timezoneAfter,
      offsetAfter,
      createdAt,
      updatedAt;
  final bool? saved;
  final bool ownerActive;
  bool get active => ownerActive || status == 'accepted' || status == 'running';
  String get label => switch (status) {
    'accepted' => '已受理',
    'running' => switch (phase) {
      'sampling' => '正在获取网络时间',
      'saving' => '正在保存时间配置',
      'saved' => '时间配置已保存',
      _ => '正在应用调度',
    },
    'completed' => applyStatus == 'succeeded' ? '调度已应用' : '调度应用失败',
    'rejected' => '未执行时间修改',
    _ => '结果未知',
  };

  factory PanelTimeJob.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        !validTimeId(value['request_id']) ||
        !validTimeRevision(value['input_revision']) ||
        !const {
          'beijing',
          'utc_offset',
          'custom',
          'reset',
          'apply',
        }.contains(value['mode']) ||
        !validTimeOffset(value['timezone_offset_hours']) ||
        !validTimeOffset(value['timezone_after']) ||
        value['offset_after'] is! int ||
        value['custom_time'] is! String ||
        (value['mode'] == 'custom'
            ? !validCustomTime(value['custom_time'])
            : value['custom_time'] != '') ||
        !const {
          'accepted',
          'running',
          'completed',
          'rejected',
          'unknown',
        }.contains(value['status']) ||
        !const {
          'accepted',
          'sampling',
          'saving',
          'saved',
          'applying',
          'completed',
          'rejected',
          'unknown',
        }.contains(value['phase']) ||
        !(value['saved'] == null || value['saved'] is bool) ||
        !const {
          'not_started',
          'unknown',
          'succeeded',
          'failed',
        }.contains(value['apply_status']) ||
        !(value['saved_revision'] == '' ||
            validTimeRevision(value['saved_revision'])) ||
        value['owner_active'] is! bool ||
        value['error_code'] is! String ||
        (value['error_code'] as String).length > 64 ||
        value['message'] is! String ||
        (value['message'] as String).length > 256 ||
        value['created_at'] is! int ||
        value['updated_at'] is! int ||
        (value['created_at'] as int) < 0 ||
        (value['updated_at'] as int) < (value['created_at'] as int) ||
        (value['updated_at'] as int) > 253402300799) {
      throw const FormatException('时间作业响应无效');
    }
    final phase = value['phase'] as String;
    final status = value['status'] as String;
    final expected =
        const {
          'accepted': 'accepted',
          'completed': 'completed',
          'rejected': 'rejected',
          'unknown': 'unknown',
        }[phase] ??
        'running';
    if ((status != expected &&
            !(status == 'unknown' && value['owner_active'] == false)) ||
        (const {'accepted', 'sampling', 'rejected'}.contains(phase) &&
            value['saved'] != false) ||
        (phase == 'saving' && value['saved'] != null) ||
        (const {'saved', 'applying', 'completed'}.contains(phase) &&
            value['saved'] != true) ||
        (value['saved'] == true &&
            !validTimeRevision(value['saved_revision'])) ||
        (phase == 'completed' &&
            !const {'succeeded', 'failed'}.contains(value['apply_status'])) ||
        (const {'succeeded', 'failed'}.contains(value['apply_status']) &&
            phase != 'completed')) {
      throw const FormatException('时间保存与应用结果不一致');
    }
    return PanelTimeJob(
      requestId: value['request_id'] as String,
      mode: value['mode'] as String,
      inputRevision: value['input_revision'] as String,
      timezoneOffsetHours: value['timezone_offset_hours'] as int,
      customTime: value['custom_time'] as String,
      status: status,
      phase: phase,
      saved: value['saved'] as bool?,
      applyStatus: value['apply_status'] as String,
      savedRevision: value['saved_revision'] as String,
      timezoneAfter: value['timezone_after'] as int,
      offsetAfter: value['offset_after'] as int,
      ownerActive: value['owner_active'] as bool,
      errorCode: value['error_code'] as String,
      message: value['message'] as String,
      createdAt: value['created_at'] as int,
      updatedAt: value['updated_at'] as int,
    );
  }
}
