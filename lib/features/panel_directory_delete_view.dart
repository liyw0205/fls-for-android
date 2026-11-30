import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../models/panel_directory_delete.dart';
import '../services/panel_api_client.dart';
import '../services/panel_directory_delete_manager.dart';

class PanelDirectoryDeleteView extends StatefulWidget {
  const PanelDirectoryDeleteView({
    super.key,
    required this.manager,
    this.path,
    this.requestId,
    this.installationId,
    this.isCurrent,
    required this.onUnauthorized,
  }) : assert((path == null) != (requestId == null));

  final PanelDirectoryDeleteManager manager;
  final String? path, requestId, installationId;
  final bool Function()? isCurrent;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelDirectoryDeleteView> createState() =>
      _PanelDirectoryDeleteViewState();
}

class _PanelDirectoryDeleteViewState extends State<PanelDirectoryDeleteView>
    with WidgetsBindingObserver {
  String? _requestId, _installation, _jobId, _error;
  PanelDirectoryDeleteReceipt? _receipt;
  PanelDirectoryDeleteJob? _job;
  PanelDirectoryDeletePreview? _preview;
  bool _busy = false, _foreground = true, _referencesConfirmed = false;
  int _epoch = 0, _polls = 0;
  Timer? _timer;

  bool _current(int epoch) =>
      mounted &&
      _foreground &&
      epoch == _epoch &&
      (widget.isCurrent?.call() ?? true);

  void _reset() {
    _timer?.cancel();
    _requestId = widget.requestId;
    _installation = widget.installationId;
    _jobId = null;
    _receipt = null;
    _job = null;
    _preview = null;
    _error = null;
    _busy = false;
    _referencesConfirmed = false;
  }

  @override
  void initState() {
    super.initState();
    _reset();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_requestId == null ? _prepare() : _query());
  }

  @override
  void didUpdateWidget(covariant PanelDirectoryDeleteView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.manager, oldWidget.manager) ||
        widget.path != oldWidget.path ||
        widget.requestId != oldWidget.requestId ||
        widget.installationId != oldWidget.installationId) {
      _epoch++;
      _reset();
      if (_foreground) unawaited(_requestId == null ? _prepare() : _query());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _epoch++;
    _timer?.cancel();
    setState(() {
      _foreground = state == AppLifecycleState.resumed;
      _preview = null;
      _job = null;
      _receipt = null;
      _referencesConfirmed = false;
      _busy = false;
      _error = null;
    });
    if (_foreground) unawaited(_requestId == null ? _prepare() : _query());
  }

  @override
  void dispose() {
    _epoch++;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _fail(Object error, int epoch) async {
    if (!_current(epoch)) return;
    setState(() => _error = error.toString());
    if (error is PanelApiException && error.statusCode == 401) {
      _epoch++;
      _timer?.cancel();
      setState(() {
        _preview = null;
        _job = null;
        _receipt = null;
        _busy = false;
      });
      await widget.onUnauthorized(error);
    }
  }

  Future<void> _prepare({bool continuation = false}) async {
    final job = _job;
    if (_busy ||
        !_current(_epoch) ||
        continuation &&
            (job == null || job.active || job.deleted == job.total)) {
      return;
    }
    final epoch = ++_epoch;
    _timer?.cancel();
    setState(() {
      _busy = true;
      _error = null;
      _preview = null;
      _referencesConfirmed = false;
    });
    try {
      final installation = _installation ?? await widget.manager.installation();
      if (!_current(epoch)) return;
      final preview = await widget.manager.preview(
        continuation ? job!.path : widget.path!,
        installation,
        jobId: continuation ? job!.jobId : null,
      );
      if (!_current(epoch)) return;
      if (continuation &&
          (preview.total != job!.total || preview.deleted < job.deleted)) {
        throw const PanelApiException('剩余范围与原作业不匹配，请重新核对');
      }
      setState(() {
        _installation = installation;
        _preview = preview;
      });
    } catch (error) {
      await _fail(error, epoch);
    } finally {
      if (_current(epoch)) setState(() => _busy = false);
    }
  }

  Future<void> _query({bool inspect = false}) async {
    if (_busy || _requestId == null || !_current(_epoch)) return;
    final epoch = ++_epoch;
    _timer?.cancel();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final record = await widget.manager.record(_requestId!);
      if (!_current(epoch)) return;
      if (_installation != null && _installation != record.installationId) {
        throw const PanelApiException('原删除记录的面板身份已变化');
      }
      final receipt = await widget.manager.original(
        _requestId!,
        record.installationId,
      );
      if (!_current(epoch)) return;
      if (_jobId != null && _jobId != receipt.jobId) {
        throw const PanelApiException('原回执与删除作业不匹配');
      }
      setState(() {
        _installation = record.installationId;
        _jobId = receipt.jobId;
        _receipt = receipt;
      });
    } catch (error) {
      await _fail(error, epoch);
    } finally {
      if (_current(epoch)) setState(() => _busy = false);
    }
    if (inspect && _current(epoch) && _receipt != null) await _inspect();
  }

  Future<void> _inspect({bool polling = false}) async {
    if (_busy || _jobId == null || _installation == null || !_current(_epoch)) {
      return;
    }
    final epoch = ++_epoch;
    _timer?.cancel();
    if (!polling) _polls = 60;
    setState(() {
      _busy = true;
      _error = null;
      _preview = null;
    });
    try {
      final job = await widget.manager.current(_jobId!, _installation!);
      if (!_current(epoch)) return;
      if (_receipt != null && job.total != _receipt!.total) {
        throw const PanelApiException('作业范围与原回执不匹配');
      }
      setState(() => _job = job);
      if (!job.active && job.requestId == _requestId) {
        final receipt = await widget.manager.original(
          _requestId!,
          _installation!,
        );
        if (_current(epoch)) setState(() => _receipt = receipt);
      }
    } catch (error) {
      await _fail(error, epoch);
    } finally {
      if (_current(epoch)) setState(() => _busy = false);
    }
    if (_current(epoch) &&
        _error == null &&
        _job?.active == true &&
        _polls-- > 0) {
      _timer = Timer(
        const Duration(seconds: 2),
        () => unawaited(_inspect(polling: true)),
      );
    }
  }

  Future<void> _submit() async {
    final preview = _preview;
    if (_busy ||
        preview == null ||
        _installation == null ||
        !_current(_epoch) ||
        preview.references.isNotEmpty && !_referencesConfirmed) {
      return;
    }
    final epoch = ++_epoch;
    _timer?.cancel();
    setState(() => _busy = true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(preview.jobId == null ? '删除目录？' : '继续删除？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(preview.path),
            const SizedBox(height: 12),
            Text('将删除剩余 ${preview.total - preview.deleted} 项，包含目录本身。删除后无法撤销。'),
            if (preview.references.isNotEmpty)
              const Text('关联任务将保留，需要另行调整其脚本引用。'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (!_current(epoch)) return;
    if (confirmed != true || !identical(preview, _preview)) {
      setState(() => _busy = false);
      return;
    }
    final id = List.generate(
      16,
      (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    setState(() {
      _requestId = id;
      _jobId = preview.jobId ?? id;
      _preview = null;
      _job = null;
      _receipt = null;
      _error = null;
    });
    try {
      await widget.manager.submit(
        preview,
        requestId: id,
        installationId: _installation!,
        confirmReferences: _referencesConfirmed,
        beforeDispatch: () {
          if (!_current(epoch)) throw const PanelApiException('删除确认已失效，未提交操作');
        },
      );
    } catch (error) {
      await _fail(error, epoch);
    } finally {
      if (_current(epoch)) setState(() => _busy = false);
    }
    if (_current(epoch)) await _query(inspect: true);
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview, job = _job;
    final enabled = !_busy && _current(_epoch);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('目录删除')),
      body: !_foreground || !(widget.isCurrent?.call() ?? true)
          ? const Center(child: Text('页面已暂停'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SizedBox(
                  height: 2,
                  child: _busy ? const LinearProgressIndicator() : null,
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                if (_requestId != null) ...[
                  Text('原请求结果', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  SelectableText(_requestId!),
                  Text(_receipt?.label ?? '原次删除结果尚未核对'),
                  if (_receipt case final receipt?) ...[
                    Text('原次已确认删除 ${receipt.deleted} / ${receipt.total} 项'),
                    if (directoryDeleteMessage(receipt.code).isNotEmpty)
                      Text(directoryDeleteMessage(receipt.code)),
                  ],
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: enabled ? _query : null,
                        icon: const Icon(Icons.receipt_long_outlined),
                        label: const Text('查询原结果'),
                      ),
                      OutlinedButton.icon(
                        onPressed: enabled && _installation != null
                            ? _inspect
                            : null,
                        icon: const Icon(Icons.refresh),
                        label: const Text('核对当前作业'),
                      ),
                    ],
                  ),
                  const Divider(height: 32),
                ],
                if (job != null) ...[
                  Text('当前作业', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  SelectableText(job.path),
                  Text(job.label),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: job.deleted / job.total),
                  const SizedBox(height: 8),
                  Text(
                    '已确认删除 ${job.deleted} / ${job.total} 项 · ${(job.deleted * 100 / job.total).floor()}%',
                  ),
                  if (directoryDeleteMessage(job.code).isNotEmpty)
                    Text(directoryDeleteMessage(job.code)),
                  if (!job.active &&
                      job.deleted < job.total &&
                      job.code != 'entry_unknown')
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: enabled
                            ? () => _prepare(continuation: true)
                            : null,
                        icon: const Icon(Icons.fact_check_outlined),
                        label: const Text('核对剩余范围'),
                      ),
                    ),
                  const SizedBox(height: 24),
                ],
                if (preview != null) ...[
                  Text(
                    preview.jobId == null ? '删除范围' : '剩余删除范围',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  SelectableText(preview.path),
                  if (preview.fileCount != null)
                    Text(
                      '${preview.fileCount} 个文件 · ${preview.directoryCount} 个目录 · ${preview.sizeBytes} B',
                    ),
                  Text(
                    '剩余 ${preview.total - preview.deleted} / ${preview.total} 项，包含目录本身',
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '关联任务 · ${preview.references.length}',
                    style: theme.textTheme.titleSmall,
                  ),
                  for (final reference in preview.references)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(reference.taskName),
                      subtitle: Text(
                        '${reference.taskId} · ${reference.fields.map((field) => field == 'command' ? '命令' : '配置文件').join('、')}',
                      ),
                    ),
                  if (preview.references.isNotEmpty)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _referencesConfirmed,
                      onChanged: enabled
                          ? (value) => setState(
                              () => _referencesConfirmed = value == true,
                            )
                          : null,
                      title: const Text('确认删除会使上述任务的脚本引用失效；任务配置保持不变'),
                    ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed:
                            enabled &&
                                (preview.references.isEmpty ||
                                    _referencesConfirmed)
                            ? _submit
                            : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: theme.colorScheme.error,
                          foregroundColor: theme.colorScheme.onError,
                        ),
                        icon: const Icon(Icons.delete_outline),
                        label: Text(preview.jobId == null ? '删除目录' : '继续删除'),
                      ),
                      TextButton.icon(
                        onPressed: enabled
                            ? () =>
                                  _prepare(continuation: preview.jobId != null)
                            : null,
                        icon: const Icon(Icons.refresh),
                        label: const Text('重新预览'),
                      ),
                    ],
                  ),
                ] else if (_requestId == null && !_busy)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: enabled ? _prepare : null,
                      icon: const Icon(Icons.refresh),
                      label: const Text('重新预览'),
                    ),
                  ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }
}
