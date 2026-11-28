class PanelSourceCommit {
  const PanelSourceCommit({
    required this.sha,
    required this.date,
    required this.subject,
  });

  final String sha;
  final String date;
  final String subject;

  String get shortSha => sha.substring(0, 12);

  factory PanelSourceCommit.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        value['sha'] is! String ||
        !RegExp(
          r'^[a-f0-9]{40}([a-f0-9]{24})?$',
        ).hasMatch(value['sha'] as String)) {
      throw const FormatException('源码提交格式无效');
    }
    return PanelSourceCommit(
      sha: value['sha'] as String,
      date: _timestamp(value['date']),
      subject: _text(value['subject'], 256),
    );
  }
}

class PanelInstanceIdentity {
  const PanelInstanceIdentity({
    required this.status,
    this.instanceId,
    this.bootId,
    this.startedAt,
  });

  final String status;
  final String? instanceId;
  final String? bootId;
  final String? startedAt;

  bool get managed => status == 'managed';

  factory PanelInstanceIdentity.fromJson(Object? value) {
    if (value == null) {
      return const PanelInstanceIdentity(status: 'unsupported');
    }
    if (value is! Map<String, dynamic> ||
        value.length != 4 ||
        !const [
          'status',
          'instance_id',
          'boot_id',
          'started_at',
        ].every(value.containsKey) ||
        !const {
          'managed',
          'unmanaged',
          'unavailable',
        }.contains(value['status'])) {
      throw const FormatException('面板启动身份格式无效');
    }
    if (value['status'] != 'managed') {
      if (value['instance_id'] != null ||
          value['boot_id'] != null ||
          value['started_at'] != null) {
        throw const FormatException('不可核对的面板不能提供启动身份');
      }
      return PanelInstanceIdentity(status: value['status'] as String);
    }
    final id = RegExp(r'^[a-f0-9]{32}$');
    if (value['instance_id'] is! String ||
        !id.hasMatch(value['instance_id'] as String) ||
        value['boot_id'] is! String ||
        !id.hasMatch(value['boot_id'] as String)) {
      throw const FormatException('面板启动标识无效');
    }
    return PanelInstanceIdentity(
      status: 'managed',
      instanceId: value['instance_id'] as String,
      bootId: value['boot_id'] as String,
      startedAt: _timestamp(value['started_at']),
    );
  }
}

class PanelMaintenanceInfo {
  const PanelMaintenanceInfo({
    required this.workerId,
    required this.startedAt,
    required this.pythonVersion,
    required this.startupVersion,
    required this.startupVersionCode,
    required this.sourceStatus,
    required this.sourceMessage,
    required this.current,
    required this.commits,
    this.canRefreshSource = false,
    this.canUpdateSource = false,
    this.canControlPanel = false,
    this.canManageTime = false,
    this.instance = const PanelInstanceIdentity(status: 'unsupported'),
  });

  final String workerId;
  final String startedAt;
  final String pythonVersion;
  final String startupVersion;
  final int startupVersionCode;
  final String sourceStatus;
  final String sourceMessage;
  final PanelSourceCommit? current;
  final List<PanelSourceCommit> commits;
  final bool canRefreshSource;
  final bool canUpdateSource;
  final bool canControlPanel;
  final bool canManageTime;
  final PanelInstanceIdentity instance;

  factory PanelMaintenanceInfo.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        value['ok'] != true ||
        value['api_version'] != 1 ||
        value['runtime'] is! Map<String, dynamic> ||
        value['source'] is! Map<String, dynamic> ||
        value['capabilities'] is! Map<String, dynamic>) {
      throw const FormatException('服务端维护响应格式无效');
    }
    final runtime = value['runtime'] as Map<String, dynamic>;
    final source = value['source'] as Map<String, dynamic>;
    final capabilities = value['capabilities'] as Map<String, dynamic>;
    if (capabilities['source_info'] != true ||
        capabilities['source_history'] != true ||
        !const [
          'source_refresh',
          'source_update',
          'panel_control',
          'virtual_time',
        ].every((key) => capabilities[key] is bool) ||
        runtime['worker_id'] is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(runtime['worker_id'] as String) ||
        runtime['startup_version_code'] is! int ||
        (runtime['startup_version_code'] as int) < 0 ||
        (runtime['startup_version_code'] as int) >= 2147483648 ||
        !const {
          'ready',
          'git_missing',
          'not_repository',
          'unavailable',
          'changed',
        }.contains(source['status']) ||
        source['history_limit'] != 10 ||
        source['commits'] is! List ||
        (source['commits'] as List).length > 10) {
      throw const FormatException('服务端维护状态格式无效');
    }
    final version = _text(runtime['startup_version'], 64);
    final code = runtime['startup_version_code'] as int;
    if (version.isEmpty != (code == 0) ||
        (version.isNotEmpty &&
            !RegExp(r'^[A-Za-z0-9._+\-]+$').hasMatch(version))) {
      throw const FormatException('启动时版本格式无效');
    }
    final current = source['current'] == null
        ? null
        : PanelSourceCommit.fromJson(source['current']);
    final commits = (source['commits'] as List)
        .map(PanelSourceCommit.fromJson)
        .toList(growable: false);
    if ((source['status'] == 'ready') != (current != null) ||
        (source['status'] != 'ready' && commits.isNotEmpty) ||
        commits.map((item) => item.sha).toSet().length != commits.length) {
      throw const FormatException('源码信息状态不一致');
    }
    return PanelMaintenanceInfo(
      workerId: runtime['worker_id'] as String,
      startedAt: _timestamp(runtime['started_at']),
      pythonVersion: _text(runtime['python_version'], 64),
      startupVersion: version,
      startupVersionCode: code,
      sourceStatus: source['status'] as String,
      sourceMessage: _text(source['message'], 256),
      current: current,
      commits: List.unmodifiable(commits),
      canRefreshSource: capabilities['source_refresh'] as bool,
      canUpdateSource: capabilities['source_update'] as bool,
      canControlPanel: capabilities['panel_control'] as bool,
      canManageTime: capabilities['virtual_time'] as bool,
      instance: PanelInstanceIdentity.fromJson(value['instance']),
    );
  }
}

String _text(Object? value, int limit) {
  if (value is! String ||
      value.runes.length > limit ||
      value.codeUnits.any((unit) => unit < 32 || unit == 127)) {
    throw const FormatException('服务端维护文本格式无效');
  }
  return value;
}

String _timestamp(Object? value) {
  final text = _text(value, 40);
  if (DateTime.tryParse(text) == null ||
      !RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(text)) {
    throw const FormatException('服务端维护时间格式无效');
  }
  return text;
}
