import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_maintenance.dart';
import '../services/panel_api_client.dart';
import '../services/panel_maintenance_manager.dart';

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant PanelMaintenanceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manager, widget.manager)) unawaited(_load());
  }

  @override
  void dispose() {
    _request++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final obscured = state != AppLifecycleState.resumed;
    _request++;
    setState(() {
      _obscured = obscured;
      _info = null;
      _error = null;
    });
    if (!obscured) unawaited(_load());
  }

  Future<void> _load() async {
    if (_obscured) return;
    final request = ++_request;
    setState(() {
      _loading = true;
      _info = null;
      _error = null;
    });
    try {
      final info = await widget.manager.fetchInfo();
      if (!mounted || request != _request) return;
      setState(() {
        _info = info;
        _loading = false;
      });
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

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('服务端维护'),
      actions: [
        IconButton(
          tooltip: '重新读取服务端信息',
          onPressed: _loading || _obscured ? null : _load,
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
            title: const Text('启动时间'),
            subtitle: Text(_date(info.startedAt)),
          ),
          ListTile(
            title: const Text('Python'),
            subtitle: Text(info.pythonVersion),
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
    ],
  );

  String _date(String value) =>
      DateTime.parse(value).toLocal().toString().split('.').first;
}
