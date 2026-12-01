import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_control.dart';
import '../models/panel_maintenance.dart';
import '../services/panel_api_client.dart';
import '../services/panel_control_manager.dart';

class PanelControlView extends StatefulWidget {
  const PanelControlView({
    super.key,
    required this.manager,
    required this.onUnauthorized,
  });

  final PanelControlManager manager;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelControlView> createState() => _PanelControlViewState();
}

class _PanelControlViewState extends State<PanelControlView>
    with WidgetsBindingObserver {
  PanelMaintenanceInfo? _info;
  String? _error;
  bool _loading = true, _busy = false, _obscured = false, _unauthorized = false;
  int _request = 0, _polls = 0;
  Timer? _poll;
  BuildContext? _dialog;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant PanelControlView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manager, widget.manager)) {
      oldWidget.manager.invalidate();
      _closeDialog();
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _request++;
    _poll?.cancel();
    widget.manager.invalidate();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _request++;
    _poll?.cancel();
    _closeDialog();
    widget.manager.invalidate();
    setState(() {
      _obscured = state != AppLifecycleState.resumed;
      _info = null;
      _error = null;
      _loading = false;
      _busy = false;
    });
    if (!_obscured) unawaited(_load());
  }

  bool _current(int request, PanelControlManager manager) =>
      mounted &&
      !_obscured &&
      request == _request &&
      identical(manager, widget.manager);

  void _closeDialog() {
    final context = _dialog;
    _dialog = null;
    if (context == null) return;
    final route = ModalRoute.of(context);
    scheduleMicrotask(() {
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
    });
  }

  Future<void> _failure(Object error) async {
    if (error is PanelApiException && error.statusCode == 401) {
      _poll?.cancel();
      _closeDialog();
      widget.manager.invalidate();
      _request++;
      setState(() {
        _info = null;
        _unauthorized = true;
        _busy = false;
        _loading = false;
        _error = '面板会话已过期，请重新连接';
      });
      await widget.onUnauthorized(error);
      return;
    }
    setState(() {
      _error = error is PanelApiException
          ? error.statusCode == 404
                ? '当前面板未提供该信息，控制结果未确认'
                : error.message
          : error is StateError
          ? error.message
          : '连接失败，控制结果未确认';
    });
  }

  Future<void> _load() async {
    if (_obscured) return;
    _closeDialog();
    _poll?.cancel();
    _polls = 0;
    final manager = widget.manager;
    manager.invalidate();
    final request = ++_request;
    setState(() {
      _info = null;
      _error = null;
      _loading = true;
      _busy = false;
    });
    try {
      final info = await manager.fetchInfo();
      if (!_current(request, manager)) return;
      setState(() {
        _info = info;
        _unauthorized = false;
      });
    } catch (error) {
      if (_current(request, manager)) await _failure(error);
    } finally {
      if (_current(request, manager)) {
        setState(() => _loading = false);
        _schedulePoll();
      }
    }
  }

  Future<void> _confirm(String action) async {
    final info = _info;
    if (_busy ||
        _loading ||
        _obscured ||
        info == null ||
        !info.canControlPanel ||
        !info.instance.managed) {
      return;
    }
    _poll?.cancel();
    final request = _request;
    final manager = widget.manager;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        _dialog = context;
        return AlertDialog(
          title: Text(action == 'restart' ? '重启此面板？' : '停止此面板？'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SelectableText(manager.panelId),
                const SizedBox(height: 16),
                const Text('面板实例'),
                SelectableText(info.instance.instanceId!),
                const SizedBox(height: 8),
                const Text('本次启动'),
                SelectableText(info.instance.bootId!),
                const SizedBox(height: 16),
                Text(
                  action == 'restart'
                      ? '将结束当前面板进程并尝试重新启动，连接会暂时中断。运行中的任务可能受到影响。'
                      : '将结束当前面板进程，连接会中断。运行中的任务可能受到影响，需要在主机上重新启动面板。',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action == 'restart' ? '确认重启' : '确认停止'),
            ),
          ],
        );
      },
    );
    _dialog = null;
    if (!_current(request, manager)) return;
    if (confirmed != true) {
      _schedulePoll();
      return;
    }
    try {
      final operation = manager.prepare(action);
      _polls = 0;
      await _query(operation.requestId, operation: operation);
    } catch (error) {
      if (_current(request, manager)) await _failure(error);
    }
  }

  Future<void> _query(String id, {PanelControlOperation? operation}) async {
    if (_obscured || _busy || _unauthorized) return;
    _poll?.cancel();
    final manager = widget.manager;
    final request = ++_request;
    setState(() {
      _busy = true;
      _error = null;
      if (operation != null) _info = null;
    });
    try {
      await (operation == null
          ? manager.query(id)
          : manager.submit(
              operation,
              beforeDispatch: () {
                if (!_current(request, manager) ||
                    ModalRoute.of(context)?.isCurrent != true) {
                  throw const PanelApiException('页面状态已变化，请查询原控制记录');
                }
              },
            ));
      if (!_current(request, manager)) return;
      setState(() {});
    } catch (error) {
      if (_current(request, manager)) await _failure(error);
    } finally {
      if (_current(request, manager)) {
        setState(() => _busy = false);
        _schedulePoll();
      }
    }
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (_obscured ||
        _unauthorized ||
        _busy ||
        _loading ||
        _dialog != null ||
        _polls >= 30) {
      return;
    }
    final pending = widget.manager.recovery.operations.where((operation) {
      final result = operation.result;
      return operation.submitted &&
          (result == null ||
              result.dispatcherActive ||
              result.status == 'accepted' ||
              (result.action == 'restart' && result.status == 'dispatched'));
    });
    if (pending.isEmpty) return;
    final id = pending.first.requestId;
    _poll = Timer(const Duration(seconds: 2), () {
      _polls++;
      unawaited(_query(id));
    });
  }

  Future<void> _queryOriginal() async {
    if (_busy || _unauthorized || _obscured) return;
    _poll?.cancel();
    final request = _request;
    final manager = widget.manager;
    var id = '';
    final value = await showDialog<String>(
      context: context,
      builder: (context) {
        _dialog = context;
        return StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('查询原控制请求'),
            scrollable: true,
            content: TextField(
              autofocus: true,
              maxLength: 32,
              decoration: const InputDecoration(labelText: '请求标识'),
              onChanged: (value) => update(() => id = value.trim()),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: validControlId(id)
                    ? () => Navigator.pop(context, id)
                    : null,
                child: const Text('查询'),
              ),
            ],
          ),
        );
      },
    );
    _dialog = null;
    if (!_current(request, manager)) return;
    if (value != null) {
      _polls = 0;
      await _query(value);
    } else {
      _schedulePoll();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('面板控制'),
      actions: [
        IconButton(
          tooltip: '查询原控制请求',
          onPressed: _busy || _obscured || _unauthorized
              ? null
              : _queryOriginal,
          icon: const Icon(Icons.search),
        ),
        IconButton(
          tooltip: '重新读取面板信息',
          onPressed: _loading || _busy || _obscured ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: _obscured
          ? const Center(child: Icon(Icons.visibility_off_outlined))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SelectableText(widget.manager.panelId),
                const SizedBox(height: 16),
                if (_loading || _busy)
                  const LinearProgressIndicator()
                else
                  const SizedBox(height: 4),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (_info case final info?) ...[
                  if (info.instance.managed) ...[
                    _identity('面板实例', info.instance.instanceId!),
                    _identity('本次启动', info.instance.bootId!),
                  ],
                  if (info.canControlPanel && info.instance.managed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _busy ? null : () => _confirm('restart'),
                            icon: const Icon(Icons.restart_alt),
                            label: const Text('重启面板'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : () => _confirm('stop'),
                            icon: const Icon(Icons.power_settings_new),
                            label: const Text('停止面板'),
                          ),
                        ],
                      ),
                    )
                  else
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('当前部署不支持原生面板控制'),
                    ),
                ],
                if (!_unauthorized) ...[
                  const Divider(),
                  Text('控制记录', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (!widget.manager.recovery.operations.any(
                    (operation) => operation.submitted,
                  ))
                    const Text('暂无控制请求'),
                  for (final operation
                      in widget.manager.recovery.operations.where(
                        (operation) => operation.submitted,
                      ))
                    _record(operation),
                ],
              ],
            ),
    ),
  );

  Widget _identity(String label, String value) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 4),
        SelectableText(value),
      ],
    ),
  );

  Widget _record(PanelControlOperation operation) {
    final result = operation.result;
    return ExpansionTile(
      key: ValueKey('control-${operation.requestId}'),
      tilePadding: EdgeInsets.zero,
      title: Text(
        '${operation.action == 'restart' ? '重启' : '停止'} · ${result?.label ?? '结果未确认'}',
      ),
      subtitle: Text(operation.requestId),
      children: [
        _identity('请求标识', operation.requestId),
        _identity('原面板实例', operation.instanceId),
        _identity('原启动', operation.bootId),
        if (result?.observedBootId case final boot?) _identity('观察到的新启动', boot),
        if (result != null && result.message.isNotEmpty)
          Align(alignment: Alignment.centerLeft, child: Text(result.message)),
        if (operation.action == 'stop')
          const Align(
            alignment: Alignment.centerLeft,
            child: Text('断开连接不代表面板已停止'),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: IconButton(
            tooltip: '核对此控制请求',
            onPressed: _busy
                ? null
                : () {
                    _polls = 0;
                    unawaited(_query(operation.requestId));
                  },
            icon: const Icon(Icons.refresh),
          ),
        ),
      ],
    );
  }
}
