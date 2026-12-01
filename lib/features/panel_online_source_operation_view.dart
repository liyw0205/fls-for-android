import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_online_source_receipt.dart';
import '../services/panel_api_client.dart';
import '../services/panel_online_scripts_manager.dart';

class PanelOnlineSourceOperationView extends StatefulWidget {
  const PanelOnlineSourceOperationView({
    super.key,
    required this.manager,
    required this.requestId,
    required this.onUnauthorized,
    this.submit,
    this.currentViewBuilder,
    this.currentLabel = '打开当前刷新',
  });

  final PanelOnlineScriptsManager manager;
  final String requestId;
  final Future<void> Function(Object error) onUnauthorized;
  final Future<Map<String, dynamic>> Function(void Function() check)? submit;
  final WidgetBuilder? currentViewBuilder;
  final String currentLabel;

  @override
  State<PanelOnlineSourceOperationView> createState() =>
      _PanelOnlineSourceOperationViewState();
}

class _PanelOnlineSourceOperationViewState
    extends State<PanelOnlineSourceOperationView>
    with WidgetsBindingObserver {
  PanelOnlineSourceReceipt? _receipt;
  String? _error;
  bool _busy = false;
  bool _active = true;
  bool _notSubmitted = false;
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
  void didUpdateWidget(covariant PanelOnlineSourceOperationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.requestId != widget.requestId) {
      _generation++;
      _receipt = null;
      _error = null;
      _busy = false;
      _notSubmitted = false;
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
      setState(() => _busy = false);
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
    if (_busy || !_active) return;
    final manager = widget.manager, generation = ++_generation;
    final id = widget.requestId;
    void check() {
      if (!_current(manager, generation)) {
        throw const PanelApiException('源管理页面已变化，已停止接收本次操作');
      }
    }

    setState(() {
      _busy = true;
      _error = null;
      _receipt = null;
    });
    try {
      if (submit) {
        await widget.submit!(check);
      } else {
        await manager.originalSource(id, beforeAcceptResponse: check);
      }
      check();
      setState(() => _receipt = manager.sourceReceiptFor(id));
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
        _notSubmitted = submit && !manager.sourceDispatchAttempted(id);
        _error = error.toString();
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _openCurrent() async {
    if (_busy || !_active || widget.currentViewBuilder == null) return;
    _generation++;
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: widget.currentViewBuilder!));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('源管理原操作结果')),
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
                const SizedBox(height: 8),
                Text(receipt.explanation),
                if (receipt.refreshRequestId != null)
                  SelectableText('关联刷新：${receipt.refreshRequestId}'),
              ] else if (!_busy)
                Text(_notSubmitted ? '本次操作未提交' : '原源管理操作结果仍未知'),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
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
                      label: Text(widget.currentLabel),
                    ),
                ],
              ),
            ],
          ),
  );
}
