import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_online_task_receipt.dart';
import '../services/panel_api_client.dart';
import '../services/panel_online_scripts_manager.dart';

class PanelOnlineTaskOperationView extends StatefulWidget {
  const PanelOnlineTaskOperationView({
    super.key,
    required this.manager,
    required this.requestId,
    required this.onUnauthorized,
    this.submit,
    this.currentViewBuilder,
  });

  final PanelOnlineScriptsManager manager;
  final String requestId;
  final Future<void> Function(Object error) onUnauthorized;
  final Future<Map<String, dynamic>> Function(void Function() check)? submit;
  final WidgetBuilder? currentViewBuilder;

  @override
  State<PanelOnlineTaskOperationView> createState() =>
      _PanelOnlineTaskOperationViewState();
}

class _PanelOnlineTaskOperationViewState
    extends State<PanelOnlineTaskOperationView>
    with WidgetsBindingObserver {
  PanelOnlineTaskReceipt? _receipt;
  String? _error;
  bool _busy = false, _active = true, _notSubmitted = false;
  bool _submitted = false;
  int _generation = 0;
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
  void didUpdateWidget(covariant PanelOnlineTaskOperationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.requestId != widget.requestId) {
      _generation++;
      _receipt = null;
      _error = null;
      _busy = false;
      _notSubmitted = false;
      // Replacement pages only query; a new write requires a new user action.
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
    final manager = widget.manager, generation = ++_generation;
    final id = widget.requestId;
    void check() {
      if (!_current(manager, generation)) {
        throw const PanelApiException('在线任务页面已变化，已停止接收本次操作');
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
        await manager.originalTask(id, beforeAcceptResponse: check);
      }
      check();
      setState(() {
        _notSubmitted = false;
        _receipt = manager.taskReceiptFor(id);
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
        _notSubmitted = submit && !manager.taskDispatchAttempted(id);
        _receipt = manager.taskReceiptFor(id);
        _error = error.toString();
      });
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _openCurrent() async {
    if (_busy ||
        !_active ||
        widget.currentViewBuilder == null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _generation++;
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: widget.currentViewBuilder!));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('在线任务原操作结果')),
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
                Text(receipt.publicationLabel),
                Text(receipt.schedulerLabel),
                const SizedBox(height: 8),
                Text(receipt.explanation),
                SelectableText('原执行：${receipt.operationRequestId}'),
                if (receipt.refreshRequestId case final refresh?)
                  SelectableText('关联刷新：$refresh'),
              ] else if (!_busy)
                Text(_notSubmitted ? '本次操作未提交' : '原在线任务操作结果仍未知'),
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
                  if (widget.currentViewBuilder != null)
                    TextButton.icon(
                      onPressed: _busy ? null : _openCurrent,
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('打开当前任务记录'),
                    ),
                ],
              ),
            ],
          ),
  );
}
