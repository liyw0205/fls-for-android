import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class PanelActionRecord {
  PanelActionRecord({
    required String panelId,
    required this.installationId,
    required this.kind,
    required this.requestId,
    required this.createdAt,
  }) : panelId = canonicalPanelId(panelId) {
    if (!validId(installationId) ||
        !validId(requestId) ||
        !kinds.contains(kind)) {
      throw const FormatException('操作记录身份无效');
    }
  }

  static const kinds = {
    'task',
    'task_config',
    'task_save',
    'script_file',
    'script_rename',
    'script_directory_delete',
    'script_transfer',
    'script_debug',
    'online_script_source',
    'online_script_task',
    'online_script_install',
    'environment',
    'log_cleanup',
    'backup',
    'backup_preflight',
    'backup_restore',
    'backup_followup',
    'backup_maintenance',
    'source_job',
    'panel_control',
    'panel_time',
    'global_env',
    'config_save',
    'config_apply',
    'proxy_config',
    'proxy_check',
    'notify_config',
    'notify_delivery',
    'collection_save',
    'collection_delete',
  };
  static bool validId(String value) =>
      RegExp(r'^[a-f0-9]{32}$').hasMatch(value);

  static String canonicalPanelId(String value) {
    final uri = Uri.tryParse(value.trim());
    if (value.length > 4096 ||
        uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('操作记录面板地址无效');
    }
    final normalized = uri.normalizePath();
    return normalized
        .replace(path: normalized.path.replaceFirst(RegExp(r'/+$'), ''))
        .toString();
  }

  final String panelId;
  final String installationId;
  final String kind;
  final String requestId;
  final DateTime createdAt;

  bool sameRequest(PanelActionRecord other) =>
      panelId == other.panelId &&
      installationId == other.installationId &&
      kind == other.kind &&
      requestId == other.requestId;

  Map<String, Object> toJson() => {
    'panel_id': panelId,
    'installation_id': installationId,
    'kind': kind,
    'request_id': requestId,
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  factory PanelActionRecord.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        value.length != 5 ||
        !const {
          'panel_id',
          'installation_id',
          'kind',
          'request_id',
          'created_at',
        }.containsAll(value.keys) ||
        value.values.any((item) => item is! String)) {
      throw const FormatException('手机操作记录损坏，原记录已保留');
    }
    final time = DateTime.tryParse(value['created_at'] as String);
    if (time == null || !time.isUtc) {
      throw const FormatException('手机操作记录时间无效');
    }
    return PanelActionRecord(
      panelId: value['panel_id'] as String,
      installationId: value['installation_id'] as String,
      kind: value['kind'] as String,
      requestId: value['request_id'] as String,
      createdAt: time,
    );
  }
}

abstract interface class PanelActionStore {
  Future<List<PanelActionRecord>> load(String panelId);
  Future<bool> add(PanelActionRecord record);
  Future<void> remove(PanelActionRecord record);
}

class SharedPanelActionStore implements PanelActionStore {
  const SharedPanelActionStore();

  static const storageKey = 'panel_action_recovery_v1';
  static const _maxBytes = 256 * 1024;
  static Future<void>? _tail;

  static Future<T> _serial<T>(Future<T> Function() operation) {
    final previous = _tail;
    final completion = Completer<void>();
    final barrier = completion.future;
    _tail = barrier;

    Future<T> run() async {
      try {
        if (previous != null) await previous;
        return await operation();
      } finally {
        // Do not retain a completed future from a previous caller's async zone.
        if (identical(_tail, barrier)) _tail = null;
        completion.complete();
      }
    }

    return run();
  }

  Future<List<PanelActionRecord>> _read(SharedPreferences prefs) async {
    await prefs.reload();
    final raw = prefs.getString(storageKey);
    if (raw == null) return [];
    if (utf8.encode(raw).length > _maxBytes) {
      throw const FormatException('手机操作记录超过容量限制');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> ||
        decoded.length != 2 ||
        decoded['version'] is! int ||
        decoded['version'] != 1 ||
        decoded['records'] is! List ||
        (decoded['records'] as List).length > 500) {
      throw const FormatException('手机操作记录损坏，原记录已保留');
    }
    final records = (decoded['records'] as List)
        .map(PanelActionRecord.fromJson)
        .toList();
    final keys = <String>{};
    for (final record in records) {
      final key = jsonEncode([
        record.panelId,
        record.installationId,
        record.kind,
        record.requestId,
      ]);
      if (!keys.add(key)) throw const FormatException('手机操作记录重复');
    }
    return records;
  }

  Future<void> _write(
    SharedPreferences prefs,
    List<PanelActionRecord> records,
  ) async {
    final raw = jsonEncode({
      'version': 1,
      'records': records.map((record) => record.toJson()).toList(),
    });
    if (records.length > 500 || utf8.encode(raw).length > _maxBytes) {
      throw const FormatException('手机操作记录已满，请先核对并移除旧记录');
    }
    if (!await prefs.setString(storageKey, raw)) {
      throw StateError('手机操作记录未保存');
    }
  }

  @override
  Future<List<PanelActionRecord>> load(String panelId) => _serial(() async {
    final key = PanelActionRecord.canonicalPanelId(panelId);
    final records = await _read(await SharedPreferences.getInstance());
    return records.where((record) => record.panelId == key).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  });

  @override
  Future<bool> add(PanelActionRecord record) => _serial(() async {
    final prefs = await SharedPreferences.getInstance();
    final records = await _read(prefs);
    if (records.any((old) => old.sameRequest(record))) return false;
    await _write(prefs, [...records, record]);
    return true;
  });

  @override
  Future<void> remove(PanelActionRecord record) => _serial(() async {
    final prefs = await SharedPreferences.getInstance();
    final records = await _read(prefs);
    await _write(
      prefs,
      records.where((old) => !old.sameRequest(record)).toList(),
    );
  });
}
