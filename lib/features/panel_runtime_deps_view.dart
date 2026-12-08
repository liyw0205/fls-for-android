import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/panel_environment.dart';
import '../services/panel_api_client.dart';
import '../services/panel_runtime_deps_manager.dart';
import 'panel_environment_recovery.dart';

enum _EnvironmentSection { dependencies, runtimes, history }

class _EnvironmentConfirmation {
  DialogRoute<bool>? _route;

  Future<bool> show({
    required BuildContext context,
    required WidgetBuilder builder,
  }) async {
    if (_route != null) return false;
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<bool>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: builder,
    );
    _route = route;
    final accepted = await navigator.push<bool>(route);
    if (!identical(_route, route)) return false;
    _route = null;
    return accepted == true;
  }

  void close() {
    final route = _route;
    _route = null;
    final navigator = route?.navigator;
    if (route == null || navigator == null) return;
    // Invalidate consent immediately; paused apps may not produce another frame.
    scheduleMicrotask(() {
      if (navigator.mounted && route.isActive) navigator.removeRoute(route);
    });
  }
}

class PanelRuntimeDepsView extends StatefulWidget {
  const PanelRuntimeDepsView({
    super.key,
    required this.manager,
    required this.onUnauthorized,
    this.routesToClose = 1,
  });

  final PanelRuntimeDepsManager manager;
  final Future<void> Function(Object error) onUnauthorized;
  final int routesToClose;

  @override
  State<PanelRuntimeDepsView> createState() => _PanelRuntimeDepsViewState();
}

class _PanelRuntimeDepsViewState extends State<PanelRuntimeDepsView>
    with WidgetsBindingObserver {
  final _packageController = TextEditingController();
  final _searchController = TextEditingController();
  Timer? _searchTimer;
  _EnvironmentSection _section = _EnvironmentSection.dependencies;
  PanelDependencyPage? _packagePage;
  PanelDependencyChecks? _checks;
  List<PanelRuntime> _runtimes = const [];
  PanelInstallHistory? _history;
  String _historyKind = '';
  String _query = '';
  String? _error;
  String? _lastRequestId;
  bool _active = true;
  int _generation = 0;
  bool _packagesLoading = true;
  bool _runtimesLoading = false;
  bool _historyLoading = false;
  bool _checksLoading = false;
  bool _busy = false;
  bool _uncertain = false;
  int _packageRequest = 0;
  final _confirmation = _EnvironmentConfirmation();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadPackages());
  }

  @override
  void dispose() {
    _generation++;
    _confirmation.close();
    WidgetsBinding.instance.removeObserver(this);
    _searchTimer?.cancel();
    _packageController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  bool _current(PanelRuntimeDepsManager manager, int generation) =>
      mounted &&
      _active &&
      identical(manager, widget.manager) &&
      generation == _generation;

  @override
  void didUpdateWidget(covariant PanelRuntimeDepsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      _generation++;
      _confirmation.close();
      _searchTimer?.cancel();
      _packageRequest++;
      _lastRequestId = null;
      _uncertain = false;
      _packagePage = null;
      _checks = null;
      _history = null;
      _runtimes = const [];
      _error = null;
      _busy = false;
      _query = '';
      _packageController.clear();
      _searchController.clear();
      if (_active) unawaited(_loadPackages());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _generation++;
    _confirmation.close();
    _searchTimer?.cancel();
    _packageRequest++;
    setState(() {
      _active = state == AppLifecycleState.resumed;
      _busy = false;
      if (_lastRequestId != null &&
          !widget.manager.actions.dispatchAttempted(_lastRequestId!)) {
        _lastRequestId = null;
        _uncertain = false;
      }
      _checksLoading = false;
      _runtimesLoading = false;
      _historyLoading = false;
    });
    if (_active) unawaited(_refreshSection());
  }

  Future<void> _refreshSection() async {
    switch (_section) {
      case _EnvironmentSection.dependencies:
        await _loadPackages(page: _packagePage?.page ?? 1);
        if (_checks != null) await _loadChecks();
      case _EnvironmentSection.runtimes:
        await _loadRuntimes();
      case _EnvironmentSection.history:
        await _loadHistory();
    }
  }

  Future<void> _loadPackages({int page = 1}) async {
    if (!_active) return;
    final manager = widget.manager, generation = _generation;
    final request = ++_packageRequest;
    setState(() {
      _packagesLoading = true;
      _error = null;
    });
    try {
      final result = await widget.manager.fetchPackages(
        query: _query,
        page: page,
      );
      if (!_current(manager, generation) || request != _packageRequest) return;
      setState(() {
        _packagePage = result;
        _packagesLoading = false;
      });
    } catch (error) {
      if (!_current(manager, generation) || request != _packageRequest) return;
      if (await _handleUnauthorized(error)) return;
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _packagesLoading = false;
      });
    }
  }

  Future<void> _loadRuntimes() async {
    if (!_active) return;
    final manager = widget.manager, generation = _generation;
    setState(() {
      _runtimesLoading = true;
      _error = null;
    });
    try {
      final result = await widget.manager.fetchRuntimes();
      if (!_current(manager, generation)) return;
      setState(() {
        _runtimes = result;
        _runtimesLoading = false;
      });
    } catch (error) {
      if (!_current(manager, generation)) return;
      if (await _handleUnauthorized(error)) return;
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _runtimesLoading = false;
      });
    }
  }

  Future<void> _loadHistory() async {
    if (!_active) return;
    final manager = widget.manager, generation = _generation;
    setState(() {
      _historyLoading = true;
      _error = null;
    });
    try {
      final result = await widget.manager.fetchHistory(kind: _historyKind);
      if (!_current(manager, generation)) return;
      setState(() {
        _history = result;
        _historyLoading = false;
      });
    } catch (error) {
      if (!_current(manager, generation)) return;
      if (await _handleUnauthorized(error)) return;
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _historyLoading = false;
      });
    }
  }

  Future<void> _loadChecks() async {
    if (!_active) return;
    final manager = widget.manager, generation = _generation;
    setState(() {
      _checksLoading = true;
      _error = null;
    });
    try {
      final result = await widget.manager.refreshCoreDependencies();
      if (!_current(manager, generation)) return;
      setState(() {
        _checks = result;
        _checksLoading = false;
      });
    } catch (error) {
      if (!_current(manager, generation)) return;
      if (await _handleUnauthorized(error)) return;
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _checksLoading = false;
      });
    }
  }

  Future<bool> _handleUnauthorized(Object error) async {
    if (error is! PanelApiException || error.statusCode != 401) return false;
    final navigator = Navigator.of(context);
    await widget.onUnauthorized(error);
    if (!mounted) return true;
    for (var index = 0; index < widget.routesToClose; index++) {
      if (!navigator.canPop()) break;
      navigator.pop();
    }
    return true;
  }

  void _searchChanged(String value) {
    _searchTimer?.cancel();
    _searchTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      _query = value.trim();
      unawaited(_loadPackages());
    });
  }

  Future<void> _startInstall({
    required String name,
    required String kind,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty || _busy || _uncertain) return;
    if (kind == 'dependency' &&
        (normalizedName.startsWith('-') ||
            normalizedName.length > 200 ||
            normalizedName.codeUnits.any((unit) => unit < 32 || unit == 127))) {
      setState(() => _error = '依赖需求格式无效');
      return;
    }
    final action = _PendingEnvironmentAction(
      kind: kind,
      operation: 'install',
      name: normalizedName,
      requestId: PanelRuntimeDepsManager.newRequestId(),
    );
    await _submit(action);
  }

  Future<void> _submit(_PendingEnvironmentAction action) async {
    if (!_active || _busy || _uncertain) return;
    final manager = widget.manager, generation = _generation;
    void check() {
      if (!_current(manager, generation)) {
        throw const PanelApiException('页面状态已变化，未提交操作');
      }
    }

    setState(() {
      _busy = true;
      _error = null;
      _lastRequestId = action.requestId;
      _uncertain = true;
    });
    try {
      final job = await _sendAction(action, check);
      if (!_current(manager, generation)) return;
      setState(() {
        _busy = false;
        _uncertain = false;
        if (action.kind == 'dependency' && action.operation == 'install') {
          _packageController.clear();
        }
      });
      await _openJob(
        job.id,
        requestId: manager.actions.usesReceipts(action.requestId) == true
            ? action.requestId
            : null,
      );
    } catch (error) {
      if (!_current(manager, generation)) return;
      if (await _handleUnauthorized(error)) return;
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.toString();
        if (!manager.actions.dispatchAttempted(action.requestId)) {
          _uncertain = false;
          _lastRequestId = null;
        }
      });
    }
  }

  Future<PanelInstallJob> _sendAction(
    _PendingEnvironmentAction action,
    void Function() check,
  ) {
    if (action.kind == 'runtime') {
      return widget.manager.installRuntime(
        action.name,
        requestId: action.requestId,
        beforeDispatch: check,
      );
    }
    if (action.operation == 'uninstall') {
      return widget.manager.uninstallDependency(
        action.name,
        requestId: action.requestId,
        beforeDispatch: check,
      );
    }
    return widget.manager.installDependency(
      action.name,
      requestId: action.requestId,
      beforeDispatch: check,
    );
  }

  Future<void> _confirmUninstall(PanelDependency package) async {
    if (!_active || _busy || _uncertain) return;
    final manager = widget.manager, generation = _generation;
    final confirmed = await _confirmation.show(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('卸载依赖？'),
        scrollable: true,
        content: Text('将从此面板的 Python 环境卸载 ${package.name}。依赖关系中的其他包或脚本可能受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
    if (confirmed != true || !_current(manager, generation)) return;
    await _submit(
      _PendingEnvironmentAction(
        kind: 'dependency',
        operation: 'uninstall',
        name: package.name,
        requestId: PanelRuntimeDepsManager.newRequestId(),
      ),
    );
  }

  Future<void> _openJob(String installId, {String? requestId}) async {
    if (!_active) return;
    final manager = widget.manager, generation = _generation;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelInstallJobView(
          manager: widget.manager,
          installId: installId,
          requestId: requestId,
          onUnauthorized: widget.onUnauthorized,
          routesToClose: widget.routesToClose + 1,
        ),
      ),
    );
    if (!_current(manager, generation)) return;
    await _loadPackages(page: _packagePage?.page ?? 1);
    if (_section == _EnvironmentSection.runtimes) await _loadRuntimes();
    if (_section == _EnvironmentSection.history) await _loadHistory();
  }

  Future<void> _openHistoryJob(PanelInstallJob job) => _openJob(job.id);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('运行环境'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _refreshSection,
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: !_active
          ? const SizedBox.shrink()
          : RefreshIndicator(
              onRefresh: _refreshSection,
              child: CustomScrollView(
                key: ValueKey(_section),
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: SegmentedButton<_EnvironmentSection>(
                              showSelectedIcon: false,
                              style: const ButtonStyle(
                                padding: WidgetStatePropertyAll(
                                  EdgeInsets.symmetric(horizontal: 6),
                                ),
                              ),
                              segments: const [
                                ButtonSegment(
                                  value: _EnvironmentSection.dependencies,
                                  label: Text('依赖'),
                                ),
                                ButtonSegment(
                                  value: _EnvironmentSection.runtimes,
                                  label: Text('运行器'),
                                ),
                                ButtonSegment(
                                  value: _EnvironmentSection.history,
                                  label: Text('历史'),
                                ),
                              ],
                              selected: {_section},
                              onSelectionChanged: (selection) {
                                setState(() => _section = selection.single);
                                switch (selection.single) {
                                  case _EnvironmentSection.dependencies:
                                    unawaited(_loadPackages());
                                  case _EnvironmentSection.runtimes:
                                    unawaited(_loadRuntimes());
                                  case _EnvironmentSection.history:
                                    unawaited(_loadHistory());
                                }
                              },
                            ),
                          ),
                        ),
                        if (_error != null)
                          MaterialBanner(
                            content: Text(_error!),
                            actions: [
                              TextButton(
                                onPressed: _refreshSection,
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                        if (_lastRequestId != null &&
                            widget.manager.actions.usesReceipts(
                                  _lastRequestId!,
                                ) ==
                                true)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: PanelEnvironmentRecovery(
                              manager: widget.manager,
                              requestId: _lastRequestId!,
                              isCurrent: () => mounted && _active,
                              onUnauthorized: widget.onUnauthorized,
                              onReceipt: (receipt) {
                                if (receipt.status != 'unknown') {
                                  setState(() => _uncertain = false);
                                }
                              },
                            ),
                          ),
                        if (_uncertain &&
                            _lastRequestId != null &&
                            widget.manager.actions.usesReceipts(
                                  _lastRequestId!,
                                ) !=
                                true)
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('操作未得到确定结果，请核对当前面板状态。'),
                                TextButton.icon(
                                  onPressed: _busy
                                      ? null
                                      : () => _openJob(_lastRequestId!),
                                  icon: const Icon(Icons.fact_check_outlined),
                                  label: const Text('核对当前作业'),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  ...switch (_section) {
                    _EnvironmentSection.dependencies => _buildDependencies(),
                    _EnvironmentSection.runtimes => _buildRuntimes(),
                    _EnvironmentSection.history => _buildHistory(),
                  },
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              ),
            ),
    );
  }

  List<Widget> _buildDependencies() {
    final page = _packagePage;
    return [
      SliverToBoxAdapter(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      TextField(
                        controller: _packageController,
                        enabled: !_busy && !_uncertain,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: '依赖包名',
                          hintText: 'requests',
                          prefixIcon: Icon(Icons.extension_outlined),
                        ),
                        onSubmitted: (value) =>
                            _startInstall(name: value, kind: 'dependency'),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _busy || _uncertain
                                  ? null
                                  : () => _startInstall(
                                      name: _packageController.text,
                                      kind: 'dependency',
                                    ),
                              icon: _busy
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.download),
                              label: const Text('安装依赖'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: '检测核心依赖',
                            onPressed: _checksLoading ? null : _loadChecks,
                            icon: _checksLoading
                                ? const SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.fact_check_outlined),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_checks != null) _buildChecks(_checks!),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: '搜索已安装依赖',
                  hintMaxLines: 2,
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          onPressed: () {
                            _searchController.clear();
                            _searchChanged('');
                          },
                          icon: const Icon(Icons.close),
                        ),
                  isDense: true,
                ),
                onChanged: _searchChanged,
              ),
            ),
          ],
        ),
      ),
      if (_packagesLoading && page == null)
        const SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: CircularProgressIndicator()),
        )
      else if (page == null || page.items.isEmpty)
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: Text(_query.isEmpty ? '暂无已安装依赖' : '没有匹配的依赖')),
        )
      else
        SliverList.separated(
          itemCount: page.items.length + 1,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  '${page.total} 个依赖',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              );
            }
            final package = page.items[index - 1];
            return ListTile(
              title: Text(package.name),
              subtitle: Text('版本 ${package.version}'),
              trailing: IconButton(
                tooltip: '卸载 ${package.name}',
                onPressed: _busy || _uncertain
                    ? null
                    : () => _confirmUninstall(package),
                icon: const Icon(Icons.delete_outline),
              ),
            );
          },
        ),
      if (page != null && page.pages > 1)
        SliverToBoxAdapter(
          child: _DependencyPageControls(
            page: page.page,
            pages: page.pages,
            onPage: (value) => _loadPackages(page: value),
          ),
        ),
    ];
  }

  Widget _buildChecks(PanelDependencyChecks checks) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              const Text('核心依赖检测'),
              Text(checks.time, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 6),
          for (final entry in checks.packages.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      entry.value.startsWith('不可用')
                          ? Icons.error_outline
                          : Icons.check_circle_outline,
                      size: 20,
                      color: entry.value.startsWith('不可用')
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(context).colorScheme.tertiary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text('${entry.key} · ${entry.value}')),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildRuntimes() {
    if (_runtimesLoading && _runtimes.isEmpty) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_runtimes.isEmpty) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: Text('未读取到运行器状态')),
        ),
      ];
    }
    return [
      SliverList.separated(
        itemCount: _runtimes.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final runtime = _runtimes[index];
          final available = runtime.status == 'available';
          final statusLabel = switch (runtime.status) {
            'available' => '已安装',
            'missing' => '未安装',
            'timeout' => '检测超时',
            _ => '检测失败',
          };
          return ListTile(
            title: Text(runtime.name),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(statusLabel),
                Text(
                  [
                    runtime.suffix,
                    if (available && runtime.version.isNotEmpty)
                      runtime.version,
                    if (!available && runtime.detail.isNotEmpty) runtime.detail,
                    if (!runtime.installable && runtime.installError.isNotEmpty)
                      runtime.installError,
                  ].join(' · '),
                ),
              ],
            ),
            leading: Icon(
              available ? Icons.check_circle_outline : Icons.terminal,
              color: available
                  ? Theme.of(context).colorScheme.tertiary
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            trailing: available
                ? null
                : runtime.installable
                ? IconButton(
                    tooltip: '安装${runtime.name}',
                    onPressed: _busy || _uncertain
                        ? null
                        : () =>
                              _startInstall(name: runtime.key, kind: 'runtime'),
                    icon: const Icon(Icons.download),
                  )
                : const Icon(Icons.block_outlined),
          );
        },
      ),
    ];
  }

  List<Widget> _buildHistory() {
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              style: const ButtonStyle(
                padding: WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 6),
                ),
              ),
              segments: const [
                ButtonSegment(value: '', label: Text('全部')),
                ButtonSegment(value: 'dependency', label: Text('依赖')),
                ButtonSegment(value: 'runtime', label: Text('运行器')),
              ],
              selected: {_historyKind},
              onSelectionChanged: (values) {
                setState(() => _historyKind = values.single);
                unawaited(_loadHistory());
              },
            ),
          ),
        ),
      ),
      if (_historyLoading && _history == null)
        const SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: CircularProgressIndicator()),
        )
      else if (_history == null || _history!.items.isEmpty)
        const SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: Text('暂无安装历史')),
        )
      else
        SliverList.separated(
          itemCount: _history!.items.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final job = _history!.items[index];
            return ListTile(
              title: Text(_jobTitle(job)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      job.statusLabel,
                      if (job.cancelStatusLabel.isNotEmpty)
                        job.cancelStatusLabel,
                      if (job.updatedAt.isNotEmpty) job.updatedAt,
                      if (job.error.isNotEmpty) job.error,
                      if (job.retryConfirmationRequired) '需确认原进程已停止',
                    ].join(' · '),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  _InstallRelations(
                    job: job,
                    onOpen: _busy || !_active
                        ? null
                        : (relation) => _openJob(relation.id),
                  ),
                ],
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openHistoryJob(job),
            );
          },
        ),
    ];
  }

  String _jobTitle(PanelInstallJob job) {
    final kind = job.kind == 'runtime' ? '运行器' : '依赖';
    final operation = job.operation == 'uninstall' ? '卸载' : '安装';
    return '$kind$operation · ${job.package}';
  }
}

class _PendingEnvironmentAction {
  const _PendingEnvironmentAction({
    required this.kind,
    required this.operation,
    required this.name,
    required this.requestId,
  });

  final String kind;
  final String operation;
  final String name;
  final String requestId;
}

class _InstallRelations extends StatelessWidget {
  const _InstallRelations({required this.job, required this.onOpen});

  final PanelInstallJob job;
  final ValueChanged<PanelInstallRelation>? onOpen;

  @override
  Widget build(BuildContext context) {
    if (job.retryRelationDiagnostic.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          job.retryRelationDiagnostic,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final relation in job.retryRelations)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton.icon(
                  onPressed: onOpen == null ? null : () => onOpen!(relation),
                  icon: const Icon(Icons.open_in_new),
                  label: Text(relation.label),
                ),
                Text('${relation.id} · ${relation.statusLabel}'),
                if (relation.returnCode != null)
                  Text('退出码 ${relation.returnCode}'),
                if (relation.error.isNotEmpty) Text(relation.error),
              ],
            ),
          ),
      ],
    );
  }
}

class _DependencyPageControls extends StatelessWidget {
  const _DependencyPageControls({
    required this.page,
    required this.pages,
    required this.onPage,
  });

  final int page;
  final int pages;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          tooltip: '上一页',
          onPressed: page > 1 ? () => onPage(page - 1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Text('$page / $pages'),
        IconButton(
          tooltip: '下一页',
          onPressed: page < pages ? () => onPage(page + 1) : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    ),
  );
}

class PanelInstallJobView extends StatefulWidget {
  const PanelInstallJobView({
    super.key,
    required this.manager,
    required this.installId,
    this.requestId,
    this.expectedInstallation,
    required this.onUnauthorized,
    this.routesToClose = 1,
  });

  final PanelRuntimeDepsManager manager;
  final String installId;
  final String? requestId;
  final String? expectedInstallation;
  final Future<void> Function(Object error) onUnauthorized;
  final int routesToClose;

  @override
  State<PanelInstallJobView> createState() => _PanelInstallJobViewState();
}

class _PanelInstallJobViewState extends State<PanelInstallJobView>
    with WidgetsBindingObserver {
  final _logController = ScrollController();
  final _confirmation = _EnvironmentConfirmation();
  Timer? _pollTimer;
  String _installId = '';
  String? _pendingCancelId;
  String? _pendingRetryId;
  String? _pendingConfirmId;
  String? _installation;
  final _requests = <String>{};
  bool _active = true;
  int _generation = 0;
  PanelInstallJob? _job;
  String? _error;
  bool _loading = true;
  bool _busy = false;
  bool _followLog = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _installId = widget.installId;
    _installation = widget.expectedInstallation;
    if (widget.requestId != null) _requests.add(widget.requestId!);
    _logController.addListener(_trackLogPosition);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _generation++;
    _confirmation.close();
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _logController
      ..removeListener(_trackLogPosition)
      ..dispose();
    super.dispose();
  }

  bool _current(PanelRuntimeDepsManager manager, int generation) =>
      mounted &&
      _active &&
      identical(manager, widget.manager) &&
      generation == _generation;

  @override
  void didUpdateWidget(covariant PanelInstallJobView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.installId != widget.installId ||
        oldWidget.expectedInstallation != widget.expectedInstallation ||
        oldWidget.requestId != widget.requestId) {
      _generation++;
      _confirmation.close();
      _stopPolling();
      _installId = widget.installId;
      _installation = widget.expectedInstallation;
      _pendingCancelId = null;
      _pendingRetryId = null;
      _pendingConfirmId = null;
      _requests.clear();
      if (widget.requestId != null) _requests.add(widget.requestId!);
      _job = null;
      _error = null;
      _busy = false;
      _loading = false;
      if (_active) unawaited(_refresh());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _generation++;
    _confirmation.close();
    _stopPolling();
    setState(() {
      _forgetUndispatchedActions();
      _active = state == AppLifecycleState.resumed;
      _busy = false;
      _loading = false;
      _job = null;
    });
    if (_active) unawaited(_refresh());
  }

  void _forgetUndispatchedActions() {
    for (final id in [_pendingCancelId, _pendingRetryId, _pendingConfirmId]) {
      if (id == null || widget.manager.actions.dispatchAttempted(id)) continue;
      _requests.remove(id);
      if (_pendingCancelId == id) _pendingCancelId = null;
      if (_pendingRetryId == id) _pendingRetryId = null;
      if (_pendingConfirmId == id) _pendingConfirmId = null;
    }
  }

  void _trackLogPosition() {
    if (!_logController.hasClients) return;
    _followLog =
        _logController.position.maxScrollExtent -
            _logController.position.pixels <
        56;
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_refresh(quiet: true));
    });
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> _openRelation(PanelInstallRelation relation) async {
    if (!_active ||
        _busy ||
        _loading ||
        _job?.retryRelations.contains(relation) != true ||
        _job!.retryRelationDiagnostic.isNotEmpty) {
      return;
    }
    final manager = widget.manager, generation = _generation;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelInstallJobView(
          manager: manager,
          installId: relation.id,
          expectedInstallation: _installation,
          onUnauthorized: widget.onUnauthorized,
          routesToClose: widget.routesToClose + 1,
        ),
      ),
    );
    if (_current(manager, generation)) await _refresh();
  }

  Future<void> _refresh({bool quiet = false}) async {
    if (!_active || _busy || (_loading && quiet)) return;
    final manager = widget.manager, generation = _generation;
    void check() {
      if (!_current(manager, generation)) {
        throw const PanelApiException('页面状态已变化，已忽略迟到响应');
      }
    }

    setState(() {
      if (!quiet) _loading = true;
      _error = null;
    });
    try {
      if (_installation == null && manager.actions.api.actionStore != null) {
        final installation = await manager.actions.api
            .fetchInstallationIdentity();
        check();
        _installation = installation;
      }
      final result = await manager.fetchInstall(
        _installId,
        expectedInstallation: _installation,
        beforeAcceptResponse: check,
      );
      check();
      if (result.id != _installId) throw const FormatException('当前安装作业标识不匹配');
      setState(() {
        _job = result;
        _loading = false;
      });
      if (result.running ||
          result.receiptPending ||
          result.cancelStatus == 'requested') {
        _startPolling();
      } else {
        _stopPolling();
      }
      if (_followLog && _logController.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_logController.hasClients && _followLog) {
            _logController.jumpTo(_logController.position.maxScrollExtent);
          }
        });
      }
    } catch (error) {
      if (!_current(manager, generation)) return;
      if (await _handleUnauthorized(error)) return;
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<bool> _handleUnauthorized(Object error) async {
    if (error is! PanelApiException || error.statusCode != 401) return false;
    final navigator = Navigator.of(context);
    await widget.onUnauthorized(error);
    if (!mounted) return true;
    for (var index = 0; index < widget.routesToClose; index++) {
      if (!navigator.canPop()) break;
      navigator.pop();
    }
    return true;
  }

  Future<void> _cancel() async {
    final job = _job;
    if (job == null ||
        !job.running ||
        _busy ||
        !_active ||
        _pendingCancelId != null) {
      return;
    }
    final manager = widget.manager, generation = _generation;
    final confirmed = await _confirmation.show(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('取消安装？'),
        scrollable: true,
        content: Text(
          '将请求面板终止${job.operation == 'uninstall' ? '卸载' : '安装'} ${job.package}。软件包管理器可能已完成部分修改，取消后请刷新环境状态。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('继续运行'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('请求取消'),
          ),
        ],
      ),
    );
    if (confirmed != true || !_current(manager, generation)) return;
    final requestId = PanelRuntimeDepsManager.newRequestId();
    _pendingCancelId = requestId;
    await _runJobAction(
      requestId,
      (check) => manager.cancel(
        _installId,
        requestId,
        beforeDispatch: check,
        expectedInstallation: _installation,
      ),
    );
  }

  Future<void> _confirmRetrySafety() async {
    final job = _job;
    if (job == null ||
        !job.retryConfirmationRequired ||
        _busy ||
        !_active ||
        _pendingConfirmId != null) {
      return;
    }
    final manager = widget.manager, generation = _generation;
    final confirmed = await _confirmation.show(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('确认原进程已停止'),
        scrollable: true,
        content: const Text(
          '面板重启后无法确认原进程状态。请先在服务器确认此安装/卸载进程已经停止；否则可能同时修改同一 Python 环境。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('我已确认进程停止'),
          ),
        ],
      ),
    );
    if (confirmed != true || !_current(manager, generation)) return;
    final requestId = PanelRuntimeDepsManager.newRequestId();
    _pendingConfirmId = requestId;
    await _runJobAction(
      requestId,
      (check) => manager.confirmRetrySafety(
        _installId,
        requestId: requestId,
        beforeDispatch: check,
        expectedInstallation: _installation,
      ),
    );
  }

  Future<void> _retry() async {
    final job = _job;
    if (job == null ||
        !job.canRetry ||
        _busy ||
        !_active ||
        _pendingRetryId != null) {
      return;
    }
    final manager = widget.manager, generation = _generation;
    final confirmed = await _confirmation.show(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(job.operation == 'uninstall' ? '重试卸载？' : '重试安装？'),
        scrollable: true,
        content: Text(
          '将对 ${job.package} 再次执行${job.operation == 'uninstall' ? '卸载' : '安装'}。请先检查上一次日志，避免覆盖仍在进行的包管理操作。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认重试'),
          ),
        ],
      ),
    );
    if (confirmed != true || !_current(manager, generation)) return;
    final retryId = PanelRuntimeDepsManager.newRequestId();
    _pendingRetryId = retryId;
    await _runJobAction(
      retryId,
      (check) => manager.retry(
        _installId,
        retryId,
        beforeDispatch: check,
        expectedInstallation: _installation,
      ),
    );
  }

  Future<void> _runJobAction(
    String requestId,
    Future<PanelInstallJob> Function(void Function()) action,
  ) async {
    _generation++;
    final manager = widget.manager, generation = _generation;
    _stopPolling();
    void check() {
      if (!_current(manager, generation)) {
        throw const PanelApiException('页面状态已变化，未提交操作');
      }
    }

    setState(() {
      _busy = true;
      _loading = false;
      _error = null;
      _requests.add(requestId);
    });
    try {
      final result = await action(check);
      check();
      setState(() {
        _job = result;
        _installId = result.id;
        _pendingRetryId = null;
        _pendingCancelId = null;
        _pendingConfirmId = null;
        _busy = false;
      });
      await _refresh(quiet: true);
    } catch (error) {
      if (!_current(manager, generation)) return;
      if (await _handleUnauthorized(error)) return;
      if (!_current(manager, generation)) return;
      setState(() {
        _error = error.toString();
        if (!manager.actions.dispatchAttempted(requestId)) {
          _requests.remove(requestId);
          if (_pendingCancelId == requestId) _pendingCancelId = null;
          if (_pendingRetryId == requestId) _pendingRetryId = null;
          if (_pendingConfirmId == requestId) _pendingConfirmId = null;
        }
      });
    } finally {
      if (_current(manager, generation)) setState(() => _busy = false);
    }
  }

  Future<void> _queryLegacyAction(String requestId, {required bool retry}) {
    final manager = widget.manager;
    return _runJobAction(
      requestId,
      (check) => retry
          ? manager.fetchRetryStatus(
              _installId,
              requestId,
              expectedInstallation: _installation,
              beforeAcceptResponse: check,
            )
          : manager.fetchCancelStatus(
              _installId,
              requestId,
              expectedInstallation: _installation,
              beforeAcceptResponse: check,
            ),
    );
  }

  Future<void> _copyLog() async {
    final log = _job?.log ?? '';
    if (log.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: log));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('日志已复制')));
  }

  @override
  Widget build(BuildContext context) {
    final job = _job;
    final title = job == null
        ? '作业状态'
        : '${job.kind == 'runtime' ? '运行器' : '依赖'}${job.operation == 'uninstall' ? '卸载' : '安装'}';
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(
            tooltip: '刷新状态与日志',
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: '复制日志',
            onPressed: job?.log.isNotEmpty == true ? _copyLog : null,
            icon: const Icon(Icons.copy_outlined),
          ),
        ],
      ),
      body: !_active
          ? const SizedBox.shrink()
          : _loading && job == null
          ? const Center(child: CircularProgressIndicator())
          : _buildBody(job),
    );
  }

  Widget _buildBody(PanelInstallJob? job) {
    return Column(
      children: [
        if (_loading || job?.running == true)
          const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              if (_error != null)
                MaterialBanner(
                  content: Text(_error!),
                  actions: [
                    TextButton(
                      onPressed: _busy ? null : () => _refresh(),
                      child: const Text('重试查询'),
                    ),
                  ],
                ),
              if (_pendingCancelId != null &&
                  widget.manager.actions.usesReceipts(_pendingCancelId!) ==
                      false)
                TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () =>
                            _queryLegacyAction(_pendingCancelId!, retry: false),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('核对旧版取消请求'),
                ),
              if (_pendingRetryId != null &&
                  widget.manager.actions.usesReceipts(_pendingRetryId!) ==
                      false)
                TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _queryLegacyAction(_pendingRetryId!, retry: true),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('核对旧版重试请求'),
                ),
              for (final requestId in _requests)
                if (widget.manager.actions.usesReceipts(requestId) == true ||
                    requestId == widget.requestId)
                  PanelEnvironmentRecovery(
                    key: ValueKey(requestId),
                    manager: widget.manager,
                    requestId: requestId,
                    expectedInstallation: _installation,
                    isCurrent: () => mounted && _active,
                    onUnauthorized: widget.onUnauthorized,
                    onReceipt: (receipt) {
                      if (receipt.status == 'unknown') return;
                      setState(() {
                        if (_pendingCancelId == requestId) {
                          _pendingCancelId = null;
                        }
                        if (_pendingRetryId == requestId) {
                          _pendingRetryId = null;
                        }
                        if (_pendingConfirmId == requestId) {
                          _pendingConfirmId = null;
                        }
                      });
                    },
                  ),
              if (job == null)
                const Text('尚未读取到此作业')
              else ...[
                const Text('当前作业'),
                Text(
                  job.package.isEmpty ? '未知项目' : job.package,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Text(job.statusLabel),
                if (job.returnCode != null) Text('退出码 ${job.returnCode}'),
                if (job.cancelStatusLabel.isNotEmpty)
                  Text(job.cancelStatusLabel),
                if (job.receiptPending)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text('作业状态回执尚未保存。页面会继续查询，不能重复提交新的操作。'),
                  ),
                if (job.error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      job.error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (job.retryConfirmationRequired)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      '面板重启后无法确认原进程结果。确认服务器进程已停止后，才可进行安全恢复。',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                _InstallRelations(
                  job: job,
                  onOpen: _busy || _loading ? null : _openRelation,
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (job.running)
                      OutlinedButton.icon(
                        onPressed: _busy || _pendingCancelId != null
                            ? null
                            : _cancel,
                        icon: const Icon(Icons.stop_circle_outlined),
                        label: const Text('取消作业'),
                      ),
                    if (job.retryConfirmationRequired)
                      FilledButton.tonalIcon(
                        onPressed: _busy || _pendingConfirmId != null
                            ? null
                            : _confirmRetrySafety,
                        icon: const Icon(Icons.fact_check_outlined),
                        label: const Text('确认进程已停止'),
                      ),
                    if (job.canRetry)
                      FilledButton.tonalIcon(
                        onPressed: _busy || _pendingRetryId != null
                            ? null
                            : _retry,
                        icon: const Icon(Icons.replay),
                        label: const Text('明确重试'),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    const Expanded(child: Text('执行日志')),
                    IconButton(
                      tooltip: _followLog ? '暂停自动跟随' : '继续自动跟随',
                      onPressed: () => setState(() => _followLog = !_followLog),
                      icon: Icon(
                        _followLog ? Icons.vertical_align_bottom : Icons.pause,
                      ),
                    ),
                  ],
                ),
                Container(
                  constraints: const BoxConstraints(minHeight: 220),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: SingleChildScrollView(
                    controller: _logController,
                    child: SelectableText(
                      job.log.isEmpty ? '暂无日志' : job.log,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '作业 ID：$_installId',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
