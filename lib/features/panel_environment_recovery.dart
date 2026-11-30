import 'package:flutter/material.dart';

import '../models/panel_environment.dart';
import '../models/panel_environment_receipt.dart';
import '../services/panel_api_client.dart';
import '../services/panel_runtime_deps_manager.dart';

class PanelEnvironmentRecovery extends StatefulWidget {
  const PanelEnvironmentRecovery({
    super.key,
    required this.manager,
    required this.requestId,
    required this.isCurrent,
    required this.onUnauthorized,
    this.expectedInstallation,
    this.initialReceipt,
    this.onReceipt,
  });

  final PanelRuntimeDepsManager manager;
  final String requestId;
  final String? expectedInstallation;
  final PanelEnvironmentReceipt? initialReceipt;
  final ValueChanged<PanelEnvironmentReceipt>? onReceipt;
  final bool Function() isCurrent;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelEnvironmentRecovery> createState() =>
      _PanelEnvironmentRecoveryState();
}

class _PanelEnvironmentRecoveryState extends State<PanelEnvironmentRecovery>
    with WidgetsBindingObserver {
  PanelEnvironmentReceipt? _receipt;
  PanelInstallJob? _currentJob;
  String? _installation;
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
  void didUpdateWidget(covariant PanelEnvironmentRecovery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.requestId != widget.requestId ||
        oldWidget.expectedInstallation != widget.expectedInstallation) {
      _generation++;
      _receipt = widget.initialReceipt;
      _installation = widget.expectedInstallation;
      _currentJob = null;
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
      _currentJob = null;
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
        final record = await manager.actions.record(widget.requestId);
        check();
        final receipt = await manager.actions.original(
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
        widget.onReceipt?.call(receipt);
      } else {
        final installId = _receipt?.installId;
        if (installId == null || _installation == null) return;
        final job = await manager.fetchInstall(
          installId,
          expectedInstallation: _installation,
          beforeAcceptResponse: check,
        );
        check();
        if (job.id != installId) throw const FormatException('当前安装作业标识不匹配');
        setState(() => _currentJob = job);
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
    final receipt = _receipt, job = _currentJob;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        Text('原请求结果', style: Theme.of(context).textTheme.titleSmall),
        SelectableText(
          widget.requestId,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (receipt != null) Text(receipt.actionLabel),
        Text(receipt?.resultLabel ?? '原操作结果待核对'),
        if (receipt?.returnCode != null) Text('原进程退出码 ${receipt!.returnCode}'),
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
        if (receipt?.installId != null && _installation != null) ...[
          const Divider(height: 24),
          Text('当前作业与日志', style: Theme.of(context).textTheme.titleSmall),
          Text(job?.statusLabel ?? '尚未检查'),
          TextButton.icon(
            onPressed: _busy ? null : () => _read(current: true),
            icon: const Icon(Icons.refresh),
            label: const Text('检查当前作业'),
          ),
          if (job != null) ...[
            if (job.cancelStatusLabel.isNotEmpty) Text(job.cancelStatusLabel),
            if (job.error.isNotEmpty) Text(job.error),
            SelectableText(job.log.isEmpty ? '暂无日志' : job.log),
          ],
        ],
      ],
    );
  }
}
