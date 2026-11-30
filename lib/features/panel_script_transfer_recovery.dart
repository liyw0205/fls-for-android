import 'package:flutter/material.dart';

import '../models/panel_script_import.dart';
import '../models/panel_script_pull.dart';
import '../models/panel_script_transfer_receipt.dart';
import '../services/panel_api_client.dart';
import '../services/panel_script_transfer_manager.dart';

class PanelScriptTransferRecovery extends StatefulWidget {
  const PanelScriptTransferRecovery({
    super.key,
    required this.manager,
    required this.requestId,
    required this.isCurrent,
    required this.onUnauthorized,
    this.expectedInstallation,
    this.initialReceipt,
  });

  final PanelScriptTransferManager manager;
  final String requestId;
  final String? expectedInstallation;
  final PanelScriptTransferReceipt? initialReceipt;
  final bool Function() isCurrent;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelScriptTransferRecovery> createState() =>
      _PanelScriptTransferRecoveryState();
}

class _PanelScriptTransferRecoveryState
    extends State<PanelScriptTransferRecovery>
    with WidgetsBindingObserver {
  PanelScriptTransferReceipt? _receipt;
  String? _installation;
  String? _currentStatus;
  String? _error;
  bool _busy = false;
  bool _active = true;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _receipt = widget.initialReceipt;
    _installation = widget.expectedInstallation;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant PanelScriptTransferRecovery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.requestId != widget.requestId ||
        oldWidget.expectedInstallation != widget.expectedInstallation) {
      _generation++;
      _receipt = widget.initialReceipt;
      _installation = widget.expectedInstallation;
      _currentStatus = null;
      _error = null;
      _busy = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _generation++;
    setState(() {
      _active = state == AppLifecycleState.resumed;
      _busy = false;
      _currentStatus = null;
    });
  }

  @override
  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _read({bool current = false}) async {
    if (_busy || !_active || !widget.isCurrent()) return;
    final manager = widget.manager;
    final generation = ++_generation;
    bool valid() =>
        mounted &&
        _active &&
        generation == _generation &&
        identical(manager, widget.manager) &&
        widget.isCurrent();
    void check() {
      if (!valid()) throw const PanelApiException('页面状态已变化，已忽略迟到响应');
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!current) {
        final record = await manager.record(widget.requestId);
        check();
        final receipt = await manager.original(
          widget.requestId,
          expectedInstallation:
              widget.expectedInstallation ?? record.installationId,
          beforeAcceptResponse: check,
        );
        check();
        setState(() {
          _receipt = receipt;
          _installation = record.installationId;
        });
      } else {
        final receipt = _receipt;
        if (receipt?.jobId == null || _installation == null) return;
        final route = switch (receipt!.transport) {
          'file' => 'pull',
          'repo' => 'repo-pull',
          _ => 'import',
        };
        final payload = await manager.api.getJson(
          '/api/scripts/$route/${receipt.jobId}',
          expectedInstallation: _installation,
          beforeAcceptResponse: check,
        );
        check();
        if (payload is! Map<String, dynamic> || payload['ok'] != true) {
          throw const FormatException('当前作业响应无效');
        }
        final String jobId, status;
        if (receipt.transport == 'import') {
          final job = PanelScriptImportJob.fromJson(payload['job']);
          jobId = job.id;
          status = job.status;
        } else {
          final job = PanelScriptPullJob.fromJson(payload['job']);
          jobId = job.id;
          status = job.status;
          if (job.kind != receipt.transport) {
            throw const FormatException('当前作业类型不匹配');
          }
        }
        if (jobId != receipt.jobId) throw const FormatException('当前作业标识不匹配');
        setState(
          () => _currentStatus = switch (status) {
            'pending' => '等待处理',
            'downloading' => '正在下载',
            'cloning' => '正在克隆',
            'processing' => '正在导入',
            'publishing' => '正在发布',
            'cancelling' => '正在取消',
            'complete' => '已完成',
            'cancelled' => '已取消',
            'failed' => '失败',
            _ => '结果未知',
          },
        );
      }
    } catch (error) {
      if (!valid()) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await widget.onUnauthorized(error);
        return;
      }
      setState(
        () => _error = error is FormatException
            ? error.message
            : error.toString(),
      );
    } finally {
      if (valid()) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_active) return const SizedBox.shrink();
    final receipt = _receipt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        Text('原请求结果', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        SelectableText(
          widget.requestId,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (receipt != null) Text(receipt.actionLabel),
        Text(receipt?.resultLabel ?? '原操作结果待核对'),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        TextButton.icon(
          onPressed: _busy ? null : () => _read(),
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('查询原请求结果'),
        ),
        if (receipt?.jobId != null && _installation != null) ...[
          const Divider(height: 24),
          Text('当前作业', style: Theme.of(context).textTheme.titleSmall),
          Text(_currentStatus ?? '尚未检查'),
          TextButton.icon(
            onPressed: _busy ? null : () => _read(current: true),
            icon: const Icon(Icons.refresh),
            label: const Text('检查当前作业'),
          ),
        ],
      ],
    );
  }
}
