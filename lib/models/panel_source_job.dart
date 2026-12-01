bool validSourceHash(Object? value) =>
    value is String && RegExp(r'^[a-f0-9]{40}([a-f0-9]{24})?$').hasMatch(value);

bool validSourceRequestId(Object? value) =>
    value is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(value);

const _stages = {
  'accepted',
  'checking',
  'fetching',
  'refreshed',
  'switching',
  'verified',
  'succeeded',
  'rejected',
  'unknown',
};

int _seconds(Object? value) {
  if (value is! int || value < 0 || value > 253402300799) {
    throw const FormatException('源码作业时间无效');
  }
  return value;
}

String _text(Object? value, int limit) {
  if (value is! String ||
      value.length > limit ||
      value.codeUnits.any((unit) => unit < 32 || unit == 127)) {
    throw const FormatException('源码作业文本无效');
  }
  return value;
}

class PanelSourceEvent {
  const PanelSourceEvent(this.stage, this.at);
  final String stage;
  final int at;

  factory PanelSourceEvent.fromJson(Object? value) {
    if (value is! Map<String, dynamic> || !_stages.contains(value['stage'])) {
      throw const FormatException('源码作业阶段无效');
    }
    return PanelSourceEvent(value['stage'] as String, _seconds(value['at']));
  }

  String get label => switch (stage) {
    'accepted' => '请求已保存',
    'checking' => '检查当前源码',
    'fetching' => '刷新远程源码',
    'refreshed' => '远程记录已刷新',
    'switching' => '切换源码',
    'verified' => '源码已核验',
    'succeeded' => '操作完成',
    'rejected' => '操作已拒绝',
    _ => '结果未知',
  };
}

class PanelSourceJob {
  const PanelSourceJob({
    required this.requestId,
    required this.action,
    required this.expectedHead,
    required this.target,
    required this.after,
    required this.status,
    required this.errorCode,
    required this.message,
    required this.createdAt,
    required this.updatedAt,
    required this.ownerActive,
    required this.resourcesActive,
    required this.events,
    this.checkpointStatus,
    this.checkpointErrorCode,
  });

  final String requestId,
      action,
      expectedHead,
      target,
      after,
      status,
      errorCode,
      message;
  final int createdAt, updatedAt;
  final bool ownerActive, resourcesActive;
  final List<PanelSourceEvent> events;
  final String? checkpointStatus, checkpointErrorCode;

  bool get active =>
      ownerActive ||
      resourcesActive ||
      status == 'accepted' ||
      status == 'running';
  String get label => switch (status) {
    'accepted' => '已受理',
    'running' => '执行中',
    'succeeded' => '已完成',
    'rejected' => '已拒绝',
    _ => '结果未知',
  };

  factory PanelSourceJob.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        !validSourceRequestId(value['request_id']) ||
        !const {'refresh', 'update'}.contains(value['action']) ||
        !validSourceHash(value['expected_head']) ||
        (value['action'] == 'update'
            ? !validSourceHash(value['target'])
            : value['target'] != '') ||
        !const {
          'accepted',
          'running',
          'succeeded',
          'rejected',
          'unknown',
        }.contains(value['status']) ||
        value['runtime_applied'] != false ||
        value['owner_active'] is! bool ||
        value['resources_active'] is! bool ||
        value['events'] is! List ||
        (value['events'] as List).isEmpty ||
        (value['events'] as List).length > 32) {
      throw const FormatException('源码作业响应无效');
    }
    final status = value['status'] as String;
    final after = _text(value['after'], 64);
    final error = _text(value['error_code'], 64);
    final created = _seconds(value['created_at']);
    final updated = _seconds(value['updated_at']);
    final events = (value['events'] as List)
        .map(PanelSourceEvent.fromJson)
        .toList(growable: false);
    final stages = events.map((event) => event.stage).toList();
    final expected = value['action'] == 'refresh'
        ? ['accepted', 'fetching', 'refreshed']
        : [
            'accepted',
            'checking',
            'fetching',
            'checking',
            'switching',
            'verified',
          ];
    final terminal = const {
      'succeeded',
      'rejected',
      'unknown',
    }.contains(stages.last);
    final prefix = terminal ? stages.sublist(0, stages.length - 1) : stages;
    if (updated < created ||
        events.first.at != created ||
        events.last.at != updated ||
        events.any((event) => event.at < created || event.at > updated) ||
        List.generate(
          events.length - 1,
          (i) => i,
        ).any((i) => events[i].at > events[i + 1].at) ||
        prefix.isEmpty ||
        prefix.length > expected.length ||
        List.generate(
          prefix.length,
          (i) => i,
        ).any((i) => prefix[i] != expected[i]) ||
        (terminal && stages.last != status) ||
        (status == 'succeeded' &&
            (!terminal ||
                prefix.length != expected.length ||
                after !=
                    (value['action'] == 'update'
                        ? value['target']
                        : value['expected_head']))) ||
        (status != 'succeeded' && after.isNotEmpty) ||
        (error.isNotEmpty != const {'rejected', 'unknown'}.contains(status)) ||
        (error.isNotEmpty && !RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(error)) ||
        (const {'accepted', 'running'}.contains(status) &&
            value['owner_active'] != true) ||
        (status == 'accepted' && stages.length != 1) ||
        (status == 'running' && stages.length < 2) ||
        (status == 'rejected' && !terminal)) {
      throw const FormatException('源码作业结果与阶段不一致');
    }
    String? checkpointStatus, checkpointErrorCode;
    if (value.containsKey('checkpoint')) {
      final checkpoint = value['checkpoint'];
      if (checkpoint is! Map<String, dynamic> ||
          checkpoint.length != 3 ||
          checkpoint['version'] is! int ||
          checkpoint['version'] != 1) {
        throw const FormatException('源码作业持久阶段无效');
      }
      final recordedStatus = terminal
          ? stages.last
          : stages.length == 1
          ? 'accepted'
          : 'running';
      if (checkpoint['status'] != recordedStatus ||
          checkpoint['error_code'] != (terminal ? error : '')) {
        throw const FormatException('源码作业持久阶段与记录不一致');
      }
      checkpointStatus = recordedStatus;
      checkpointErrorCode = checkpoint['error_code'] as String;
      final interrupted =
          const {'accepted', 'running'}.contains(recordedStatus) &&
          value['owner_active'] == false;
      if (status != (interrupted ? 'unknown' : recordedStatus) ||
          error != (interrupted ? 'source_interrupted' : checkpointErrorCode)) {
        throw const FormatException('源码作业持久阶段与当前观察不一致');
      }
    }
    return PanelSourceJob(
      requestId: value['request_id'] as String,
      action: value['action'] as String,
      expectedHead: value['expected_head'] as String,
      target: value['target'] as String,
      after: after,
      status: status,
      errorCode: error,
      message: _text(value['message'], 256),
      createdAt: created,
      updatedAt: updated,
      ownerActive: value['owner_active'] as bool,
      resourcesActive: value['resources_active'] as bool,
      events: List.unmodifiable(events),
      checkpointStatus: checkpointStatus,
      checkpointErrorCode: checkpointErrorCode,
    );
  }
}

class PanelSourceHistory {
  const PanelSourceHistory(this.items, this.total, this.offset, this.hasMore);
  final List<PanelSourceJob> items;
  final int total, offset;
  final bool hasMore;

  factory PanelSourceHistory.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('源码作业历史无效');
    }
    final total = value['total'],
        limit = value['limit'],
        offset = value['offset'];
    if (value['ok'] != true ||
        value['items'] is! List ||
        total is! int ||
        total < 0 ||
        total > 1000 ||
        limit is! int ||
        limit < 1 ||
        limit > 100 ||
        offset is! int ||
        offset < 0 ||
        offset > 1000 ||
        (value['items'] as List).length != (total - offset).clamp(0, limit) ||
        value['has_more'] != (offset + limit < total)) {
      throw const FormatException('源码作业历史无效');
    }
    final items = (value['items'] as List)
        .map(PanelSourceJob.fromJson)
        .toList(growable: false);
    if (items.map((item) => item.requestId).toSet().length != items.length) {
      throw const FormatException('源码作业历史包含重复记录');
    }
    return PanelSourceHistory(
      List.unmodifiable(items),
      total,
      offset,
      value['has_more'] as bool,
    );
  }
}
