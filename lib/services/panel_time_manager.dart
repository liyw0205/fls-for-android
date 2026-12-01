import 'dart:math';

import '../models/panel_maintenance.dart';
import '../models/panel_time.dart';
import 'panel_api_client.dart';

class PanelTimeOperation {
  PanelTimeOperation._(
    this.requestId,
    this.mode,
    this.revision,
    this.offset,
    this.customTime,
  );
  final String requestId, mode, revision, customTime;
  final int offset;
  bool _attempted = false;
  bool _submitted = false;
  int _generation = 0;
  PanelTimeJob? _result;
  bool get submitted => _submitted;
  PanelTimeJob? get result => _result;
}

class PanelTimeRecovery {
  PanelTimeRecovery(this.panelId);
  final String panelId;
  final Map<String, PanelTimeOperation> _operations = {};
  List<PanelTimeOperation> get operations =>
      List.unmodifiable(_operations.values.toList().reversed);
}

class PanelTimePage {
  const PanelTimePage(this.items, this.offset, this.total, this.hasMore);
  final List<PanelTimeJob> items;
  final int offset, total;
  final bool hasMore;
}

class PanelTimeManager {
  PanelTimeManager(this._api, {PanelTimeRecovery? recovery})
    : recovery = recovery ?? PanelTimeRecovery(_api.panelId) {
    if (this.recovery.panelId != _api.panelId) {
      throw ArgumentError('时间请求不属于当前面板');
    }
  }
  final PanelApiClient _api;
  final PanelTimeRecovery recovery;
  String get panelId => _api.panelId;
  static const _base = '/api/about/native';
  PanelTimeSnapshot? _snapshot;
  bool _supported = false;
  int _epoch = 0, _readGeneration = 0;

  void invalidate() {
    _epoch++;
    _readGeneration++;
    _snapshot = null;
    _supported = false;
    for (final operation in recovery._operations.values) {
      operation._generation++;
    }
  }

  Future<PanelTimeSnapshot?> fetchCurrent() async {
    final generation = ++_readGeneration;
    final epoch = _epoch;
    _snapshot = null;
    _supported = false;
    try {
      final info = PanelMaintenanceInfo.fromJson(
        await _api.getJson('$_base/info'),
      );
      if (generation != _readGeneration || epoch != _epoch) return null;
      if (!info.canManageTime) return null;
      final snapshot = PanelTimeSnapshot.fromJson(
        await _api.getJson('$_base/time'),
      );
      if (generation == _readGeneration && epoch == _epoch) {
        _supported = true;
        _snapshot = snapshot;
      }
      return snapshot;
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }

  PanelTimeOperation prepare(
    String mode, {
    int offset = 0,
    String customTime = '',
  }) {
    final snapshot = _snapshot;
    if (!_supported || snapshot == null) throw StateError('请先读取当前面板时间');
    if (!const {
          'beijing',
          'utc_offset',
          'custom',
          'reset',
          'apply',
        }.contains(mode) ||
        !validTimeOffset(offset) ||
        (mode == 'custom'
            ? !validCustomTime(customTime)
            : customTime.isNotEmpty)) {
      throw ArgumentError('时间设置无效');
    }
    if (recovery._operations.length >= 64) throw StateError('当前会话时间记录已满');
    if (recovery.operations.any(
      (operation) =>
          operation.submitted &&
          (operation.result == null || operation.result!.active),
    )) {
      throw StateError('请先查询原时间请求');
    }
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    final operation = PanelTimeOperation._(
      id,
      mode,
      snapshot.revision,
      mode == 'beijing'
          ? 8
          : const {'utc_offset', 'custom'}.contains(mode)
          ? offset
          : 0,
      customTime,
    );
    recovery._operations[id] = operation;
    return operation;
  }

  Future<PanelTimeJob> submit(
    PanelTimeOperation operation, {
    void Function()? beforeDispatch,
  }) async {
    if (!identical(recovery._operations[operation.requestId], operation) ||
        operation._attempted) {
      throw StateError('请查询原时间请求，不能重复提交');
    }
    final guard = _api.captureMutationDispatch();
    var epoch = _epoch;
    void check() {
      guard();
      if (epoch != _epoch) {
        throw const PanelApiException('时间操作状态已变化，请查询原时间记录');
      }
      beforeDispatch?.call();
    }

    check();
    if (!_supported || _snapshot?.revision != operation.revision) {
      throw StateError('时间配置已失效，请重新读取并确认');
    }
    operation._attempted = true;
    invalidate();
    final generation = ++operation._generation;
    epoch = _epoch;
    final payload = await _api.postJson(
      '$_base/time-requests',
      {
        'request_id': operation.requestId,
        'mode': operation.mode,
        'expected_revision': operation.revision,
        'confirm': true,
        if (const {'utc_offset', 'custom'}.contains(operation.mode))
          'timezone_offset_hours': operation.offset,
        if (operation.mode == 'custom') 'custom_time': operation.customTime,
      },
      beforeSend: check,
      beforeAcceptResponse: check,
      onDispatch: () => operation._submitted = true,
    );
    return _accept(payload, operation.requestId, generation, epoch);
  }

  Future<PanelTimeJob> query(String id) async {
    if (!validTimeId(id)) throw ArgumentError('时间请求标识无效');
    final operation = recovery._operations[id];
    if (operation == null && recovery._operations.length >= 64) {
      throw StateError('当前会话时间记录已满');
    }
    final generation = operation == null ? null : ++operation._generation;
    final epoch = _epoch;
    return _accept(
      await _api.getJson('$_base/time-requests/$id'),
      id,
      generation,
      epoch,
    );
  }

  PanelTimeJob _accept(Object? payload, String id, int? generation, int epoch) {
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('时间请求响应无效');
      }
      final job = PanelTimeJob.fromJson(payload['job']);
      if (job.requestId != id) throw const FormatException('时间请求标识不匹配');
      final operation = recovery._operations[id];
      if (operation != null) {
        if (job.mode != operation.mode ||
            job.inputRevision != operation.revision ||
            job.timezoneOffsetHours != operation.offset ||
            job.customTime != operation.customTime) {
          throw const FormatException('时间回执与原请求内容不匹配');
        }
        if (epoch == _epoch && generation == operation._generation) {
          operation._result = job;
        }
      } else if (epoch == _epoch && recovery._operations.length < 64) {
        recovery._operations[id] =
            PanelTimeOperation._(
                id,
                job.mode,
                job.inputRevision,
                job.timezoneOffsetHours,
                job.customTime,
              )
              .._attempted = true
              .._submitted = true
              .._result = job;
      }
      return job;
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }

  Future<PanelTimePage> history({int offset = 0}) async {
    if (offset < 0 || offset > 1000) throw ArgumentError('时间记录页码无效');
    const limit = 25;
    final payload = await _api.getJson(
      '$_base/time-requests?limit=$limit&offset=$offset',
    );
    try {
      if (payload is! Map<String, dynamic> ||
          payload['ok'] != true ||
          payload['items'] is! List ||
          (payload['items'] as List).length > limit ||
          payload['offset'] != offset ||
          payload['limit'] != limit ||
          payload['total'] is! int ||
          (payload['total'] as int) < 0 ||
          (payload['total'] as int) > 1000 ||
          payload['has_more'] is! bool) {
        throw const FormatException('时间历史响应无效');
      }
      final items = (payload['items'] as List)
          .map(PanelTimeJob.fromJson)
          .toList();
      final total = payload['total'] as int;
      if (items.map((job) => job.requestId).toSet().length != items.length ||
          items.length != max(0, min(limit, total - offset)) ||
          payload['has_more'] != (offset + limit < total)) {
        throw const FormatException('时间历史分页不一致');
      }
      return PanelTimePage(
        List.unmodifiable(items),
        offset,
        total,
        payload['has_more'] as bool,
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }
}
