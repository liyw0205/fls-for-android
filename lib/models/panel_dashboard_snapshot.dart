class PanelDashboardSnapshot {
  const PanelDashboardSnapshot({
    required this.currentTime,
    required this.timezone,
    required this.panelUptime,
    required this.systemCpuPercent,
    required this.panelCpuCurrent,
    required this.panelCpuPeak,
    required this.schedulerStatus,
    required this.schedulerStatusLabel,
    required this.schedulerTaskCount,
    required this.scheduledCount,
    required this.schedulerError,
    required this.jobs,
    this.resources,
    this.incidents,
  });

  final String currentTime;
  final String timezone;
  final String panelUptime;
  final String systemCpuPercent;
  final String panelCpuCurrent;
  final String panelCpuPeak;
  final String schedulerStatus;
  final String schedulerStatusLabel;
  final int schedulerTaskCount;
  final int scheduledCount;
  final String schedulerError;
  final List<PanelSchedulerJob> jobs;
  final PanelDashboardResources? resources;
  final List<PanelDashboardIncident>? incidents;

  factory PanelDashboardSnapshot.fromPayloads({
    required Map<String, dynamic> runtime,
    required Map<String, dynamic> scheduler,
    required List<Object?> jobs,
  }) {
    if (runtime['ok'] != true || scheduler['ok'] != true) {
      throw const FormatException('仪表盘状态格式无效');
    }
    final extended = runtime['dashboard_version'] == 1;
    final history = runtime['abnormal_history'];
    if (extended && (history is! List || history.length > 8)) {
      throw const FormatException('概览异常历史格式无效');
    }
    return PanelDashboardSnapshot(
      currentTime: _asText(runtime['current_time']),
      timezone: _asText(runtime['timezone']),
      panelUptime: _asText(runtime['panel_uptime']),
      systemCpuPercent: _asText(runtime['system_cpu_percent']),
      panelCpuCurrent: _asText(runtime['panel_cpu_current']),
      panelCpuPeak: _asText(runtime['panel_cpu_peak']),
      schedulerStatus: _asText(scheduler['status'], fallback: 'unknown'),
      schedulerStatusLabel: _asText(
        scheduler['status_label'],
        fallback: '结果未知',
      ),
      schedulerTaskCount: _asInt(scheduler['task_count']),
      scheduledCount: _asInt(scheduler['scheduled_count']),
      schedulerError: _asText(scheduler['error']),
      jobs: jobs.map(PanelSchedulerJob.fromJson).toList(growable: false),
      resources: extended
          ? PanelDashboardResources.fromJson(runtime['resources'])
          : null,
      incidents: extended
          ? (history as List)
                .map(PanelDashboardIncident.fromJson)
                .toList(growable: false)
          : null,
    );
  }

  static String _asText(Object? value, {String fallback = '-'}) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  static int _asInt(Object? value) => switch (value) {
    int number => number < 0 ? 0 : number,
    num number => number < 0 ? 0 : number.toInt(),
    String text => (int.tryParse(text) ?? 0).clamp(0, 1 << 31),
    _ => 0,
  };
}

class PanelByteUsage {
  const PanelByteUsage({
    required this.totalBytes,
    required this.usedBytes,
    required this.remainingBytes,
  });

  final int totalBytes;
  final int usedBytes;
  final int remainingBytes;
  double get fraction => usedBytes / totalBytes;

  static PanelByteUsage? parse(Object? value, {required String remainingKey}) {
    if (value is! Map<String, dynamic>) return null;
    final total = value['total_bytes'];
    final used = value['used_bytes'];
    final remaining = value[remainingKey];
    if (total is! int ||
        total <= 0 ||
        used is! int ||
        used < 0 ||
        remaining is! int ||
        remaining < 0 ||
        used + remaining > total ||
        (remainingKey == 'available_bytes' && used + remaining != total)) {
      return null;
    }
    return PanelByteUsage(
      totalBytes: total,
      usedBytes: used,
      remainingBytes: remaining,
    );
  }
}

class PanelDashboardResources {
  const PanelDashboardResources({
    required this.ram,
    required this.disk,
    required this.processRssBytes,
    required this.loadAverage,
    required this.cpuPeakPeriod,
  });

  final PanelByteUsage? ram;
  final PanelByteUsage? disk;
  final int? processRssBytes;
  final String loadAverage;
  final String cpuPeakPeriod;

  factory PanelDashboardResources.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('概览资源格式无效');
    }
    final rss = value['process_rss_bytes'];
    return PanelDashboardResources(
      ram: PanelByteUsage.parse(value['ram'], remainingKey: 'available_bytes'),
      disk: PanelByteUsage.parse(value['disk'], remainingKey: 'free_bytes'),
      processRssBytes: rss is int && rss > 0 ? rss : null,
      loadAverage: PanelDashboardSnapshot._asText(value['load_average']),
      cpuPeakPeriod: PanelDashboardSnapshot._asText(value['cpu_peak_period']),
    );
  }
}

class PanelDashboardIncident {
  const PanelDashboardIncident({
    required this.id,
    required this.taskId,
    required this.taskName,
    required this.status,
    required this.startAt,
    required this.endAt,
    required this.durationSeconds,
    required this.returnCode,
    required this.retryAttempt,
    required this.maxRetries,
  });

  final String id;
  final String taskId;
  final String taskName;
  final String status;
  final String startAt;
  final String endAt;
  final int durationSeconds;
  final int? returnCode;
  final int retryAttempt;
  final int maxRetries;

  String get statusLabel => switch (status) {
    'failed' => '运行失败',
    'timeout' => '运行超时',
    'start_failed' => '启动失败',
    _ => '结果未知',
  };

  factory PanelDashboardIncident.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        value['id'] is! String ||
        (value['id'] as String).trim().isEmpty ||
        !const {
          'failed',
          'timeout',
          'start_failed',
          'unknown',
        }.contains(value['status'])) {
      throw const FormatException('概览异常记录格式无效');
    }
    final code = value['return_code'];
    return PanelDashboardIncident(
      id: value['id'] as String,
      taskId: value['task_id'] is String ? value['task_id'] as String : '',
      taskName: PanelDashboardSnapshot._asText(
        value['task_name'],
        fallback: '未命名任务',
      ),
      status: value['status'] as String,
      startAt: PanelDashboardSnapshot._asText(value['start_at']),
      endAt: PanelDashboardSnapshot._asText(value['end_at']),
      durationSeconds: PanelDashboardSnapshot._asInt(value['duration_seconds']),
      returnCode: code is int ? code : null,
      retryAttempt: PanelDashboardSnapshot._asInt(value['retry_attempt']),
      maxRetries: PanelDashboardSnapshot._asInt(value['max_retries']),
    );
  }
}

class PanelSchedulerJob {
  const PanelSchedulerJob({
    required this.id,
    required this.nextRunTime,
    required this.trigger,
  });

  final String id;
  final String nextRunTime;
  final String trigger;

  factory PanelSchedulerJob.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('调度任务格式无效');
    }
    final id = value['id']?.toString().trim() ?? '';
    if (id.isEmpty) throw const FormatException('调度任务缺少 ID');
    return PanelSchedulerJob(
      id: id,
      nextRunTime: value['next_run_time']?.toString() ?? '',
      trigger: value['trigger']?.toString() ?? '',
    );
  }
}
