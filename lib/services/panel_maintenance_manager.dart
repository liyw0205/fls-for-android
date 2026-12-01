import 'dart:math';

import '../models/panel_maintenance.dart';
import '../models/panel_source_job.dart';
import 'panel_api_client.dart';
import 'panel_control_manager.dart';
import 'panel_time_manager.dart';

class PanelSourceOperation {
  PanelSourceOperation._(
    this.requestId,
    this.action,
    this.expectedHead,
    this.target,
  );
  final String requestId, action, expectedHead, target;
  bool _submitted = false;
  bool _attempted = false;
  int _generation = 0;
  PanelSourceJob? _result;
  PanelSourceJob? get result => _result;
  bool get submitted => _submitted;
}

class PanelSourceRecovery {
  PanelSourceRecovery(this.panelId);
  final String panelId;
  late final controls = PanelControlRecovery(panelId);
  late final time = PanelTimeRecovery(panelId);
  final Map<String, PanelSourceOperation> _operations = {};
  List<PanelSourceOperation> get operations =>
      List.unmodifiable(_operations.values.toList().reversed);
}

class PanelMaintenanceManager {
  PanelMaintenanceManager(this._api, {PanelSourceRecovery? recovery})
    : recovery = recovery ?? PanelSourceRecovery(_api.panelId) {
    if (this.recovery.panelId != _api.panelId) {
      throw ArgumentError('源码作业不属于当前面板');
    }
  }

  final PanelApiClient _api;
  final PanelSourceRecovery recovery;
  late final control = PanelControlManager(_api, recovery: recovery.controls);
  late final time = PanelTimeManager(_api, recovery: recovery.time);
  PanelMaintenanceInfo? _info;
  int _infoGeneration = 0;
  static const _jobs = '/api/about/native/source-jobs';

  Future<PanelMaintenanceInfo> fetchInfo() async {
    const path = '/api/about/native/info';
    final generation = ++_infoGeneration;
    _info = null;
    try {
      final info = PanelMaintenanceInfo.fromJson(await _api.getJson(path));
      if (generation == _infoGeneration) _info = info;
      return info;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  PanelSourceOperation prepare({String? target}) {
    final info = _info;
    if (info == null ||
        info.current == null ||
        (target == null ? !info.canRefreshSource : !info.canUpdateSource) ||
        (target != null &&
            (!validSourceHash(target) ||
                !info.commits.any((commit) => commit.sha == target)))) {
      throw StateError('请先读取源码信息并选择支持的提交');
    }
    if (recovery._operations.length >= 64) throw StateError('当前会话维护记录已满');
    if (recovery.operations.any(
      (operation) =>
          operation.submitted &&
          (operation.result == null || operation.result!.active),
    )) {
      throw StateError('请先查询原源码作业');
    }
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    final operation = PanelSourceOperation._(
      id,
      target == null ? 'refresh' : 'update',
      info.current!.sha,
      target ?? '',
    );
    recovery._operations[id] = operation;
    return operation;
  }

  Future<PanelSourceJob> submit(
    PanelSourceOperation operation, {
    void Function()? beforeDispatch,
  }) async {
    if (!identical(recovery._operations[operation.requestId], operation) ||
        operation._attempted) {
      throw StateError('请查询原源码请求，不能重复提交');
    }
    final guard = _api.captureMutationDispatch();
    void check() {
      guard();
      beforeDispatch?.call();
    }

    check();
    operation._attempted = true;
    _infoGeneration++;
    _info = null;
    final generation = ++operation._generation;
    try {
      final payload = await _api.postJson(
        _jobs,
        {
          'request_id': operation.requestId,
          'action': operation.action,
          'expected_head': operation.expectedHead,
          if (operation.action == 'update') ...{
            'target': operation.target,
            'confirm': true,
          },
        },
        beforeSend: check,
        beforeAcceptResponse: check,
        onDispatch: () => operation._submitted = true,
      );
      return _accept(payload, operation.requestId, generation: generation);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: _jobs);
    }
  }

  PanelSourceJob _accept(Object? payload, String requestId, {int? generation}) {
    if (payload is! Map<String, dynamic> || payload['ok'] != true) {
      throw const FormatException('源码作业响应无效');
    }
    final job = PanelSourceJob.fromJson(payload['job']);
    if (job.requestId != requestId) throw const FormatException('源码作业请求标识不匹配');
    final operation = recovery._operations[requestId];
    if (operation != null) {
      if (job.action != operation.action ||
          job.expectedHead != operation.expectedHead ||
          job.target != operation.target) {
        throw const FormatException('源码作业与原请求内容不匹配');
      }
      if (generation == null || generation == operation._generation) {
        operation._result = job;
      }
    }
    return job;
  }

  Future<PanelSourceJob> query(String requestId) async {
    if (!validSourceRequestId(requestId)) throw ArgumentError('原请求标识无效');
    final operation = recovery._operations[requestId];
    final generation = operation == null ? null : ++operation._generation;
    final path = '$_jobs/$requestId';
    try {
      return _accept(
        await _api.getJson(path),
        requestId,
        generation: generation,
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelSourceHistory> history({int offset = 0}) async {
    if (offset < 0 || offset > 1000) throw ArgumentError('历史页无效');
    final path = '$_jobs?limit=25&offset=$offset';
    try {
      final history = PanelSourceHistory.fromJson(await _api.getJson(path));
      if (history.offset != offset) throw const FormatException('源码历史页不匹配');
      return history;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<List<PanelSourceEvent>> log(String requestId) async {
    if (!validSourceRequestId(requestId)) throw ArgumentError('原请求标识无效');
    final path = '$_jobs/$requestId/log';
    try {
      final value = await _api.getJson(path);
      if (value is! Map<String, dynamic> ||
          value['ok'] != true ||
          value['request_id'] != requestId ||
          !const {
            'accepted',
            'running',
            'succeeded',
            'rejected',
            'unknown',
          }.contains(value['status']) ||
          value['events'] is! List ||
          (value['events'] as List).isEmpty ||
          (value['events'] as List).length > 32) {
        throw const FormatException('源码日志无效');
      }
      return List.unmodifiable(
        (value['events'] as List).map(PanelSourceEvent.fromJson),
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }
}
