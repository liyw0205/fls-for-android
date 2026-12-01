import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_maintenance.dart';
import '../models/panel_source_job.dart';
import '../services/panel_api_client.dart';
import '../services/panel_maintenance_manager.dart';
import 'panel_control_view.dart';
import 'panel_time_view.dart';

class PanelMaintenanceView extends StatefulWidget {
  const PanelMaintenanceView({
    super.key,
    required this.manager,
    required this.onUnauthorized,
  });

  final PanelMaintenanceManager manager;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelMaintenanceView> createState() => _PanelMaintenanceViewState();
}

class _PanelMaintenanceViewState extends State<PanelMaintenanceView>
    with WidgetsBindingObserver {
  PanelMaintenanceInfo? _info;
  String? _error;
  bool _loading = true;
  bool _obscured = false;
  int _request = 0;
  bool _busy = false;
  String? _jobsError;
  List<PanelSourceJob> _jobs = const [];
  PanelSourceHistory? _history;
  final _logs = <String, List<PanelSourceEvent>>{};
  Timer? _poll;
  int _polls = 0;
  BuildContext? _dialogContext;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant PanelMaintenanceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manager, widget.manager)) {
      _closeDialog();
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _request++;
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final obscured = state != AppLifecycleState.resumed;
    _poll?.cancel();
    _closeDialog();
    _request++;
    setState(() {
      _obscured = obscured;
      _info = null;
      _error = null;
      _jobs = const [];
      _history = null;
      _logs.clear();
      _jobsError = null;
      _busy = false;
    });
    if (!obscured) unawaited(_load());
  }

  Future<void> _load() async {
    if (_obscured) return;
    _poll?.cancel();
    _polls = 0;
    final request = ++_request;
    setState(() {
      _loading = true;
      _info = null;
      _error = null;
      _jobs = const [];
      _history = null;
      _logs.clear();
      _jobsError = null;
      _busy = false;
    });
    try {
      final info = await widget.manager.fetchInfo();
      if (!mounted || request != _request) return;
      setState(() {
        _info = info;
        _loading = false;
      });
      if (info.canRefreshSource || info.canUpdateSource) await _readHistory();
    } catch (error) {
      if (!mounted || request != _request) return;
      if (error is PanelApiException && error.statusCode == 401) {
        setState(() {
          _loading = false;
          _error = '面板会话已过期，请重新连接';
        });
        await widget.onUnauthorized(error);
        return;
      }
      setState(() {
        _loading = false;
        _error = error is PanelApiException && error.statusCode == 404
            ? '当前面板尚不支持服务端维护，请升级 FLS 后重试'
            : error is PanelApiException
            ? error.message
            : '读取服务端信息失败，请稍后重试';
      });
    }
  }

  bool _current(int request, PanelMaintenanceManager manager) =>
      mounted &&
      !_obscured &&
      request == _request &&
      identical(manager, widget.manager);

  void _closeDialog() {
    final context = _dialogContext;
    _dialogContext = null;
    if (context != null) {
      final route = ModalRoute.of(context);
      scheduleMicrotask(() {
        if (route != null && route.isActive) {
          route.navigator?.removeRoute(route);
        }
      });
    }
  }

  Future<void> _jobFailure(Object error) async {
    if (error is PanelApiException && error.statusCode == 401) {
      _poll?.cancel();
      _closeDialog();
      setState(() {
        _info = null;
        _jobs = const [];
        _history = null;
        _logs.clear();
        _error = '面板会话已过期，请重新连接';
      });
      await widget.onUnauthorized(error);
    } else {
      setState(
        () => _jobsError = error is PanelApiException
            ? error.message
            : error.toString(),
      );
    }
  }

  Future<void> _readHistory({int offset = 0}) async {
    if (_obscured) return;
    final manager = widget.manager;
    final request = ++_request;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _jobsError = null;
    });
    try {
      final history = await manager.history(offset: offset);
      if (!_current(request, manager)) return;
      setState(() {
        _history = history;
        _jobs = history.items;
        _logs.clear();
      });
    } catch (error) {
      if (_current(request, manager)) await _jobFailure(error);
    } finally {
      if (_current(request, manager)) {
        setState(() => _busy = false);
        _schedulePoll();
      }
    }
  }

  Future<void> _start({String? target}) async {
    final manager = widget.manager;
    final generation = _request;
    final info = _info;
    if (_busy || _obscured || info?.current == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        _dialogContext = dialogContext;
        return AlertDialog(
          title: Text(target == null ? '刷新远程源码？' : '切换服务端源码？'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('当前提交'),
                SelectableText(info!.current!.sha),
                if (target != null) ...[
                  const SizedBox(height: 16),
                  const Text('目标提交'),
                  SelectableText(target),
                  const SizedBox(height: 16),
                  const Text('源码切换完成后仍需重启面板才能生效。本地修改或文件冲突会阻止切换。'),
                ] else ...[
                  const SizedBox(height: 16),
                  const Text('将连接远程仓库读取更新记录，当前源码和运行版本保持不变。'),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('确认'),
            ),
          ],
        );
      },
    );
    _dialogContext = null;
    if (confirmed != true || !_current(generation, manager)) return;
    try {
      final operation = manager.prepare(target: target);
      _polls = 0;
      await _queryJob(operation.requestId, operation: operation);
    } catch (error) {
      if (_current(generation, manager)) await _jobFailure(error);
    }
  }

  Future<void> _queryJob(String id, {PanelSourceOperation? operation}) async {
    if (_obscured || _busy) return;
    final manager = widget.manager;
    final request = ++_request;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _jobsError = null;
    });
    try {
      final job = await (operation == null
          ? manager.query(id)
          : manager.submit(
              operation,
              beforeDispatch: () {
                if (!_current(request, manager) ||
                    ModalRoute.of(context)?.isCurrent != true) {
                  throw const PanelApiException('页面状态已变化，未提交操作');
                }
              },
            ));
      if (!_current(request, manager)) return;
      setState(() {
        _jobs = [
          job,
          ..._jobs.where((item) => item.requestId != id),
        ].take(25).toList();
        _logs.remove(id);
        _logs.removeWhere(
          (key, _) => !_jobs.any((item) => item.requestId == key),
        );
      });
      if (!job.active) {
        final info = await manager.fetchInfo();
        if (!_current(request, manager)) return;
        setState(() => _info = info);
      }
    } catch (error) {
      if (_current(request, manager)) await _jobFailure(error);
    } finally {
      if (_current(request, manager)) {
        setState(() => _busy = false);
        _schedulePoll();
      }
    }
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (_obscured || _busy || _error != null || _polls >= 30) return;
    final pending = widget.manager.recovery.operations.where(
      (operation) =>
          operation.submitted &&
          (operation.result == null || operation.result!.active),
    );
    final active = _jobs.where((job) => job.active);
    final id = pending.isNotEmpty
        ? pending.first.requestId
        : active.isNotEmpty
        ? active.first.requestId
        : null;
    if (id == null) return;
    _poll = Timer(const Duration(seconds: 2), () {
      _polls++;
      unawaited(_queryJob(id));
    });
  }

  Future<void> _queryOriginal() async {
    final generation = _request;
    final manager = widget.manager;
    var id = '';
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        _dialogContext = dialogContext;
        return StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('查询原请求'),
            scrollable: true,
            content: TextField(
              autofocus: true,
              maxLength: 32,
              decoration: const InputDecoration(labelText: '请求标识'),
              onChanged: (value) => update(() => id = value.trim()),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: validSourceRequestId(id)
                    ? () => Navigator.pop(dialogContext, id)
                    : null,
                child: const Text('查询'),
              ),
            ],
          ),
        );
      },
    );
    _dialogContext = null;
    if (result != null && _current(generation, manager)) {
      _polls = 0;
      await _queryJob(result);
    }
  }

  Future<void> _readLog(PanelSourceJob job) async {
    final manager = widget.manager;
    final request = ++_request;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _jobsError = null;
    });
    try {
      final events = await manager.log(job.requestId);
      if (!_current(request, manager)) return;
      setState(() => _logs[job.requestId] = events);
    } catch (error) {
      if (_current(request, manager)) await _jobFailure(error);
    } finally {
      if (_current(request, manager)) {
        setState(() => _busy = false);
        _schedulePoll();
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('服务端维护'),
      actions: [
        IconButton(
          tooltip: '重新读取服务端信息',
          onPressed: _loading || _busy || _obscured ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(child: _body(context)),
  );

  Widget _body(BuildContext context) {
    if (_obscured) {
      return const Center(child: Icon(Icons.visibility_off_outlined));
    }
    if (_loading) return const Center(child: CircularProgressIndicator());
    final error = _error;
    if (error != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.info_outline),
              const SizedBox(height: 16),
              Text(error, textAlign: TextAlign.center),
              IconButton(
                tooltip: '重试读取',
                onPressed: _load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
      );
    }
    final info = _info;
    if (info == null) return const SizedBox.shrink();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const ValueKey('maintenance-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          _heading(context, '服务端信息'),
          ListTile(
            title: const Text('启动时版本'),
            subtitle: Text(
              info.startupVersion.isEmpty
                  ? '未提供版本元数据'
                  : '${info.startupVersion} (${info.startupVersionCode})',
            ),
          ),
          ListTile(
            title: const Text('服务进程创建时间'),
            subtitle: Text(_date(info.startedAt)),
          ),
          if (info.instance.managed) ...[
            ListTile(
              title: const Text('面板启动时间'),
              subtitle: Text(_date(info.instance.startedAt!)),
            ),
            ListTile(
              title: const Text('面板实例'),
              subtitle: SelectableText(info.instance.instanceId!),
            ),
            ListTile(
              title: const Text('本次启动'),
              subtitle: SelectableText(info.instance.bootId!),
            ),
          ] else
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('面板启动身份'),
              subtitle: Text(switch (info.instance.status) {
                'unmanaged' => '当前部署未提供受管理的启动身份',
                'unavailable' => '暂时无法核对当前面板启动身份',
                _ => '当前面板版本未提供启动身份',
              }),
            ),
          ListTile(
            title: const Text('Python'),
            subtitle: Text(info.pythonVersion),
          ),
          if (info.canControlPanel && info.instance.managed)
            ListTile(
              leading: const Icon(Icons.power_settings_new),
              title: const Text('面板控制'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _busy
                  ? null
                  : () async {
                      _poll?.cancel();
                      final manager = widget.manager;
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => PanelControlView(
                            manager: manager.control,
                            onUnauthorized: widget.onUnauthorized,
                          ),
                        ),
                      );
                      if (mounted && identical(manager, widget.manager)) {
                        await _load();
                      }
                    },
            ),
          if (info.canManageTime)
            ListTile(
              leading: const Icon(Icons.schedule),
              title: const Text('面板时间'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _busy
                  ? null
                  : () async {
                      _poll?.cancel();
                      final manager = widget.manager;
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => PanelTimeView(
                            manager: manager.time,
                            onUnauthorized: widget.onUnauthorized,
                          ),
                        ),
                      );
                      if (mounted && identical(manager, widget.manager)) {
                        await _load();
                      }
                    },
            ),
          const Divider(),
          _heading(context, '当前源码'),
          if (info.current case final commit?)
            _commit(
              context,
              commit,
              key: const ValueKey('maintenance-current-source'),
              current: true,
            )
          else
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(info.sourceMessage),
            ),
          const Divider(),
          _heading(context, '本地更新记录'),
          if (info.canRefreshSource && info.current != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: OutlinedButton.icon(
                onPressed: _busy ? null : () => _start(),
                icon: const Icon(Icons.cloud_download_outlined),
                label: const Text('刷新远程源码'),
              ),
            ),
          if (info.commits.isEmpty)
            const ListTile(title: Text('暂无本地更新记录'))
          else
            for (final commit in info.commits)
              _commit(
                context,
                commit,
                key: ValueKey('maintenance-history-${commit.sha}'),
                current: commit.sha == info.current?.sha,
              ),
          if (info.canRefreshSource || info.canUpdateSource) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final title = Text(
                    '源码维护作业',
                    style: Theme.of(context).textTheme.titleMedium,
                  );
                  final actions = Wrap(
                    children: [
                      IconButton(
                        tooltip: '查询原请求',
                        onPressed: _busy ? null : _queryOriginal,
                        icon: const Icon(Icons.search),
                      ),
                      IconButton(
                        tooltip: '重新读取作业历史',
                        onPressed: _busy ? null : _readHistory,
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  );
                  return constraints.maxWidth < 600
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            title,
                            Align(
                              alignment: Alignment.centerRight,
                              child: actions,
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            Expanded(child: title),
                            actions,
                          ],
                        );
                },
              ),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_jobsError != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_jobsError!),
              ),
            for (final operation in widget.manager.recovery.operations.where(
              (operation) =>
                  operation.submitted &&
                  !_jobs.any((job) => job.requestId == operation.requestId),
            ))
              ListTile(
                title: const Text('原维护请求'),
                subtitle: Text(operation.requestId),
                onTap: _busy ? null : () => _queryJob(operation.requestId),
              ),
            if (_jobs.isEmpty && !_busy) const ListTile(title: Text('暂无维护作业')),
            for (final job in _jobs) _job(job),
            if (_history case final history?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      tooltip: '上一页作业',
                      onPressed: _busy || history.offset == 0
                          ? null
                          : () => _readHistory(
                              offset: (history.offset - 25).clamp(0, 1000),
                            ),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text(
                      '${history.offset ~/ 25 + 1} / ${(history.total / 25).ceil().clamp(1, 40)}',
                    ),
                    IconButton(
                      tooltip: '下一页作业',
                      onPressed: _busy || !history.hasMore
                          ? null
                          : () => _readHistory(offset: history.offset + 25),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _commit(
    BuildContext context,
    PanelSourceCommit commit, {
    required Key key,
    required bool current,
  }) => ExpansionTile(
    key: key,
    leading: Icon(current ? Icons.check_circle_outline : Icons.commit),
    title: Text(
      commit.subject.isEmpty ? '无提交说明' : commit.subject,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    subtitle: Text('${commit.shortSha}\n${_date(commit.date)}'),
    childrenPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    children: [
      Align(alignment: Alignment.centerLeft, child: SelectableText(commit.sha)),
      if (commit.subject.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(commit.subject),
          ),
        ),
      if (!current && _info?.canUpdateSource == true)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy ? null : () => _start(target: commit.sha),
            icon: const Icon(Icons.swap_horiz),
            label: const Text('切换到此提交'),
          ),
        ),
    ],
  );

  Widget _job(PanelSourceJob job) => ExpansionTile(
    key: ValueKey('source-job-${job.requestId}'),
    leading: Icon(
      job.active
          ? Icons.pending_outlined
          : job.status == 'succeeded'
          ? Icons.check_circle_outline
          : Icons.info_outline,
    ),
    title: Text('${job.action == 'refresh' ? '刷新源码' : '切换源码'} · ${job.label}'),
    subtitle: Text(job.requestId.substring(0, 12)),
    childrenPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: SelectableText(job.requestId),
      ),
      if (job.message.isNotEmpty)
        Align(alignment: Alignment.centerLeft, child: Text(job.message)),
      if (job.resourcesActive)
        const Align(
          alignment: Alignment.centerLeft,
          child: Text('相关命令仍占用源码，请等待原作业释放'),
        ),
      if (job.action == 'update' && job.status == 'succeeded')
        const Align(
          alignment: Alignment.centerLeft,
          child: Text('源码已切换，当前运行版本需重启面板后生效'),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: SelectableText('原提交：${job.expectedHead}'),
      ),
      if (job.target.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: SelectableText('目标提交：${job.target}'),
        ),
      Wrap(
        children: [
          IconButton(
            tooltip: '查询此作业',
            onPressed: _busy ? null : () => _queryJob(job.requestId),
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: '读取作业日志',
            onPressed: _busy ? null : () => _readLog(job),
            icon: const Icon(Icons.receipt_long_outlined),
          ),
        ],
      ),
      for (final event in _logs[job.requestId] ?? job.events)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(event.label),
          subtitle: Text(
            DateTime.fromMillisecondsSinceEpoch(
              event.at * 1000,
            ).toLocal().toString().split('.').first,
          ),
        ),
    ],
  );

  String _date(String value) =>
      DateTime.parse(value).toLocal().toString().split('.').first;
}
