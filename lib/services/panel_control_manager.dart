import 'dart:math';

import '../models/panel_control.dart';
import '../models/panel_maintenance.dart';
import 'panel_api_client.dart';

class PanelControlOperation {
  PanelControlOperation._(
    this.requestId,
    this.action,
    this.instanceId,
    this.bootId,
  );
  final String requestId, action, instanceId, bootId;
  bool _attempted = false;
  bool _submitted = false;
  int _generation = 0;
  PanelControlResult? _result;
  bool get submitted => _submitted;
  PanelControlResult? get result => _result;
}

class PanelControlRecovery {
  PanelControlRecovery(this.panelId);
  final String panelId;
  final Map<String, PanelControlOperation> _operations = {};
  List<PanelControlOperation> get operations =>
      List.unmodifiable(_operations.values.toList().reversed);
}

class PanelControlManager {
  PanelControlManager(this._api, {PanelControlRecovery? recovery})
    : recovery = recovery ?? PanelControlRecovery(_api.panelId) {
    if (this.recovery.panelId != _api.panelId) {
      throw ArgumentError('控制请求不属于当前面板');
    }
  }

  final PanelApiClient _api;
  final PanelControlRecovery recovery;
  static const _path = '/api/about/native/control-requests';
  String get panelId => _api.panelId;
  PanelMaintenanceInfo? _info;
  int _generation = 0;
  int _infoGeneration = 0;

  void invalidate() {
    _generation++;
    _infoGeneration++;
    _info = null;
    for (final operation in recovery._operations.values) {
      operation._generation++;
    }
  }

  Future<PanelMaintenanceInfo> fetchInfo() async {
    final generation = ++_infoGeneration;
    _info = null;
    try {
      final info = PanelMaintenanceInfo.fromJson(
        await _api.getJson('/api/about/native/info'),
      );
      if (generation == _infoGeneration) _info = info;
      return info;
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }

  PanelControlOperation prepare(String action) {
    final info = _info;
    if (!const {'restart', 'stop'}.contains(action) ||
        info == null ||
        !info.canControlPanel ||
        !info.instance.managed) {
      throw StateError('请先读取当前面板的控制能力和真实启动身份');
    }
    if (recovery._operations.length >= 64) throw StateError('当前会话控制记录已满');
    if (recovery.operations.any(
      (operation) =>
          operation.submitted &&
          (operation.result == null ||
              operation.result!.dispatcherActive ||
              (operation.bootId == info.instance.bootId &&
                  operation.result!.status != 'rejected')),
    )) {
      throw StateError('请先查询原控制请求，不能重复操作同一次启动');
    }
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    final operation = PanelControlOperation._(
      id,
      action,
      info.instance.instanceId!,
      info.instance.bootId!,
    );
    recovery._operations[id] = operation;
    return operation;
  }

  Future<PanelControlResult> submit(
    PanelControlOperation operation, {
    void Function()? beforeDispatch,
  }) async {
    if (!identical(recovery._operations[operation.requestId], operation) ||
        operation._attempted) {
      throw StateError('请查询原控制请求，不能重复提交');
    }
    final guard = _api.captureMutationDispatch();
    var epoch = _generation;
    void check() {
      guard();
      if (epoch != _generation) {
        throw const PanelApiException('面板控制状态已变化，请查询原控制记录');
      }
      beforeDispatch?.call();
    }

    check();
    final info = _info;
    if (info == null ||
        !info.canControlPanel ||
        info.instance.instanceId != operation.instanceId ||
        info.instance.bootId != operation.bootId) {
      throw StateError('面板启动身份已失效，请重新读取并确认');
    }
    operation._attempted = true;
    invalidate();
    final generation = ++operation._generation;
    epoch = _generation;
    return _accept(
      await _api.postJson(
        _path,
        {
          'request_id': operation.requestId,
          'action': operation.action,
          'expected_instance_id': operation.instanceId,
          'expected_boot_id': operation.bootId,
          'confirm': true,
        },
        beforeSend: check,
        beforeAcceptResponse: check,
        onDispatch: () => operation._submitted = true,
      ),
      operation.requestId,
      generation,
      epoch,
    );
  }

  Future<PanelControlResult> query(String requestId) async {
    if (!validControlId(requestId)) throw ArgumentError('原控制请求标识无效');
    final operation = recovery._operations[requestId];
    if (operation == null && recovery._operations.length >= 64) {
      throw StateError('当前会话控制记录已满，请在新会话中查询');
    }
    final generation = operation == null ? null : ++operation._generation;
    final epoch = _generation;
    return _accept(
      await _api.getJson('$_path/$requestId'),
      requestId,
      generation,
      epoch,
    );
  }

  PanelControlResult _accept(
    Object? payload,
    String requestId,
    int? generation,
    int epoch,
  ) {
    try {
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const FormatException('面板控制响应无效');
      }
      final result = PanelControlResult.fromJson(payload['operation']);
      if (result.requestId != requestId) {
        throw const FormatException('控制回执请求标识不匹配');
      }
      final operation = recovery._operations[requestId];
      if (operation != null) {
        if (result.action != operation.action ||
            result.instanceId != operation.instanceId ||
            result.bootId != operation.bootId) {
          throw const FormatException('控制回执与原请求内容不匹配');
        }
        if (epoch == _generation && generation == operation._generation) {
          operation._result = result;
        }
      } else if (epoch == _generation && recovery._operations.length < 64) {
        recovery._operations[requestId] =
            PanelControlOperation._(
                requestId,
                result.action,
                result.instanceId,
                result.bootId,
              )
              .._attempted = true
              .._submitted = true
              .._result = result;
      }
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: _path);
    }
  }
}
