import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_online_script.dart';
import '../services/panel_api_client.dart';
import '../services/panel_online_scripts_manager.dart';
import '../services/panel_action_recovery.dart';
import 'panel_action_recovery_view.dart';
import 'panel_online_source_operation_view.dart';
import 'panel_online_task_operation_view.dart';

class PanelOnlineScriptAdminView extends StatelessWidget {
  const PanelOnlineScriptAdminView({
    super.key,
    required this.manager,
    required this.onUnauthorized,
  });

  final PanelOnlineScriptsManager manager;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('脚本源管理'),
        actions: [
          if (manager.api.actionStore != null)
            IconButton(
              tooltip: '操作记录',
              icon: const Icon(Icons.history),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => PanelActionRecoveryView(
                    manager: PanelActionRecoveryManager(
                      manager.api,
                      manager.api.actionStore!,
                    ),
                    onUnauthorized: onUnauthorized,
                  ),
                ),
              ),
            ),
        ],
        bottom: const TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: '源同步', icon: Icon(Icons.sync)),
            Tab(text: '源 JSON', icon: Icon(Icons.data_object)),
            Tab(text: '任务记录', icon: Icon(Icons.playlist_add_check)),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          _RefreshTab(manager: manager, onUnauthorized: onUnauthorized),
          PanelOnlineScriptSourceEditorView(
            manager: manager,
            onUnauthorized: onUnauthorized,
          ),
          PanelOnlineScriptTaskHistoryView(
            manager: manager,
            onUnauthorized: onUnauthorized,
          ),
        ],
      ),
    ),
  );
}

class _RefreshTab extends StatefulWidget {
  const _RefreshTab({required this.manager, required this.onUnauthorized});

  final PanelOnlineScriptsManager manager;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<_RefreshTab> createState() => _RefreshTabState();
}

class _RefreshTabState extends State<_RefreshTab> with WidgetsBindingObserver {
  List<Map<String, dynamic>> _proxies = const [];
  List<Map<String, dynamic>> _history = const [];
  String _proxyId = '';
  String? _error;
  bool _loading = true;
  bool _submitting = false;
  String? _pendingRefreshId;
  int _readGeneration = 0;
  bool _active = true;
  TabController? _tabs;
  Animation<double>? _coverAnimation;

  @override
  void didUpdateWidget(covariant _RefreshTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      _readGeneration++;
      oldWidget.manager.invalidateSourceOperations();
      _pendingRefreshId = null;
      _submitting = false;
      unawaited(_load());
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = DefaultTabController.maybeOf(context);
    if (tabs != _tabs) {
      _tabs?.removeListener(_tabChanged);
      _tabs = tabs;
      tabs?.addListener(_tabChanged);
    }
    final animation = ModalRoute.of(context)?.secondaryAnimation;
    if (animation != _coverAnimation) {
      _coverAnimation?.removeStatusListener(_covered);
      _coverAnimation = animation;
      animation?.addStatusListener(_covered);
    }
  }

  void _covered(AnimationStatus status) {
    if (status == AnimationStatus.forward) {
      _readGeneration++;
      _loading = false;
    }
  }

  void _tabChanged() {
    _readGeneration++;
    if (_tabs?.index == 0 && !_tabs!.indexIsChanging && !_submitting) {
      unawaited(_load());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _readGeneration++;
    setState(() {
      _active = state == AppLifecycleState.resumed;
      _loading = false;
      _error = null;
    });
  }

  @override
  void dispose() {
    _readGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    _tabs?.removeListener(_tabChanged);
    _coverAnimation?.removeStatusListener(_covered);
    super.dispose();
  }

  Future<void> _load() async {
    final manager = widget.manager, generation = ++_readGeneration;
    bool current() =>
        mounted &&
        _active &&
        manager == widget.manager &&
        generation == _readGeneration &&
        ModalRoute.of(context)?.isCurrent != false &&
        (_tabs == null || _tabs!.index == 0);
    void check() {
      if (!current()) throw const PanelApiException('源管理页面已变化，已忽略迟到响应');
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final values = await Future.wait([
        manager.fetchRefreshOptions(beforeAcceptResponse: check),
        manager.fetchRefreshHistory(limit: 10, beforeAcceptResponse: check),
      ]);
      final proxyPayload = values[0];
      final historyPayload = values[1];
      if (!current()) return;
      setState(() {
        _proxies = _maps(proxyPayload['proxies']);
        _history = _maps(historyPayload['items']);
        if (!_proxies.any((item) => item['id'] == _proxyId)) {
          _proxyId = _proxies.isEmpty ? '' : '${_proxies.first['id'] ?? ''}';
        }
        _loading = false;
      });
    } catch (error) {
      if (!current()) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await _expire(error, routesToClose: 1);
        return;
      }
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _start() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final manager = widget.manager;
    final previous = _pendingRefreshId;
    final requestId = previous ?? PanelOnlineScriptsManager.newRequestId();
    _pendingRefreshId = requestId;
    final proxyId = _proxyId;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PanelOnlineSourceOperationView(
            manager: manager,
            requestId: requestId,
            onUnauthorized: widget.onUnauthorized,
            submit: previous != null
                ? null
                : (check) => manager.startRefresh(
                    requestId: requestId,
                    proxyId: proxyId,
                    beforeDispatch: check,
                  ),
            currentViewBuilder: (_) => PanelOnlineScriptRefreshView(
              manager: manager,
              requestId: requestId,
              onUnauthorized: widget.onUnauthorized,
            ),
          ),
        ),
      );
      if (!mounted || manager != widget.manager) return;
      final receipt = manager.sourceReceiptFor(requestId);
      if (receipt != null && receipt.status != 'unknown' ||
          previous == null && !manager.sourceDispatchAttempted(requestId)) {
        _pendingRefreshId = null;
      }
    } finally {
      if (mounted && manager == widget.manager) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<void> _open(Map<String, dynamic> item) async {
    final requestId = item['request_id']?.toString() ?? '';
    if (!_validRequestId(requestId)) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelOnlineScriptRefreshView(
          manager: widget.manager,
          requestId: requestId,
          onUnauthorized: widget.onUnauthorized,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _expire(Object error, {required int routesToClose}) async {
    final navigator = Navigator.of(context);
    await widget.onUnauthorized(error);
    for (var index = 0; index < routesToClose && navigator.canPop(); index++) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) => !_active
      ? const SizedBox.shrink()
      : CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                children: [
                  if (_error != null)
                    MaterialBanner(
                      content: Text(_error!),
                      actions: [
                        TextButton(onPressed: _load, child: const Text('重试')),
                      ],
                    ),
                  if (_loading) const LinearProgressIndicator(minHeight: 2),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_proxies.isNotEmpty)
                          DropdownButtonFormField<String>(
                            initialValue: _proxyId,
                            isExpanded: true,
                            itemHeight: null,
                            decoration: const InputDecoration(
                              labelText: '刷新代理',
                            ),
                            selectedItemBuilder: (_) => _proxies
                                .map(
                                  (proxy) => Text(
                                    '${proxy['name'] ?? '未命名代理'}${proxy['type'] == null || proxy['type'] == '' ? '' : ' · ${proxy['type']}'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                )
                                .toList(),
                            items: _proxies
                                .map(
                                  (proxy) => DropdownMenuItem(
                                    value: '${proxy['id'] ?? ''}',
                                    child: Text(
                                      '${proxy['name'] ?? '未命名代理'}${proxy['type'] == null || proxy['type'] == '' ? '' : ' · ${proxy['type']}'}',
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) =>
                                setState(() => _proxyId = value ?? ''),
                          )
                        else
                          const Text('未配置启用的代理，将使用直连。'),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _loading || _submitting ? null : _start,
                          icon: _submitting
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.sync),
                          label: Text(
                            _submitting
                                ? '正在提交'
                                : _pendingRefreshId != null
                                ? '查询原操作结果'
                                : '同步脚本源',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '最近同步',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          tooltip: '刷新历史',
                          onPressed: _loading ? null : _load,
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_history.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: Text('暂无同步记录')),
                ),
              )
            else
              SliverList.separated(
                itemCount: _history.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final item = _history[index];
                  final status = item['status']?.toString() ?? '未知';
                  final running = item['running'] == true;
                  return ListTile(
                    leading: Icon(
                      running ? Icons.sync : Icons.history,
                      color: running
                          ? Theme.of(context).colorScheme.primary
                          : null,
                    ),
                    title: Text(panelOnlineScriptStatusLabel(status)),
                    subtitle: Text(
                      [
                        item['updated_at']?.toString() ?? '',
                        PanelOnlineScriptsManager.sanitizeDiagnostic(
                          item['error']?.toString() ?? '',
                        ),
                      ].where((value) => value.isNotEmpty).join('\n'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _open(item),
                  );
                },
              ),
          ],
        );

  List<Map<String, dynamic>> _maps(Object? value) => value is List
      ? value.whereType<Map>().map(Map<String, dynamic>.from).toList()
      : const [];
}

class PanelOnlineScriptRefreshView extends StatefulWidget {
  const PanelOnlineScriptRefreshView({
    super.key,
    required this.manager,
    required this.requestId,
    required this.onUnauthorized,
  });

  final PanelOnlineScriptsManager manager;
  final String requestId;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelOnlineScriptRefreshView> createState() => _RefreshJobViewState();
}

class _RefreshJobViewState extends State<PanelOnlineScriptRefreshView>
    with WidgetsBindingObserver {
  Timer? _timer;
  Map<String, dynamic>? _state;
  String _log = '';
  String? _error;
  bool _busy = false;
  bool _trusted = false;
  bool _querying = false;
  int _generation = 0;
  int _failureOffset = 0;
  List<Map> _failures = const [];
  String? _pendingRetryId;
  String? _pendingSourceId;
  final Map<String, String> _pendingTasks = {};
  final Map<String, String> _pendingTaskActions = {};
  bool _visible = true;
  Animation<double>? _coverAnimation;

  bool get _active => _state?['active'] == true || _state?['running'] == true;
  bool get _canAct =>
      _visible &&
      !_busy &&
      !_querying &&
      _trusted &&
      !_active &&
      _pendingSourceId == null &&
      ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_poll());
    });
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
      _timer?.cancel();
      _querying = false;
    }
  }

  @override
  void didUpdateWidget(covariant PanelOnlineScriptRefreshView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.requestId != widget.requestId) {
      oldWidget.manager.invalidateSourceOperations();
      _generation++;
      _timer?.cancel();
      _state = null;
      _log = '';
      _trusted = false;
      _busy = false;
      _querying = false;
      _pendingSourceId = null;
      _pendingRetryId = null;
      _pendingTasks.clear();
      _pendingTaskActions.clear();
      oldWidget.manager.invalidateTaskOperations();
      unawaited(_poll());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _generation++;
    _timer?.cancel();
    setState(() {
      _visible = state == AppLifecycleState.resumed;
      _trusted = false;
      _querying = false;
      _log = '';
      _state = null;
      _failures = const [];
      _error = null;
    });
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    _coverAnimation?.removeStatusListener(_covered);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _poll({int? failureOffset}) async {
    if (!_visible || _busy || ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    _timer?.cancel();
    final generation = ++_generation;
    final manager = widget.manager;
    bool current() =>
        mounted &&
        _visible &&
        generation == _generation &&
        manager == widget.manager &&
        ModalRoute.of(context)?.isCurrent != false;
    void check() {
      if (!current()) throw const PanelApiException('刷新页面已变化，已忽略迟到响应');
    }

    setState(() {
      _querying = true;
      _trusted = false;
    });
    try {
      final state = await manager.fetchRefreshState(
        widget.requestId,
        beforeAcceptResponse: check,
      );
      if (!current()) return;
      String log = _log;
      try {
        log = await manager.fetchRefreshLog(
          widget.requestId,
          beforeAcceptResponse: check,
        );
      } on PanelApiException catch (error) {
        if (error.statusCode == 401) rethrow;
      }
      if (!current()) return;
      var offset = failureOffset ?? _failureOffset;
      final total = state['task_link_failure_count'];
      if (total is int && offset >= total) offset = 0;
      var failures = state['task_link_failures'];
      if (offset > 0) {
        final page = await manager.fetchRefreshTaskLinkFailures(
          widget.requestId,
          offset: offset,
          beforeAcceptResponse: check,
        );
        if (page['digest'] != state['task_link_failure_digest'] ||
            page['total'] != total) {
          throw const FormatException('失败项已变化，请重新读取第一页。');
        }
        failures = page['items'];
      }
      if (!current()) return;
      setState(() {
        _state = state;
        _log = log;
        _error = null;
        _trusted = true;
        _querying = false;
        _failureOffset = offset;
        _failures = failures is List
            ? failures.whereType<Map>().toList()
            : const [];
      });
      if (state['running'] == true || state['active'] == true) {
        _timer = Timer(const Duration(seconds: 2), _poll);
      }
    } catch (error) {
      if (!current()) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await widget.onUnauthorized(error);
        if (mounted) Navigator.of(context).pop();
        return;
      }
      setState(() {
        _error = error.toString();
        _querying = false;
        _trusted = false;
      });
      _timer = Timer(const Duration(seconds: 5), _poll);
    }
  }

  Future<void> _action(String action) async {
    if (!_canAct) return;
    final manager = widget.manager;
    final id = PanelOnlineScriptsManager.newRequestId();
    await _sourceOperation(
      id,
      submit: (check) => action == 'recover'
          ? manager.recoverRefresh(
              widget.requestId,
              requestId: id,
              beforeDispatch: check,
            )
          : manager.confirmRefresh(
              widget.requestId,
              requestId: id,
              beforeDispatch: check,
            ),
    );
  }

  Future<void> _sourceOperation(
    String id, {
    Future<Map<String, dynamic>> Function(void Function())? submit,
    String? currentId,
  }) async {
    final manager = widget.manager;
    _timer?.cancel();
    _generation++;
    setState(() {
      _busy = true;
      _trusted = false;
      _pendingSourceId = id;
    });
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelOnlineSourceOperationView(
          manager: manager,
          requestId: id,
          onUnauthorized: widget.onUnauthorized,
          submit: submit,
          currentViewBuilder: (_) => PanelOnlineScriptRefreshView(
            manager: manager,
            requestId: currentId ?? widget.requestId,
            onUnauthorized: widget.onUnauthorized,
          ),
        ),
      ),
    );
    if (!mounted || manager != widget.manager) return;
    setState(() {
      _busy = false;
      final receipt = manager.sourceReceiptFor(id);
      if (receipt != null && receipt.status != 'unknown' ||
          submit != null && !manager.sourceDispatchAttempted(id)) {
        _pendingSourceId = null;
      }
    });
  }

  Future<void> _retryRefresh() async {
    if (!_canAct || _pendingRetryId != null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重试脚本源同步？'),
        content: const Text('服务端将核对原请求绑定的源和缓存状态；此次同步不会撤销已发布的缓存或已有任务。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('明确重试'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !_canAct) return;
    final manager = widget.manager;
    final retryId = PanelOnlineScriptsManager.newRequestId();
    _pendingRetryId = retryId;
    final proxyId = _state?['proxy_id']?.toString() ?? '';
    await _sourceOperation(
      retryId,
      currentId: retryId,
      submit: (check) => manager.retryRefresh(
        requestId: widget.requestId,
        retryRequestId: retryId,
        proxyId: proxyId,
        beforeDispatch: check,
      ),
    );
  }

  Future<void> _retryTaskFailure(Map failure) async {
    if (!_canAct ||
        _pendingTasks.containsKey(failure['task_link_request_id']) ||
        failure['recovery_error'] != null ||
        failure['recovery'] != null) {
      return;
    }
    final scriptId = failure['script_id']?.toString() ?? '';
    final requestId = failure['task_link_request_id']?.toString() ?? '';
    final originId = _state?['request_id']?.toString() ?? widget.requestId;
    if (scriptId.isEmpty ||
        !_validRequestId(requestId) ||
        !_validRequestId(originId)) {
      setState(() => _error = '失败项缺少有效的恢复标识，请从同步历史重新读取。');
      return;
    }
    setState(() => _busy = true);
    _timer?.cancel();
    _generation++;
    _pendingTasks[requestId] = failure['name']?.toString() ?? scriptId;
    final actionId = PanelOnlineScriptsManager.newRequestId();
    final manager = widget.manager;
    _pendingTaskActions[requestId] = actionId;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PanelOnlineTaskOperationView(
            manager: manager,
            requestId: actionId,
            onUnauthorized: widget.onUnauthorized,
            submit: (check) => manager.linkTasks(
              scriptId: scriptId,
              requestId: actionId,
              taskLinkRequestId: requestId,
              refreshRequestId: originId,
              proxyId: failure['proxy_id']?.toString() ?? '',
              beforeDispatch: check,
            ),
            currentViewBuilder: (_) => PanelOnlineScriptTaskRecordView(
              manager: manager,
              requestId: requestId,
              taskImport: false,
              onUnauthorized: widget.onUnauthorized,
            ),
          ),
        ),
      );
      if (mounted && identical(manager, widget.manager)) await _poll();
    } catch (error) {
      if (!mounted) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await widget.onUnauthorized(error);
        if (mounted) Navigator.of(context).pop();
      } else {
        setState(() => _error = error.toString());
        await _openPending(requestId, task: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPending(String requestId, {required bool task}) async {
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => task
            ? PanelOnlineTaskOperationView(
                manager: widget.manager,
                requestId: _pendingTaskActions[requestId] ?? requestId,
                onUnauthorized: widget.onUnauthorized,
                currentViewBuilder: (_) => PanelOnlineScriptTaskRecordView(
                  manager: widget.manager,
                  requestId: requestId,
                  taskImport: false,
                  onUnauthorized: widget.onUnauthorized,
                ),
              )
            : PanelOnlineScriptRefreshView(
                manager: widget.manager,
                requestId: requestId,
                onUnauthorized: widget.onUnauthorized,
              ),
      ),
    );
    if (mounted) await _poll();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) {
      return Scaffold(appBar: AppBar(title: const Text('脚本源同步状态')));
    }
    final state = _state;
    final failures = _failures;
    return Scaffold(
      appBar: AppBar(
        title: const Text('脚本源同步状态'),
        actions: [
          IconButton(
            tooltip: '刷新状态',
            onPressed: _busy || _querying ? null : _poll,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_querying) const LinearProgressIndicator(minHeight: 2),
          if (_error != null)
            MaterialBanner(
              content: Text(_error!),
              actions: [
                TextButton(
                  onPressed: _busy || _querying ? null : _poll,
                  child: const Text('查询原请求'),
                ),
              ],
            ),
          Text(
            panelOnlineScriptStatusLabel(
              state?['status']?.toString() ?? '正在读取状态',
            ),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (state?['message'] != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                PanelOnlineScriptsManager.sanitizeDiagnostic(
                  state!['message'].toString(),
                ),
              ),
            ),
          if (state?['error'] != null && state!['error'].toString().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                PanelOnlineScriptsManager.sanitizeDiagnostic(
                  state['error'].toString(),
                ),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 12),
          SelectableText(
            '请求：${widget.requestId}',
            style: const TextStyle(fontFamily: 'monospace'),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (state?['persistence_recovery'] is Map ||
                  state?['receipt_missing'] == true)
                OutlinedButton.icon(
                  onPressed: _canAct ? () => _action('recover') : null,
                  icon: const Icon(Icons.healing),
                  label: const Text('修复回执'),
                ),
              if (state?['status'] == '结果未知' || state?['status'] == 'unknown')
                OutlinedButton.icon(
                  onPressed: _canAct ? () => _action('confirm') : null,
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('核对结果'),
                ),
              if (state?['running'] != true &&
                  const {
                    '失败',
                    '启动失败',
                    '部分完成',
                    '结果未知',
                  }.contains(state?['status']))
                OutlinedButton.icon(
                  onPressed: _canAct && _pendingRetryId == null
                      ? _retryRefresh
                      : null,
                  icon: const Icon(Icons.replay),
                  label: const Text('重试同步'),
                ),
              if (_pendingRetryId != null)
                OutlinedButton.icon(
                  onPressed: _busy || _querying
                      ? null
                      : () => _sourceOperation(
                          _pendingRetryId!,
                          currentId: _pendingRetryId,
                        ),
                  icon: const Icon(Icons.search),
                  label: const Text('查询本次重试'),
                ),
              if (_pendingSourceId != null &&
                  _pendingSourceId != _pendingRetryId)
                OutlinedButton.icon(
                  onPressed: _busy || _querying
                      ? null
                      : () => _sourceOperation(_pendingSourceId!),
                  icon: const Icon(Icons.search),
                  label: const Text('查询原操作结果'),
                ),
              for (final pending in _pendingTasks.entries)
                OutlinedButton.icon(
                  onPressed: _busy || _querying
                      ? null
                      : () => _openPending(pending.key, task: true),
                  icon: const Icon(Icons.search),
                  label: Text('查询任务源：${pending.value}'),
                ),
            ],
          ),
          if (failures.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text('外部任务源失败', style: Theme.of(context).textTheme.titleMedium),
            for (final failure in failures.whereType<Map>())
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.warning_amber),
                title: Text(failure['name']?.toString() ?? '脚本'),
                subtitle: const Text('外部任务源同步失败，可用原请求安全重试。'),
                trailing: IconButton(
                  tooltip: '重试此任务源',
                  onPressed:
                      _canAct &&
                          !_pendingTasks.containsKey(
                            failure['task_link_request_id'],
                          ) &&
                          failure['recovery_error'] == null &&
                          failure['recovery'] == null
                      ? () => _retryTaskFailure(failure)
                      : null,
                  icon: const Icon(Icons.sync),
                ),
              ),
            Row(
              children: [
                IconButton(
                  tooltip: '上一页失败项',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: _busy || _querying || _failureOffset == 0
                      ? null
                      : () => _poll(
                          failureOffset: (_failureOffset - 100).clamp(0, 5000),
                        ),
                ),
                Expanded(
                  child: Text(
                    '${_failureOffset + 1}-${_failureOffset + failures.length} / ${state?['task_link_failure_count'] ?? failures.length}',
                  ),
                ),
                IconButton(
                  tooltip: '下一页失败项',
                  icon: const Icon(Icons.chevron_right),
                  onPressed:
                      _busy ||
                          _querying ||
                          !_trusted ||
                          state?['task_link_failure_count'] is! int ||
                          _failureOffset + failures.length >=
                              (state!['task_link_failure_count'] as int)
                      ? null
                      : () => _poll(failureOffset: _failureOffset + 100),
                ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          Text('同步日志', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SelectableText(_log.isEmpty ? '暂无日志' : _log),
        ],
      ),
    );
  }
}

class PanelOnlineScriptSourceEditorView extends StatefulWidget {
  const PanelOnlineScriptSourceEditorView({
    super.key,
    required this.manager,
    required this.onUnauthorized,
  });

  final PanelOnlineScriptsManager manager;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelOnlineScriptSourceEditorView> createState() =>
      _PanelOnlineScriptSourceEditorViewState();
}

class _PanelOnlineScriptSourceEditorViewState
    extends State<PanelOnlineScriptSourceEditorView>
    with WidgetsBindingObserver {
  final _controller = TextEditingController();
  String _revision = '';
  String? _conflictRevision;
  String? _currentText;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  String? _pendingSaveId;
  String? _lastSaveId;
  int _generation = 0;
  bool _active = true;
  TabController? _tabs;
  Animation<double>? _coverAnimation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = DefaultTabController.maybeOf(context);
    if (tabs != _tabs) {
      _tabs?.removeListener(_tabChanged);
      _tabs = tabs;
      tabs?.addListener(_tabChanged);
    }
    final animation = ModalRoute.of(context)?.secondaryAnimation;
    if (animation != _coverAnimation) {
      _coverAnimation?.removeStatusListener(_covered);
      _coverAnimation = animation;
      animation?.addStatusListener(_covered);
    }
  }

  void _covered(AnimationStatus status) {
    if (status == AnimationStatus.forward) _generation++;
  }

  void _tabChanged() {
    _generation++;
    if (_tabs?.index == 1 &&
        !_tabs!.indexIsChanging &&
        _revision.isEmpty &&
        _pendingSaveId == null &&
        !_saving) {
      unawaited(_load());
    }
  }

  @override
  void didUpdateWidget(covariant PanelOnlineScriptSourceEditorView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      oldWidget.manager.invalidateSourceOperations();
      _generation++;
      _controller.clear();
      _revision = '';
      _currentText = null;
      _conflictRevision = null;
      _pendingSaveId = null;
      _lastSaveId = null;
      _saving = false;
      unawaited(_load());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _generation++;
    setState(() {
      _active = state == AppLifecycleState.resumed;
      _loading = false;
      _error = null;
    });
  }

  @override
  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    _tabs?.removeListener(_tabChanged);
    _coverAnimation?.removeStatusListener(_covered);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load({bool replaceDraft = true}) async {
    final manager = widget.manager, generation = ++_generation;
    bool current() =>
        mounted &&
        _active &&
        manager == widget.manager &&
        generation == _generation &&
        ModalRoute.of(context)?.isCurrent != false &&
        (_tabs == null || _tabs!.index == 1);
    void check() {
      if (!current()) throw const PanelApiException('源编辑页面已变化，已忽略迟到响应');
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final payload = await manager.fetchSourceCache(
        beforeAcceptResponse: check,
      );
      if (!current()) return;
      final currentText = payload['json_text']?.toString() ?? '[]';
      setState(() {
        final revision = payload['cache_revision']?.toString() ?? '';
        if (replaceDraft) {
          _revision = revision;
          _conflictRevision = null;
        } else {
          _conflictRevision = revision;
          _error = '当前缓存已读取，草稿保留；请选择使用服务器版本或保留草稿并继续。';
        }
        _currentText = currentText;
        if (replaceDraft) _controller.text = currentText;
        _loading = false;
      });
    } catch (error) {
      if (!current()) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await widget.onUnauthorized(error);
        if (mounted) Navigator.of(context).pop();
        return;
      }
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    if (_saving || _revision.isEmpty || _pendingSaveId != null) return;
    final manager = widget.manager;
    final id = PanelOnlineScriptsManager.newRequestId();
    final jsonText = _controller.text, revision = _revision;
    _pendingSaveId = id;
    _lastSaveId = id;
    await _saveOperation(
      id,
      submit: (check) => manager.saveSourceCache(
        requestId: id,
        jsonText: jsonText,
        cacheRevision: revision,
        beforeDispatch: check,
      ),
    );
  }

  Future<void> _saveOperation(
    String id, {
    Future<Map<String, dynamic>> Function(void Function())? submit,
  }) async {
    if (_saving) return;
    final manager = widget.manager;
    setState(() {
      _saving = true;
      _error = null;
    });
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelOnlineSourceOperationView(
          manager: manager,
          requestId: id,
          onUnauthorized: widget.onUnauthorized,
          submit: submit,
        ),
      ),
    );
    if (!mounted || manager != widget.manager) return;
    setState(() {
      _saving = false;
      final receipt = manager.sourceReceiptFor(id);
      if (receipt != null && receipt.status != 'unknown') {
        _pendingSaveId = null;
        _revision = '';
        _error = '${receipt.resultLabel}。草稿已保留，请读取当前缓存后继续。';
      } else if (submit != null && !manager.sourceDispatchAttempted(id)) {
        _pendingSaveId = null;
      }
    });
  }

  Future<void> _showCurrent() async {
    final current = _currentText;
    if (current == null) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('服务器当前缓存'),
        content: SelectableText(current),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
          TextButton(
            onPressed: () {
              _adoptCurrent();
              Navigator.pop(context);
            },
            child: const Text('使用服务器版本'),
          ),
        ],
      ),
    );
  }

  void _adoptCurrent() {
    final current = _currentText;
    if (current == null) return;
    setState(() {
      _controller.text = current;
      _revision = _conflictRevision ?? _revision;
      _conflictRevision = null;
      _error = null;
    });
  }

  Future<void> _reloadSafely() async {
    if (_controller.text != _currentText) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('丢弃未保存草稿？'),
          content: const Text('重新读取会用服务器缓存替换当前编辑内容。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('继续编辑'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('丢弃并重载'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    await _load();
  }

  void _continueWithDraft() {
    final latestRevision = _conflictRevision;
    if (latestRevision == null) return;
    setState(() {
      _revision = latestRevision;
      _conflictRevision = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) => !_active
      ? const SizedBox.shrink()
      : LayoutBuilder(
          builder: (context, constraints) => ListView(
            children: [
              if (_lastSaveId != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _loading || _saving
                            ? null
                            : () => _saveOperation(_lastSaveId!),
                        icon: const Icon(Icons.search),
                        label: const Text('查询原操作结果'),
                      ),
                      TextButton.icon(
                        onPressed: _loading || _saving
                            ? null
                            : () => _load(replaceDraft: false),
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('读取当前缓存'),
                      ),
                    ],
                  ),
                ),
              if (_error != null)
                MaterialBanner(
                  content: Text(_error!),
                  actions: [
                    if (_conflictRevision != null)
                      TextButton(
                        onPressed: _showCurrent,
                        child: const Text('查看当前'),
                      ),
                    if (_currentText != null &&
                        _controller.text != _currentText)
                      TextButton(
                        onPressed: _adoptCurrent,
                        child: const Text('使用服务器版本'),
                      ),
                    if (_currentText != null &&
                        _controller.text != _currentText)
                      TextButton(
                        onPressed: _continueWithDraft,
                        child: const Text('保留草稿并继续'),
                      ),
                    TextButton(
                      onPressed: () => _load(
                        replaceDraft: _conflictRevision == null ? true : false,
                      ),
                      child: const Text('重新读取'),
                    ),
                  ],
                ),
              if (_loading) const LinearProgressIndicator(minHeight: 2),
              SizedBox(
                height: (constraints.maxHeight - 100).clamp(
                  MediaQuery.textScalerOf(context).scale(160),
                  double.infinity,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: TextField(
                    controller: _controller,
                    enabled: !_loading && !_saving,
                    expands: true,
                    minLines: null,
                    maxLines: null,
                    textAlignVertical: TextAlignVertical.top,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                    decoration: const InputDecoration(
                      labelText: '在线脚本源 JSON',
                      alignLabelWithHint: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ),
              SafeArea(
                minimum: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _loading || _saving ? null : _reloadSafely,
                        icon: const Icon(Icons.refresh),
                        label: const Text('重载'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed:
                            _loading ||
                                _saving ||
                                _pendingSaveId != null ||
                                _conflictRevision != null ||
                                _revision.isEmpty
                            ? null
                            : _save,
                        icon: _saving
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save),
                        label: Text(_saving ? '保存中' : '保存'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
}

bool _validRequestId(String value) => RegExp(r'^[a-f0-9]{32}$').hasMatch(value);

class PanelOnlineScriptTaskHistoryView extends StatefulWidget {
  const PanelOnlineScriptTaskHistoryView({
    super.key,
    required this.manager,
    required this.onUnauthorized,
  });

  final PanelOnlineScriptsManager manager;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelOnlineScriptTaskHistoryView> createState() =>
      _PanelOnlineScriptTaskHistoryViewState();
}

class _PanelOnlineScriptTaskHistoryViewState
    extends State<PanelOnlineScriptTaskHistoryView> {
  String _kind = 'import';
  List<Map<String, dynamic>> _items = const [];
  String? _error;
  bool _loading = true;
  bool _hasMore = false;
  int _offset = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool append = false}) async {
    final offset = append ? _offset + 20 : 0;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final payload = _kind == 'import'
          ? await widget.manager.fetchTaskImportHistory(
              limit: 20,
              offset: offset,
            )
          : await widget.manager.fetchTaskLinkHistory(
              limit: 20,
              offset: offset,
            );
      if (!mounted) return;
      final records = payload['items'];
      setState(() {
        final pageItems = records is List
            ? records.whereType<Map>().map(Map<String, dynamic>.from).toList()
            : <Map<String, dynamic>>[];
        _items = append ? [..._items, ...pageItems] : pageItems;
        _offset = offset;
        _hasMore = payload['has_more'] == true;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await widget.onUnauthorized(error);
        if (mounted) Navigator.of(context).pop();
        return;
      }
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _open(Map<String, dynamic> item) async {
    final requestId = item['request_id']?.toString() ?? '';
    if (!_validRequestId(requestId)) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelOnlineScriptTaskRecordView(
          manager: widget.manager,
          requestId: requestId,
          taskImport: _kind == 'import',
          onUnauthorized: widget.onUnauthorized,
        ),
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'import', label: Text('任务导入')),
                    ButtonSegment(value: 'link', label: Text('外部任务同步')),
                  ],
                  selected: {_kind},
                  onSelectionChanged: (selected) {
                    setState(() {
                      _kind = selected.first;
                      _items = const [];
                      _offset = 0;
                      _hasMore = false;
                    });
                    unawaited(_load());
                  },
                ),
              ),
            ),
            IconButton(
              tooltip: '刷新记录',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
      ),
      if (_error != null)
        MaterialBanner(
          content: Text(_error!),
          actions: [TextButton(onPressed: _load, child: const Text('重试'))],
        ),
      if (_loading) const LinearProgressIndicator(minHeight: 2),
      Expanded(
        child: _items.isEmpty
            ? const Center(child: Text('暂无任务操作记录'))
            : ListView.separated(
                itemCount: _items.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final item = _items[index];
                  return ListTile(
                    leading: Icon(
                      item['active'] == true
                          ? Icons.pending_actions
                          : switch (item['state']) {
                              'completed' => Icons.check_circle_outline,
                              'failed' => Icons.error_outline,
                              'unknown' => Icons.help_outline,
                              'scheduler_pending' => Icons.schedule,
                              _ => Icons.pending_actions,
                            },
                    ),
                    title: Text(
                      item['script_name']?.toString() ??
                          item['script_id']?.toString() ??
                          '脚本任务',
                    ),
                    subtitle: Text(
                      '${panelOnlineScriptStatusLabel(item['state']?.toString() ?? '', archived: item['archived'] == true)} · ${item['updated_at'] ?? ''}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _open(item),
                  );
                },
              ),
      ),
      if (_hasMore)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextButton.icon(
            onPressed: _loading ? null : () => _load(append: true),
            icon: const Icon(Icons.expand_more),
            label: const Text('加载更多记录'),
          ),
        ),
    ],
  );
}

class PanelOnlineScriptTaskRecordView extends StatefulWidget {
  const PanelOnlineScriptTaskRecordView({
    super.key,
    required this.manager,
    required this.requestId,
    required this.taskImport,
    required this.onUnauthorized,
  });

  final PanelOnlineScriptsManager manager;
  final String requestId;
  final bool taskImport;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelOnlineScriptTaskRecordView> createState() =>
      _TaskHistoryOperationViewState();
}

class _TaskHistoryOperationViewState
    extends State<PanelOnlineScriptTaskRecordView>
    with WidgetsBindingObserver {
  Timer? _timer;
  Map<String, dynamic>? _record;
  String? _error;
  bool _busy = false;
  bool _stateCurrent = false;
  int _readGeneration = 0;
  bool _active = true;
  Animation<double>? _coverAnimation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  @override
  void didUpdateWidget(covariant PanelOnlineScriptTaskRecordView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.requestId != widget.requestId) {
      oldWidget.manager.invalidateTaskOperations();
      _readGeneration++;
      _timer?.cancel();
      _record = null;
      _error = null;
      _stateCurrent = false;
      _busy = false;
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
      _readGeneration++;
      _timer?.cancel();
      _stateCurrent = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _readGeneration++;
    _timer?.cancel();
    setState(() {
      _active = state == AppLifecycleState.resumed;
      _record = null;
      _error = null;
      _stateCurrent = false;
      _busy = false;
    });
  }

  @override
  void dispose() {
    _readGeneration++;
    _timer?.cancel();
    _coverAnimation?.removeStatusListener(_covered);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load({String? actionError}) async {
    _timer?.cancel();
    if (!_active || ModalRoute.of(context)?.isCurrent != true) return;
    final generation = ++_readGeneration;
    final manager = widget.manager;
    void check() {
      if (!mounted ||
          !_active ||
          generation != _readGeneration ||
          !identical(manager, widget.manager) ||
          ModalRoute.of(context)?.isCurrent != true) {
        throw const PanelApiException('当前任务记录页面已变化，已忽略迟到响应');
      }
    }

    try {
      final record = widget.taskImport
          ? await manager.fetchTaskImportState(
              widget.requestId,
              beforeAcceptResponse: check,
            )
          : await manager.fetchTaskLinkState(
              widget.requestId,
              beforeAcceptResponse: check,
            );
      check();
      setState(() {
        _record = record;
        _stateCurrent = true;
        _error = actionError;
      });
      if (record['active'] == true || record['state'] == 'running') {
        _timer = Timer(const Duration(seconds: 2), _load);
      }
    } catch (error) {
      if (!mounted ||
          generation != _readGeneration ||
          !_active ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (error is PanelApiException && error.statusCode == 401) {
        await widget.onUnauthorized(error);
        if (mounted) Navigator.of(context).pop();
        return;
      }
      setState(() {
        _stateCurrent = false;
        _error = error.toString();
      });
      _timer = Timer(const Duration(seconds: 5), _load);
    }
  }

  Future<void> _action(String action) async {
    final record = _record;
    if (record == null ||
        !_active ||
        ModalRoute.of(context)?.isCurrent != true ||
        _busy ||
        !_stateCurrent ||
        record['active'] == true ||
        record['archived'] == true ||
        record['state'] == 'running' ||
        record['state'] == 'prepared') {
      return;
    }
    _timer?.cancel();
    _readGeneration++;
    setState(() {
      _busy = true;
      _stateCurrent = false;
    });
    final manager = widget.manager;
    final requestId = PanelOnlineScriptsManager.newRequestId();
    final operationId = widget.requestId;
    final taskImport = widget.taskImport;
    final refreshId = record['origin_refresh_request_id']?.toString() ?? '';
    final currentId = action == 'retry' && (taskImport || refreshId.isEmpty)
        ? requestId
        : operationId;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PanelOnlineTaskOperationView(
            manager: manager,
            requestId: requestId,
            onUnauthorized: widget.onUnauthorized,
            submit: (check) => switch (action) {
              'confirm' =>
                taskImport
                    ? manager.confirmTaskImport(
                        operationId,
                        requestId: requestId,
                        beforeDispatch: check,
                      )
                    : manager.confirmTaskLink(
                        operationId,
                        requestId: requestId,
                        beforeDispatch: check,
                      ),
              'reload' => manager.reloadTaskImportScheduler(
                operationId,
                requestId: requestId,
                beforeDispatch: check,
              ),
              'archive' =>
                taskImport
                    ? manager.archiveTaskImport(
                        operationId,
                        requestId: requestId,
                        beforeDispatch: check,
                      )
                    : manager.archiveTaskLink(
                        operationId,
                        requestId: requestId,
                        beforeDispatch: check,
                      ),
              _ =>
                taskImport
                    ? manager.importTasks(
                        scriptId: record['script_id']?.toString() ?? '',
                        requestId: requestId,
                        taskIndexes:
                            (record['selected_task_indexes'] as List? ??
                                    const [])
                                .map((value) => int.tryParse(value.toString()))
                                .whereType<int>()
                                .toList(),
                        enableTasks: record['enable_task'] == true,
                        beforeDispatch: check,
                      )
                    : manager.linkTasks(
                        scriptId: record['script_id']?.toString() ?? '',
                        requestId: requestId,
                        proxyId: record['proxy_id']?.toString() ?? '',
                        refreshRequestId: refreshId,
                        taskLinkRequestId: refreshId.isEmpty
                            ? null
                            : operationId,
                        beforeDispatch: check,
                      ),
            },
            currentViewBuilder: (_) => PanelOnlineScriptTaskRecordView(
              manager: manager,
              requestId: currentId,
              taskImport: taskImport,
              onUnauthorized: widget.onUnauthorized,
            ),
          ),
        ),
      );
      if (!mounted || !identical(manager, widget.manager)) return;
      await _load();
    } catch (error) {
      if (!mounted) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await widget.onUnauthorized(error);
        if (mounted) Navigator.of(context).pop();
      } else {
        await _load(actionError: error.toString());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final record = _record;
    final status = record?['state']?.toString() ?? '读取中';
    final canAct =
        _stateCurrent &&
        record?['active'] != true &&
        record?['archived'] != true &&
        status != 'running' &&
        status != 'prepared';
    final canConfirm =
        record?['receipt_confirmation_required'] == true || status == 'unknown';
    final canReload =
        widget.taskImport &&
        (record?['scheduler_reload_required'] == true ||
            status == 'scheduler_pending');
    final canRetry = record?['retry_allowed'] == true;
    final canArchive =
        record?['active'] != true &&
        record?['archived'] != true &&
        (widget.taskImport
            ? const {'failed', 'unknown', 'scheduler_pending'}.contains(status)
            : const {'failed', 'unknown'}.contains(status));
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.taskImport ? '任务导入记录' : '外部任务同步记录'),
        actions: [
          IconButton(
            tooltip: '刷新状态',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_error != null)
            MaterialBanner(
              content: Text(
                PanelOnlineScriptsManager.sanitizeDiagnostic(_error!),
              ),
              actions: [
                TextButton(
                  onPressed: _busy ? null : _load,
                  child: const Text('重试'),
                ),
              ],
            ),
          Text(
            panelOnlineScriptStatusLabel(
              status,
              archived: record?['archived'] == true,
            ),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          if (record?['message'] != null || record?['error'] != null)
            Text(
              PanelOnlineScriptsManager.sanitizeDiagnostic(
                (record!['message'] ?? record['error']).toString(),
              ),
            ),
          SelectableText(
            '请求：${widget.requestId}',
            style: const TextStyle(fontFamily: 'monospace'),
          ),
          if (record != null) ...[
            Text('脚本：${record['script_name'] ?? record['script_id'] ?? '-'}'),
            if (record['updated_at'] != null)
              Text('更新于 ${record['updated_at']}'),
            if (record['selected_task_indexes'] is List)
              Text(
                '任务序号：${(record['selected_task_indexes'] as List).join(', ')}',
              ),
            if (!widget.taskImport && record['added'] != null)
              Text('新增任务：${record['added']} / ${record['total'] ?? '-'}'),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (canConfirm)
                OutlinedButton.icon(
                  onPressed: _busy || !canAct ? null : () => _action('confirm'),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('核对原请求'),
                ),
              if (canReload)
                FilledButton.tonalIcon(
                  onPressed: _busy || !canAct ? null : () => _action('reload'),
                  icon: const Icon(Icons.sync),
                  label: const Text('重新加载调度器'),
                ),
              if (canRetry)
                OutlinedButton.icon(
                  onPressed: _busy || !canAct ? null : () => _action('retry'),
                  icon: const Icon(Icons.replay),
                  label: const Text('重新尝试'),
                ),
              if (canArchive)
                TextButton.icon(
                  onPressed: _busy || !canAct ? null : () => _confirmArchive(),
                  icon: const Icon(Icons.archive_outlined),
                  label: const Text('归档记录'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmArchive() async {
    final manager = widget.manager, operationId = widget.requestId;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('归档此请求？'),
        content: const Text('只归档这条失败或未知请求记录，不会修改任务或脚本缓存。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('归档记录'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        !identical(manager, widget.manager) ||
        operationId != widget.requestId ||
        !_active ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    await _load();
    if (mounted &&
        identical(manager, widget.manager) &&
        operationId == widget.requestId) {
      await _action('archive');
    }
  }
}
