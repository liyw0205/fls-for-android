import 'package:flutter/material.dart';

import '../models/panel_backup.dart';
import '../models/panel_backup_maintenance_receipt.dart';
import '../models/panel_directory_maintenance.dart';
import '../models/panel_dependency_maintenance.dart';
import '../services/panel_api_client.dart';
import '../services/panel_backup_manager.dart';

class PanelBackupMaintenanceOriginalView extends StatefulWidget {
  const PanelBackupMaintenanceOriginalView({
    super.key,
    required this.manager,
    required this.requestId,
    required this.isCurrent,
    required this.onUnauthorized,
    this.expectedInstallation,
    this.initialReceipt,
    this.onCurrent,
    this.onReceipt,
    this.onOpenRecovery,
  });

  final PanelBackupManager manager;
  final String requestId;
  final String? expectedInstallation;
  final PanelBackupMaintenanceReceipt? initialReceipt;
  final bool Function() isCurrent;
  final Future<void> Function(Object) onUnauthorized;
  final ValueChanged<Object>? onCurrent;
  final ValueChanged<PanelBackupMaintenanceReceipt>? onReceipt;
  final VoidCallback? onOpenRecovery;

  @override
  State<PanelBackupMaintenanceOriginalView> createState() =>
      _PanelBackupMaintenanceOriginalViewState();
}

class _PanelBackupMaintenanceOriginalViewState
    extends State<PanelBackupMaintenanceOriginalView>
    with WidgetsBindingObserver {
  PanelBackupMaintenanceReceipt? _receipt;
  Object? _current;
  String? _originalError;
  String? _currentError;
  bool _active = true;
  bool _authorized = true;
  bool _busy = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _receipt = widget.initialReceipt;
    _active =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant PanelBackupMaintenanceOriginalView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.requestId != widget.requestId ||
        oldWidget.expectedInstallation != widget.expectedInstallation) {
      _generation++;
      _receipt = widget.initialReceipt;
      _current = null;
      _originalError = null;
      _currentError = null;
      _busy = false;
      _authorized = true;
    } else if (oldWidget.initialReceipt != widget.initialReceipt) {
      _receipt = widget.initialReceipt;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _generation++;
    setState(() {
      _active = state == AppLifecycleState.resumed;
      _current = null;
      _currentError = null;
      _busy = false;
    });
  }

  @override
  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _visible =>
      mounted &&
      _active &&
      _authorized &&
      widget.isCurrent() &&
      ModalRoute.of(context)?.isCurrent == true;
  bool _valid(int generation) => _visible && generation == _generation;
  void _check(int generation) {
    if (!_valid(generation)) throw const PanelApiException('页面状态已变化，已忽略迟到响应');
  }

  Future<void> _query({bool current = false}) async {
    if (!_visible || _busy || current && _receipt == null) return;
    final generation = _generation;
    final actions = widget.manager.maintenanceActions;
    setState(() {
      _busy = true;
      if (current) {
        _current = null;
        _currentError = null;
      } else {
        _originalError = null;
      }
    });
    try {
      if (current) {
        final result = await actions.current(
          _receipt!,
          expectedInstallation: widget.expectedInstallation,
          beforeAcceptResponse: () => _check(generation),
        );
        if (!_valid(generation)) return;
        setState(() => _current = result);
        widget.onCurrent?.call(result);
      } else {
        final result = await actions.original(
          widget.requestId,
          expectedInstallation: widget.expectedInstallation,
          beforeAcceptResponse: () => _check(generation),
        );
        if (!_valid(generation)) return;
        setState(() => _receipt = result);
        widget.onReceipt?.call(result);
      }
    } catch (error) {
      if (!_valid(generation)) return;
      if (error is PanelApiException && error.statusCode == 401) {
        setState(() => _authorized = false);
        _generation++;
        await widget.onUnauthorized(error);
        return;
      }
      final message = error is PanelApiException
          ? error.message
          : '查询未完成，原结果仍未知';
      setState(() {
        if (current) {
          _currentError = message;
        } else {
          _originalError = message;
        }
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
      }
    }
  }

  String _currentLabel(Object value) => switch (value) {
    PanelDirectoryMaintenance row => switch (row.outcome) {
      'restored' => '当前清单：目录已提交',
      'not_applied' => '当前清单：原目录已回滚',
      _ => row.state == 'unavailable' ? '当前目录证据无法读取' : '当前目录替换仍待处理',
    },
    PanelDependencyMaintenance row => switch (row.state) {
      'finalized' => '当前依赖维护已结束',
      'finalizing' => '当前资源已清理，证据归档尚未结束',
      'requested' || 'cleaning' => '当前依赖清理正在处理',
      'active' => '当前原依赖作业仍在运行',
      'cleanup_failed' => '当前依赖清理尚未完成',
      _ => row.resourceState == 'cleaned' ? '当前依赖资源已清理' : '当前依赖资源仍待核对',
    },
    PanelBackupMaintenance row =>
      row.eventId.isEmpty
          ? '当前没有待确认的归档维护提示'
          : row.eventId != _receipt?.eventId
          ? '当前归档维护事件已变化'
          : row.required
          ? '当前恢复归档仍待维护'
          : '当前归档维护仍待确认',
    _ => '当前现场未确认',
  };

  @override
  Widget build(BuildContext context) {
    if (!_active || !_authorized) return const SizedBox.shrink();
    final receipt = _receipt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '原维护结果',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              tooltip: '查询原维护结果',
              onPressed: _busy ? null : () => _query(),
              icon: const Icon(Icons.sync),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        SelectableText(
          widget.requestId,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (receipt != null) Text(receipt.actionLabel),
        Text(receipt?.resultLabel ?? '原请求结果尚未确认'),
        if (receipt != null) ...[
          Text(receipt.detailLabel),
          SelectableText(
            '目标：${receipt.restoreId ?? receipt.eventId}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (receipt.operationId != null)
            SelectableText(
              '依赖操作：${receipt.operationId}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
        if (_originalError != null)
          Text(
            _originalError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (receipt?.restoreId != null && widget.onOpenRecovery != null)
          TextButton.icon(
            onPressed: _busy ? null : widget.onOpenRecovery,
            icon: const Icon(Icons.open_in_new),
            label: const Text('打开恢复与目录现场'),
          ),
        TextButton.icon(
          onPressed: !_busy && receipt != null
              ? () => _query(current: true)
              : null,
          icon: const Icon(Icons.manage_search),
          label: const Text('查询当前现场'),
        ),
        if (_current != null) ...[
          Text(_currentLabel(_current!)),
          if (_current case PanelDirectoryMaintenance row)
            Text(
              row.state == 'finalized' ? '当前目录证据已归档，原始副本保留' : '当前目录副本保留，写入仍受限制',
            ),
          if (_current is PanelDependencyMaintenance) const Text('原安装与恢复结果仍未知'),
        ],
        if (_currentError != null)
          Text(
            _currentError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}
