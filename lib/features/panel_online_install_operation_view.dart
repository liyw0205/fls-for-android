import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_online_install_receipt.dart';
import '../services/panel_api_client.dart';
import '../services/panel_online_scripts_manager.dart';

class PanelOnlineInstallOperationView extends StatefulWidget {
  const PanelOnlineInstallOperationView({
    super.key,
    required this.manager,
    required this.requestId,
    required this.onUnauthorized,
    this.submit,
    this.currentViewBuilder,
    this.overwrite,
  });

  final PanelOnlineScriptsManager manager;
  final String requestId;
  final Future<void> Function(Object error) onUnauthorized;
  final Future<Map<String, dynamic>> Function(void Function() check)? submit;
  final Widget Function(BuildContext context, String installId)?
  currentViewBuilder;
  final Future<void> Function()? overwrite;

  @override
  State<PanelOnlineInstallOperationView> createState() =>
      _PanelOnlineInstallOperationViewState();
}

class _PanelOnlineInstallOperationViewState
    extends State<PanelOnlineInstallOperationView>
    with WidgetsBindingObserver {
  PanelOnlineInstallReceipt? _receipt;
  String? _error;
  bool _busy = false, _active = true, _notSubmitted = false, _submitted = false;
  int _generation = 0, _identityGeneration = 0;
  Animation<double>? _coverAnimation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_run(submit: widget.submit != null));
    });
  }

  @override
  void didUpdateWidget(covariant PanelOnlineInstallOperationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.requestId != widget.requestId) {
      _generation++;
      _identityGeneration++;
      _receipt = null;
      _error = null;
      _busy = false;
      _notSubmitted = false;
      _submitted = true;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.secondaryAnimation;
    if (animation != _coverAnimation) {
      _coverAnimation?.removeStatusListener(_covered);
      _coverAnimation = animation;
      animation?.addStatusListener(_covered);
    }
  }

  void _covered(AnimationStatus status) {
    if (status == AnimationStatus.forward) {
      _generation++;
      _submitted = true;
      setState(() {
        _busy = false;
        _receipt = null;
        _error = null;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _generation++;
    _submitted = true;
    _identityGeneration++;
    setState(() {
      _active = state == AppLifecycleState.resumed;
      _busy = false;
      _receipt = null;
      _error = null;
    });
  }

  @override
  void dispose() {
    _generation++;
    _identityGeneration++;
    _coverAnimation?.removeStatusListener(_covered);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool _current(PanelOnlineScriptsManager manager, int generation) =>
      mounted &&
      _active &&
      identical(manager, widget.manager) &&
      generation == _generation &&
      ModalRoute.of(context)?.isCurrent == true;

  Future<void> _run({bool submit = false}) async {
    if (_busy || !_active || ModalRoute.of(context)?.isCurrent != true) return;
    final manager = widget.manager,
        generation = ++_generation,
        id = widget.requestId;
    void check() {
      if (!_current(manager, generation)) {
        throw const PanelApiException('安装操作页面已变化，已停止接收本次操作');
      }
    }

    setState(() {
      _busy = true;
      _receipt = null;
      _error = null;
    });
    try {
      if (submit && !_submitted) {
        _submitted = true;
        await widget.submit!(check);
      } else {
        await manager.originalInstall(id, beforeAcceptResponse: check);
      }
      check();
      setState(() {
        _notSubmitted = false;
        _receipt = manager.installReceiptFor(id);
      });
    } catch (error) {
      if (!_current(manager, generation)) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await widget.onUnauthorized(error);
        if (mounted &&
            _current(manager, generation) &&
            Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
        return;
      }
      setState(() {
        _notSubmitted = submit && !manager.installDispatchAttempted(id);
        _receipt = manager.installReceiptFor(id);
        _error = error.toString();
      });
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _openCurrent() async {
    final receipt = _receipt, builder = widget.currentViewBuilder;
    if (_busy ||
        !_active ||
        receipt == null ||
        builder == null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _generation++;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => builder(context, receipt.currentInstallId),
      ),
    );
  }

  Future<void> _overwrite() async {
    if (_busy ||
        !_active ||
        widget.overwrite == null ||
        _receipt?.code != 'overwrite_confirmation_required' ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final manager = widget.manager,
        id = widget.requestId,
        identity = _identityGeneration;
    final dispatchGuard = manager.api.captureMutationDispatch();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('覆盖已有脚本？'),
        content: const Text('继续将覆盖已存在的脚本文件。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认覆盖'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        !_active ||
        identity != _identityGeneration ||
        !identical(manager, widget.manager) ||
        id != widget.requestId ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    try {
      dispatchGuard();
      await widget.overwrite!();
    } on PanelApiException catch (error) {
      if (mounted && identity == _identityGeneration) {
        setState(() => _error = error.toString());
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('安装原操作结果')),
    body: !_active
        ? const SizedBox.shrink()
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_busy) const LinearProgressIndicator(minHeight: 2),
              if (_receipt case final receipt?) ...[
                Text(
                  receipt.actionLabel,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(receipt.resultLabel),
                Text(receipt.stopLabel),
                Text(receipt.publicationLabel),
                Text(receipt.schedulerLabel),
                const SizedBox(height: 8),
                Text(receipt.explanation),
                SelectableText('原安装：${receipt.installId}'),
                if (receipt.childInstallId case final child?)
                  SelectableText('重试安装：$child'),
              ] else if (!_busy)
                Text(_notSubmitted ? '本次操作未提交' : '原安装操作结果仍未知'),
              if (_error case final error?) ...[
                const SizedBox(height: 8),
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 12),
              SelectableText('操作：${widget.requestId}'),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _run(),
                    icon: const Icon(Icons.search),
                    label: const Text('查询原操作结果'),
                  ),
                  if (widget.currentViewBuilder != null && _receipt != null)
                    TextButton.icon(
                      onPressed: _busy ? null : _openCurrent,
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('打开当前安装'),
                    ),
                  if (widget.overwrite != null &&
                      _receipt?.code == 'overwrite_confirmation_required')
                    FilledButton.icon(
                      onPressed: _busy ? null : _overwrite,
                      icon: const Icon(Icons.file_copy_outlined),
                      label: const Text('覆盖安装'),
                    ),
                ],
              ),
            ],
          ),
  );
}
