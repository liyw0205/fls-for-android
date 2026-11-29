import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../models/panel_script_file.dart';
import '../models/panel_script_rename_receipt.dart';
import '../services/panel_api_client.dart';
import '../services/panel_script_files_manager.dart';

class PanelScriptRenameRecoveryView extends StatefulWidget {
  const PanelScriptRenameRecoveryView({
    super.key,
    required this.manager,
    required this.requestId,
    this.operationId,
    this.installationId,
    this.legacy = false,
    this.isCurrent,
    required this.onUnauthorized,
  });

  final PanelScriptFilesManager manager;
  final String requestId;
  final String? operationId;
  final String? installationId;
  final bool legacy;
  final bool Function()? isCurrent;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelScriptRenameRecoveryView> createState() =>
      _PanelScriptRenameRecoveryViewState();
}

class _PanelScriptRenameRecoveryViewState
    extends State<PanelScriptRenameRecoveryView>
    with WidgetsBindingObserver {
  late String _requestId;
  String? _operationId;
  String? _installation;
  PanelScriptRenameReceipt? _receipt;
  PanelScriptRenameOperation? _operation;
  String? _error;
  bool _busy = false;
  bool _foreground = true;
  int _epoch = 0;

  bool _current(int epoch) =>
      mounted &&
      _foreground &&
      epoch == _epoch &&
      (widget.isCurrent?.call() ?? true);

  void _reset() {
    _requestId = widget.requestId;
    _operationId = widget.operationId;
    _installation = widget.installationId;
    _receipt = null;
    _operation = null;
    _error = null;
    _busy = false;
  }

  @override
  void initState() {
    super.initState();
    _reset();
    WidgetsBinding.instance.addObserver(this);
    if (!widget.legacy) unawaited(_query());
  }

  @override
  void didUpdateWidget(covariant PanelScriptRenameRecoveryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manager, widget.manager) ||
        oldWidget.requestId != widget.requestId ||
        oldWidget.installationId != widget.installationId ||
        oldWidget.operationId != widget.operationId ||
        oldWidget.legacy != widget.legacy) {
      _epoch++;
      _reset();
      if (_foreground && !widget.legacy) unawaited(_query());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _epoch++;
    setState(() {
      _foreground = state == AppLifecycleState.resumed;
      _operation = null;
      _error = null;
      _busy = false;
    });
  }

  @override
  void dispose() {
    _epoch++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _fail(Object error, int epoch) async {
    if (!_current(epoch)) return;
    setState(() => _error = error.toString());
    if (error is PanelApiException && error.statusCode == 401) {
      _epoch++;
      setState(() {
        _busy = false;
        _operation = null;
      });
      await widget.onUnauthorized(error);
    }
  }

  Future<void> _query() async {
    if (_busy || !_current(_epoch) || widget.legacy) return;
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final record = await widget.manager.renameRecord(_requestId);
      if (!_current(epoch)) return;
      if (_installation != null && _installation != record.installationId) {
        throw const PanelApiException('原改名记录的面板身份已变化');
      }
      _installation = record.installationId;
      final receipt = await widget.manager.queryRenameAction(
        _requestId,
        expectedInstallation: record.installationId,
      );
      if (!_current(epoch)) return;
      if (_operationId != null && _operationId != receipt.operationId) {
        throw const PanelApiException('原回执与当前改名操作不匹配');
      }
      setState(() {
        _installation = record.installationId;
        _operationId = receipt.operationId;
        _receipt = receipt;
      });
    } catch (error) {
      await _fail(error, epoch);
    } finally {
      if (_current(epoch)) setState(() => _busy = false);
    }
  }

  Future<void> _inspect() async {
    if (_busy ||
        !_current(_epoch) ||
        _operationId == null ||
        !widget.legacy && _installation == null) {
      return;
    }
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _error = null;
      _operation = null;
    });
    try {
      final operation = await widget.manager.fetchRenameOperation(
        _operationId!,
        expectedInstallation: _installation,
      );
      if (_current(epoch)) setState(() => _operation = operation);
    } catch (error) {
      await _fail(error, epoch);
    } finally {
      if (_current(epoch)) setState(() => _busy = false);
    }
  }

  Future<void> _recover(String action) async {
    final operation = _operation;
    if (_busy || operation == null || operation.finished || !_current(_epoch)) {
      return;
    }
    final epoch = ++_epoch;
    final label = renameRecoveryActionLabel(action);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('确认$label'),
        content: Text(
          action == 'reload'
              ? '重新加载已保存的任务引用。原请求的重载结论保持不变。'
              : action == 'rollback'
              ? '恢复原名称及原任务引用。'
              : '继续完成目标名称及任务引用更新。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(label),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !_current(epoch) ||
        !identical(_operation, operation)) {
      return;
    }
    final requestId = List.generate(
      16,
      (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    setState(() {
      _busy = true;
      _requestId = requestId;
      _receipt = null;
      _operation = null;
      _error = null;
    });
    try {
      await widget.manager.recoverRename(
        operationId: operation.id,
        action: action,
        requestId: requestId,
        expectedInstallation: _installation,
        beforeDispatch: () {
          if (!_current(epoch)) throw const PanelApiException('恢复确认已失效，未提交操作');
        },
      );
    } catch (error) {
      await _fail(error, epoch);
    } finally {
      if (_current(epoch)) {
        setState(() => _busy = false);
        // A new recovery has its own receipt, including when its reply was lost.
        if (!widget.legacy) await _query();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final operation = _operation;
    final enabled = !_busy && _current(_epoch);
    return Scaffold(
      appBar: AppBar(title: const Text('改名与恢复')),
      body: !_foreground || !(widget.isCurrent?.call() ?? true)
          ? const Center(child: Text('页面已暂停'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_busy) const LinearProgressIndicator(minHeight: 2),
                Text('原请求结果', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                SelectableText(_requestId),
                if (widget.legacy)
                  const Text('此面板不支持独立原回执，原请求结果无法确认')
                else ...[
                  if (_receipt case final receipt?) ...[
                    Text(receipt.actionLabel),
                    Text(receipt.resultLabel),
                    Text(receipt.reloadLabel),
                  ] else
                    const Text('原请求结果待核对'),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: enabled ? _query : null,
                      icon: const Icon(Icons.sync),
                      label: const Text('查询原请求'),
                    ),
                  ),
                ],
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (_receipt?.saved == false)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: enabled
                          ? () => Navigator.pop(context, true)
                          : null,
                      icon: const Icon(Icons.arrow_back),
                      label: const Text('返回文件列表'),
                    ),
                  ),
                const Divider(height: 32),
                Text('当前改名现场', style: Theme.of(context).textTheme.titleMedium),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed:
                        enabled &&
                            _operationId != null &&
                            (widget.legacy || _installation != null)
                        ? _inspect
                        : null,
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('检查当前状态'),
                  ),
                ),
                if (operation != null) ...[
                  SelectableText(
                    '${operation.source}\n${operation.destination}',
                  ),
                  const SizedBox(height: 8),
                  Text(renameOperationStatusLabel(operation.status)),
                  Text('原路径：${operation.sourceExists ? '存在' : '不存在'}'),
                  Text('目标路径：${operation.destinationExists ? '存在' : '不存在'}'),
                  for (final task in operation.taskStates)
                    Text(
                      '任务 ${task['task_id']}：${switch (task['state']) {
                        'updated' => '已更新',
                        'unchanged' => '未更新',
                        'missing' => '不存在',
                        _ => '内容冲突',
                      }}',
                    ),
                  if (!operation.finished)
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final action in [
                          'resume',
                          'rollback',
                          if (operation.reloadAvailable && !widget.legacy)
                            'reload',
                        ])
                          TextButton.icon(
                            onPressed: enabled ? () => _recover(action) : null,
                            icon: Icon(switch (action) {
                              'resume' => Icons.play_arrow,
                              'rollback' => Icons.undo,
                              _ => Icons.refresh,
                            }),
                            label: Text(renameRecoveryActionLabel(action)),
                          ),
                      ],
                    ),
                  if (operation.finished)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: enabled
                            ? () => Navigator.pop(context, true)
                            : null,
                        icon: const Icon(Icons.check),
                        label: const Text('返回文件列表'),
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}

String renameRecoveryActionLabel(String action) => switch (action) {
  'resume' => '继续完成',
  'rollback' => '回滚改名',
  _ => '重载调度器',
};

String renameOperationStatusLabel(String status) => switch (status) {
  'prepared' => '改名已准备',
  'moved' => '文件已移动，任务引用待更新',
  'tasks_saved' => '任务引用已保存，调度器待恢复',
  'succeeded' => '当前改名已完成',
  'rolled_back' => '当前改名已回滚',
  _ => '当前状态未知',
};
