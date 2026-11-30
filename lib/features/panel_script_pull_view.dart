import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_script_pull.dart';
import '../services/panel_api_client.dart';
import '../services/panel_script_pull_manager.dart';
import 'panel_script_transfer_recovery.dart';

class PanelScriptPullView extends StatefulWidget {
  const PanelScriptPullView({
    super.key,
    required this.manager,
    required this.currentPath,
    required this.onUnauthorized,
  });

  final PanelScriptPullManager manager;
  final String currentPath;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelScriptPullView> createState() => _PanelScriptPullViewState();
}

class _PanelScriptPullViewState extends State<PanelScriptPullView>
    with WidgetsBindingObserver {
  final _urlController = TextEditingController();
  final _nameController = TextEditingController();
  final _scrollController = ScrollController();
  PanelScriptPullOptions? _options;
  List<PanelScriptPullJob> _history = const [];
  PanelScriptPullJob? _selected;
  Timer? _pollTimer;
  String _proxyId = '';
  String _pendingKind = 'file';
  bool _repositoryMode = false;
  String? _error;
  String? _pendingRequestId;
  String? _lastRequestId;
  int _contextGeneration = 0;
  bool _active = true;
  bool _loading = true;
  bool _submitting = false;
  bool _refreshing = false;
  int _refreshGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadInitial());
  }

  @override
  void dispose() {
    _contextGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _refreshGeneration++;
    _urlController.dispose();
    _nameController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  bool _current(PanelScriptPullManager manager, int generation) =>
      mounted &&
      _active &&
      identical(manager, widget.manager) &&
      generation == _contextGeneration;

  @override
  void didUpdateWidget(covariant PanelScriptPullView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.currentPath != widget.currentPath) {
      _contextGeneration++;
      _pollTimer?.cancel();
      _pollTimer = null;
      _refreshGeneration++;
      _refreshing = false;
      _submitting = false;
      _pendingRequestId = null;
      _lastRequestId = null;
      _selected = null;
      _history = const [];
      _options = null;
      _proxyId = '';
      _urlController.clear();
      _nameController.clear();
      if (_active) unawaited(_loadInitial());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _contextGeneration++;
    _pollTimer?.cancel();
    _pollTimer = null;
    _refreshGeneration++;
    setState(() {
      _active = state == AppLifecycleState.resumed;
      _refreshing = false;
      _submitting = false;
    });
    if (_active && _pendingRequestId == null) unawaited(_loadInitial());
  }

  Future<void> _loadInitial() async {
    if (!_active) return;
    final manager = widget.manager, generation = _contextGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait<Object>([
        widget.manager.fetchOptions(),
        widget.manager.fetchHistory(),
      ]);
      if (!_current(manager, generation)) return;
      final options = results[0] as PanelScriptPullOptions;
      final history = results[1] as PanelScriptPullHistory;
      PanelScriptPullJob? activeJob;
      for (final job in history.items) {
        if (job.isActive) {
          activeJob = job;
          break;
        }
      }
      setState(() {
        _options = options;
        _history = history.items;
        _selected = activeJob;
        _loading = false;
      });
      if (_history.any((job) => job.isActive)) _startPolling();
    } catch (error) {
      if (!_current(manager, generation)) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error);
        return;
      }
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  String? _destinationPath() {
    final name = _nameController.text.trim();
    if (name.isEmpty ||
        name != _nameController.text ||
        name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains('\\') ||
        name.contains('\u0000')) {
      return null;
    }
    return widget.currentPath.isEmpty ? name : '${widget.currentPath}/$name';
  }

  Future<void> _submit() async {
    if (_submitting || !_active || _pendingRequestId != null) return;
    final manager = widget.manager, generation = _contextGeneration;
    void check() {
      if (!_current(manager, generation)) {
        throw const PanelApiException('页面状态已变化，未提交操作');
      }
    }

    final url = _urlController.text.trim();
    final path = _destinationPath();
    if (url.isEmpty || path == null) {
      setState(() => _error = '请输入有效 URL 和名称');
      return;
    }
    final requestId = PanelScriptPullManager.newRequestId();
    _pendingKind = _repositoryMode ? 'repo' : 'file';
    _pendingRequestId = requestId;
    _lastRequestId = requestId;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final job = _pendingKind == 'repo'
          ? await manager.submitRepository(
              url: url,
              path: path,
              requestId: requestId,
              proxyId: _proxyId,
              beforeDispatch: check,
            )
          : await manager.submitFile(
              url: url,
              path: path,
              requestId: requestId,
              proxyId: _proxyId,
              beforeDispatch: check,
            );
      if (!_current(manager, generation)) return;
      _pendingRequestId = null;
      setState(() {
        _submitting = false;
        _selected = job;
        _upsertHistory(job);
      });
      _startPolling();
      if (job.isComplete) _showCompleted(job);
    } catch (error) {
      if (!_current(manager, generation)) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error);
        return;
      }
      if (error is PanelApiException &&
          manager.transfers.usesReceipts(requestId) == false &&
          error.statusCode != null &&
          error.statusCode! < 500) {
        _pendingRequestId = null;
        _pendingKind = 'file';
      }
      setState(() {
        _submitting = false;
        _error = error.toString();
      });
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _cancel(PanelScriptPullJob job) async {
    if (_submitting || !_active || _pendingRequestId != null) return;
    final manager = widget.manager, generation = _contextGeneration;
    final requestId = PanelScriptPullManager.newRequestId();
    void check() {
      if (!_current(manager, generation)) {
        throw const PanelApiException('页面状态已变化，未提交操作');
      }
    }

    setState(() {
      _submitting = true;
      _pendingRequestId = requestId;
      _lastRequestId = requestId;
      _error = null;
    });
    try {
      final updated = await manager.cancel(
        job.id,
        kind: job.kind,
        requestId: requestId,
        beforeDispatch: check,
      );
      if (!_current(manager, generation)) return;
      setState(() {
        _submitting = false;
        _pendingRequestId = null;
        _selected = updated;
        _upsertHistory(updated);
      });
      _startPolling();
    } catch (error) {
      if (!_current(manager, generation)) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error);
        return;
      }
      setState(() {
        _submitting = false;
        _error = error.toString();
      });
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _newAttempt() async {
    final manager = widget.manager, generation = _contextGeneration;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('发起新操作？'),
        content: const Text('原操作可能仍在执行。请先核对原结果、当前作业及目标，新操作将使用新的请求标识。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('返回核对'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认新操作'),
          ),
        ],
      ),
    );
    if (confirmed == true && _current(manager, generation)) {
      setState(() {
        _pendingRequestId = null;
        _error = null;
      });
    }
  }

  void _select(PanelScriptPullJob job) {
    setState(() {
      _selected = job;
      _error = null;
    });
    if (job.isActive) _startPolling();
  }

  void _startPolling() {
    if (!_active || _pendingRequestId != null) return;
    _pollTimer ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_refreshHistory(silent: true)),
    );
    unawaited(_refreshHistory(silent: true));
  }

  Future<void> _refreshHistory({bool silent = false}) async {
    if (_refreshing || !mounted || !_active) return;
    final manager = widget.manager, contextGeneration = _contextGeneration;
    _refreshing = true;
    final generation = ++_refreshGeneration;
    try {
      final history = await widget.manager.fetchHistory();
      if (!_current(manager, contextGeneration) ||
          generation != _refreshGeneration) {
        return;
      }
      setState(() {
        _history = history.items;
        final selectedId = _selected?.id;
        if (selectedId != null) {
          for (final job in _history) {
            if (job.id == selectedId) {
              _selected = job;
              break;
            }
          }
        }
      });
      if (!_history.any((job) => job.isActive)) {
        _pollTimer?.cancel();
        _pollTimer = null;
      }
    } catch (error) {
      if (!_current(manager, contextGeneration) ||
          generation != _refreshGeneration) {
        return;
      }
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error);
        return;
      }
      if (!silent) setState(() => _error = error.toString());
    } finally {
      if (_current(manager, contextGeneration)) _refreshing = false;
    }
  }

  Future<void> _refreshSelected() async {
    if (!_active) return;
    final manager = widget.manager, generation = _contextGeneration;
    final selected = _selected;
    if (selected == null) return;
    try {
      final job = await widget.manager.fetchJob(
        selected.id,
        kind: selected.kind,
      );
      if (!_current(manager, generation) || _selected?.id != selected.id) {
        return;
      }
      setState(() {
        _selected = job;
        _upsertHistory(job);
        _error = null;
      });
      if (job.isActive) _startPolling();
    } catch (error) {
      if (!_current(manager, generation) || _selected?.id != selected.id) {
        return;
      }
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error);
      } else {
        setState(() => _error = error.toString());
      }
    }
  }

  void _upsertHistory(PanelScriptPullJob job) {
    _history = [
      job,
      ..._history.where((item) => item.id != job.id),
    ].take(20).toList(growable: false);
  }

  Future<void> _handleUnauthorized(Object error) async {
    final manager = widget.manager, generation = _contextGeneration;
    await widget.onUnauthorized(error);
    if (mounted &&
        _current(manager, generation) &&
        Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _showCompleted(PanelScriptPullJob job) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已拉取 ${job.path}')));
  }

  String _statusLabel(PanelScriptPullJob job) => switch (job.status) {
    'pending' => job.kind == 'repo' ? '等待克隆' : '等待下载',
    'cloning' => '正在克隆',
    'downloading' => job.kind == 'repo' ? '正在克隆' : '正在下载',
    'publishing' => '正在保存',
    'cancelling' => '正在取消',
    'complete' => '已完成',
    'failed' => switch (job.errorCode) {
      'target_exists' => '目标已存在，未覆盖',
      'too_large' => '文件超过 64 MB 限制',
      'path_changed' => '目标目录已变化，未发布',
      'worker_interrupted' => '服务重启中断，结果需核实',
      _ => '拉取失败',
    },
    'cancelled' => '已取消',
    _ => '结果未知，请核对目录',
  };

  String _formatBytes(int value) {
    if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(0)} KB';
    return '${(value / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Widget _progress(PanelScriptPullJob job) {
    final progress = job.progress;
    if (job.kind == 'repo') {
      final count = job.isComplete || progress.current == null
          ? ''
          : progress.objectTotal == null
          ? ' · ${progress.current} 个对象'
          : ' · ${progress.current}/${progress.objectTotal} 个对象';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_statusLabel(job)),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: job.isComplete
                ? 1
                : job.isActive
                ? null
                : 0,
            minHeight: 4,
          ),
          const SizedBox(height: 6),
          Text('${job.isComplete ? '已完成' : progress.label}$count'),
        ],
      );
    }
    final percent = progress.percent;
    final total = progress.totalBytes;
    final label = total != null && percent != null
        ? '${_formatBytes(progress.downloadedBytes)} / ${_formatBytes(total)} · $percent%'
        : '已接收 ${_formatBytes(progress.downloadedBytes)} · 总量未知';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_statusLabel(job)),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: percent == null ? null : percent / 100,
          minHeight: 4,
        ),
        const SizedBox(height: 6),
        Text(label),
      ],
    );
  }

  Widget _jobTile(PanelScriptPullJob job) => ListTile(
    selected: _selected?.id == job.id,
    contentPadding: EdgeInsets.zero,
    title: Text(job.path, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      '${job.kind == 'repo' ? 'Git 仓库' : job.sourceHost} · ${_statusLabel(job)}',
    ),
    onTap: () => _select(job),
    trailing: job.isActive
        ? IconButton(
            tooltip: '取消拉取',
            onPressed: _submitting || _pendingRequestId != null
                ? null
                : () => _cancel(job),
            icon: const Icon(Icons.stop_circle_outlined),
          )
        : const Icon(Icons.chevron_right),
  );

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    final options = _options;
    return Scaffold(
      appBar: AppBar(
        title: const Text('远程拉取'),
        actions: [
          IconButton(
            tooltip: '刷新作业',
            onPressed: _loading ? null : _loadInitial,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: !_active
          ? const SizedBox.shrink()
          : _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Text(
                  '保存到 ${widget.currentPath.isEmpty ? 'scripts 根目录' : widget.currentPath}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'file', label: Text('单文件')),
                    ButtonSegment(value: 'repo', label: Text('Git 仓库')),
                  ],
                  selected: {_repositoryMode ? 'repo' : 'file'},
                  onSelectionChanged: _pendingRequestId == null && !_submitting
                      ? (selection) => setState(
                          () => _repositoryMode = selection.single == 'repo',
                        )
                      : null,
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('panel-script-pull-url'),
                  controller: _urlController,
                  enabled: !_submitting && _pendingRequestId == null,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'HTTP/HTTPS URL',
                    hintText: 'https://example.com/script.py 或仓库地址',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('panel-script-pull-name'),
                  controller: _nameController,
                  enabled: !_submitting && _pendingRequestId == null,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    labelText: _repositoryMode ? '仓库目录名' : '文件名',
                  ),
                  onSubmitted: (_) => _submit(),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _proxyId,
                  isExpanded: true,
                  itemHeight: null,
                  decoration: const InputDecoration(labelText: '代理'),
                  selectedItemBuilder: (_) => [
                    const Text(
                      '不使用代理',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    ...?options?.proxies.map(
                      (proxy) => Text(
                        '${proxy.name} · ${proxy.type}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  items: [
                    const DropdownMenuItem(value: '', child: Text('不使用代理')),
                    ...?options?.proxies.map(
                      (proxy) => DropdownMenuItem(
                        value: proxy.id,
                        child: Text('${proxy.name} · ${proxy.type}'),
                      ),
                    ),
                  ],
                  onChanged: _submitting || _pendingRequestId != null
                      ? null
                      : (value) => setState(() => _proxyId = value ?? ''),
                ),
                if (options?.proxies.isEmpty ?? true)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('未配置启用的代理，将使用直连。'),
                  ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _submitting || _pendingRequestId != null
                      ? null
                      : _submit,
                  icon: _submitting
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download),
                  label: const Text('开始拉取'),
                ),
                if (_lastRequestId != null &&
                    widget.manager.transfers.usesReceipts(_lastRequestId!) !=
                        false)
                  PanelScriptTransferRecovery(
                    manager: widget.manager.transfers,
                    requestId: _lastRequestId!,
                    isCurrent: () => mounted && _active,
                    onUnauthorized: _handleUnauthorized,
                  ),
                if (_pendingRequestId != null && !_submitting)
                  TextButton.icon(
                    onPressed: _newAttempt,
                    icon: const Icon(Icons.add),
                    label: const Text('发起新操作'),
                  ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  MaterialBanner(
                    content: Text(_error!),
                    actions: [
                      TextButton(
                        onPressed: () => _refreshHistory(),
                        child: const Text('核实作业'),
                      ),
                    ],
                  ),
                ],
                if (selected != null) ...[
                  const SizedBox(height: 20),
                  const Divider(),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '当前作业',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: '核实作业状态',
                        onPressed: _refreshSelected,
                        icon: const Icon(Icons.fact_check_outlined),
                      ),
                    ],
                  ),
                  SelectableText(selected.path),
                  const SizedBox(height: 10),
                  _progress(selected),
                  if (selected.isActive)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => _cancel(selected),
                        icon: const Icon(Icons.stop),
                        label: const Text('取消'),
                      ),
                    ),
                  if (selected.isComplete)
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.tonalIcon(
                        onPressed: () => Navigator.of(context).pop(true),
                        icon: const Icon(Icons.folder_open),
                        label: const Text('返回并刷新目录'),
                      ),
                    ),
                ],
                const SizedBox(height: 20),
                const Divider(),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '最近拉取',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    Text('${_history.length}'),
                  ],
                ),
                if (_history.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: Text('暂无拉取记录')),
                  )
                else
                  ..._history.map(_jobTile),
              ],
            ),
    );
  }
}
