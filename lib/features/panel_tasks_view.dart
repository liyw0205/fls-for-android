import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../models/panel_server.dart';
import '../models/panel_config.dart';
import '../models/panel_proxy.dart';
import '../models/panel_notify.dart';
import '../models/panel_collection.dart';
import '../models/panel_dashboard_snapshot.dart';
import '../models/panel_task_page.dart';
import '../models/panel_task_summary.dart';
import '../services/panel_api_client.dart';
import '../services/panel_credential_store.dart';
import '../services/panel_dashboard_manager.dart';
import '../services/panel_online_scripts_manager.dart';
import '../services/panel_records_manager.dart';
import '../services/panel_log_cleanup_manager.dart';
import '../services/panel_backup_manager.dart';
import '../services/panel_backup_recovery.dart';
import '../services/panel_runtime_deps_manager.dart';
import '../services/panel_global_env_manager.dart';
import '../services/panel_config_manager.dart';
import '../services/panel_proxy_manager.dart';
import '../services/panel_notify_manager.dart';
import '../services/panel_maintenance_manager.dart';
import '../services/panel_script_files_manager.dart';
import '../services/panel_script_import_manager.dart';
import '../services/panel_script_pull_manager.dart';
import '../services/panel_script_debug_manager.dart';
import '../services/panel_tasks_manager.dart';
import '../services/panel_action_store.dart';
import '../services/panel_action_recovery.dart';
import 'panel_action_recovery_view.dart';
import 'panel_collections_view.dart';
import 'panel_online_scripts_view.dart';
import 'panel_records_view.dart';
import 'panel_backup_view.dart';
import 'panel_runtime_deps_view.dart';
import 'panel_global_env_view.dart';
import 'panel_config_view.dart';
import 'panel_proxy_view.dart';
import 'panel_notify_view.dart';
import 'panel_maintenance_view.dart';
import 'panel_script_files_view.dart';
import 'panel_task_detail_view.dart';
import 'panel_task_editor_view.dart';
import 'panel_setup_view.dart';
import 'panel_workspace.dart';
import 'panel_management_view.dart';
import 'panel_dashboard_view.dart';
import 'remote_web_view.dart';

enum _TaskFilter { all, running, enabled, disabled }

class _PendingTaskAction {
  const _PendingTaskAction({
    required this.action,
    required this.taskIds,
    required this.requestId,
    this.targetCollectionId,
    this.expectedCollections = const {},
  });

  final String action;
  final List<String> taskIds;
  final String requestId;
  final String? targetCollectionId;
  final Map<String, String> expectedCollections;
}

class _TaskPageControls extends StatelessWidget {
  const _TaskPageControls({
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

class PanelTasksView extends StatefulWidget {
  const PanelTasksView({
    super.key,
    required this.server,
    PanelCredentialStore? credentialStore,
    this.client,
    this.allowInsecureHttp = false,
    this.actionStore = const SharedPanelActionStore(),
  }) : credentialStore = credentialStore ?? const SecurePanelCredentialStore();

  final PanelServer server;
  final PanelCredentialStore credentialStore;
  final http.Client? client;
  final bool allowInsecureHttp;
  final PanelActionStore actionStore;

  @override
  State<PanelTasksView> createState() => _PanelTasksViewState();
}

class _PanelTasksViewState extends State<PanelTasksView>
    with WidgetsBindingObserver {
  final _searchController = TextEditingController();
  var _collectionsKey = GlobalKey<PanelCollectionsViewState>();
  var _onlineScriptsKey = GlobalKey<PanelOnlineScriptsViewState>();
  var _recordsKey = GlobalKey<PanelRecordsViewState>();
  var _filesKey = GlobalKey<PanelScriptFilesViewState>();
  final _retainedPages = <String, Widget>{};
  final _visitedDestinations = <PanelDestination>{PanelDestination.overview};
  PanelDestination _destination = PanelDestination.overview;
  int _taskSection = 0;
  int _scriptSection = 0;
  final _visitedTaskSections = <int>{0};
  final _visitedScriptSections = <int>{0};
  PanelApiClient? _api;
  PanelDashboardManager? _dashboardManager;
  PanelTasksManager? _manager;
  PanelRecordsManager? _recordsManager;
  PanelLogCleanupManager? _logCleanupManager;
  final _logCleanupRecoveries = <String, PanelLogCleanupRecovery>{};
  final _sourceRecoveries = <String, PanelSourceRecovery>{};
  final _backupRecoveries = <String, PanelBackupRecovery>{};
  final _configRecovery = PanelConfigRecovery();
  final _proxyRecovery = PanelProxyRecovery();
  final _notifyRecovery = PanelNotifyRecovery();
  PanelDashboardSnapshot? _dashboard;
  List<PanelTaskSummary> _tasks = const [];
  PanelTaskPage? _taskPage;
  _TaskFilter _filter = _TaskFilter.all;
  String _sort = 'default';
  String _sortOrder = 'desc';
  String _query = '';
  String? _error;
  String? _taskError;
  String? _busyTaskId;
  bool _taskPageLoading = false;
  int _taskPageRequest = 0;
  final Set<String> _selectedTaskIds = {};
  final Map<String, PanelTaskSummary> _selectedTaskSnapshots = {};
  _PendingTaskAction? _pendingTaskAction;
  Map<String, dynamic>? _lastTaskAction;
  bool _loading = true;
  bool _dashboardLoading = false;
  bool _hasCredential = false;
  bool _foreground = true;
  int _overviewReadEpoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    unawaited(_loadSavedCredential());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasForeground = _foreground;
    _foreground = state == AppLifecycleState.resumed;
    _api?.setMutationDispatchEnabled(_foreground);
    if (wasForeground && !_foreground) {
      _overviewReadEpoch++;
      setState(() {
        _dashboard = null;
        _tasks = const [];
        _dashboardLoading = false;
        if (_manager != null) _loading = false;
      });
    } else if (!wasForeground && _foreground && _manager != null) {
      unawaited(_refreshOverview());
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _api?.close();
    super.dispose();
  }

  Future<void> _loadSavedCredential() async {
    try {
      final credentials = await widget.credentialStore.read(widget.server.url);
      if (!mounted) return;
      if (credentials == null) {
        setState(() {
          _loading = false;
          _hasCredential = false;
        });
        return;
      }
      setState(() => _hasCredential = true);
      await _connectWithSession(
        credentials,
        allowInsecureHttp: widget.allowInsecureHttp,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取安全凭据失败：$error';
      });
    }
  }

  Future<void> _connectWithSession(
    PanelSessionCredentials credentials, {
    bool allowInsecureHttp = false,
  }) async {
    final api = PanelApiClient(
      baseUrl: widget.server.url,
      credentials: credentials,
      allowInsecureHttp: allowInsecureHttp,
      client: widget.client,
      actionStore: widget.actionStore,
    );
    await _loadTasksWithApi(api);
  }

  Future<void> _loadTasksWithApi(PanelApiClient api) async {
    api.setMutationDispatchEnabled(_foreground);
    final manager = PanelTasksManager(api);
    final dashboardManager = PanelDashboardManager(api);
    final recordsManager = PanelRecordsManager(api);
    final cleanupManager = PanelLogCleanupManager(
      api,
      panelId: widget.server.url,
      panelLabel: widget.server.name,
      recovery: _logCleanupRecoveries.putIfAbsent(
        widget.server.url,
        () => PanelLogCleanupRecovery(widget.server.url),
      ),
    );
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final tasks = await manager.fetchTasks();
      if (!mounted) {
        api.close();
        return;
      }
      if (!identical(_api, api)) _api?.close();
      setState(() {
        if (!identical(_api, api)) _resetWorkspace();
        _api = api;
        _manager = manager;
        _recordsManager = recordsManager;
        _logCleanupManager = cleanupManager;
        _dashboardManager = dashboardManager;
        _tasks = tasks;
        _loading = false;
        _hasCredential = true;
        _error = null;
      });
      unawaited(_refreshDashboard());
    } catch (error) {
      if (!mounted) {
        api.close();
        return;
      }
      if (error is PanelApiException && error.statusCode == 401) {
        await _expireSession(error, candidate: api);
        return;
      }
      if (!identical(_api, api)) _api?.close();
      setState(() {
        _loading = false;
        _hasCredential = true;
        if (!identical(_api, api)) _resetWorkspace();
        _api = api;
        _manager = manager;
        _recordsManager = recordsManager;
        _logCleanupManager = cleanupManager;
        _dashboardManager = dashboardManager;
        _error = error.toString();
      });
    }
  }

  Future<void> _authenticate(
    String token, {
    required bool remember,
    required bool allowInsecureHttp,
  }) async {
    final api = PanelApiClient(
      baseUrl: widget.server.url,
      allowInsecureHttp: allowInsecureHttp,
      client: widget.client,
      actionStore: widget.actionStore,
    );
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await api.authenticate(token, remember: remember);
      if (result.requiresVerification) {
        final verified = await _showVerificationDialog(
          api,
          verificationType: result.verificationType,
        );
        if (!verified) {
          try {
            await api.logout();
          } catch (_) {}
          api.close();
          if (mounted) setState(() => _loading = false);
          return;
        }
      }
      if (!mounted) {
        api.close();
        return;
      }
      await widget.credentialStore.write(
        widget.server.url,
        api.sessionCredentials,
      );
      await _loadTasksWithApi(api);
    } catch (error) {
      api.close();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _hasCredential = _api != null;
        _error = error.toString();
      });
    }
  }

  Future<void> _signIn() async {
    var tokenInput = '';
    final insecureHttp =
        Uri.parse(widget.server.url).scheme == 'http' &&
        !widget.allowInsecureHttp;
    var trustInsecureHttp = false;
    var remember = true;
    final token = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('连接 FLS 面板'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  autofocus: true,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: '管理员 Token'),
                  onChanged: (value) =>
                      setDialogState(() => tokenInput = value),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: remember,
                  onChanged: (value) =>
                      setDialogState(() => remember = value ?? false),
                  title: const Text('保持登录 14 天'),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
                if (insecureHttp) ...[
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: trustInsecureHttp,
                    onChanged: (value) => setDialogState(
                      () => trustInsecureHttp = value ?? false,
                    ),
                    title: const Text('我确认此地址位于可信网络'),
                    subtitle: const Text('HTTP 会以明文传输 Token'),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed:
                  tokenInput.trim().isEmpty ||
                      (insecureHttp && !trustInsecureHttp)
                  ? null
                  : () => Navigator.pop(dialogContext, tokenInput.trim()),
              child: const Text('连接'),
            ),
          ],
        ),
      ),
    );
    if (token == null || !mounted) return;
    await _authenticate(
      token,
      remember: remember,
      allowInsecureHttp: widget.allowInsecureHttp || trustInsecureHttp,
    );
  }

  Future<void> _setupPanel() async {
    final server = widget.server;
    final result = await Navigator.push<PanelSetupLogin>(
      context,
      MaterialPageRoute(
        builder: (_) => PanelSetupView(
          server: server,
          client: widget.client,
          allowInsecureHttp: widget.allowInsecureHttp,
        ),
      ),
    );
    if (result == null || !mounted || widget.server.url != server.url) return;
    final token = result.token;
    if (token == null) {
      await _signIn();
    } else {
      await _authenticate(
        token,
        remember: true,
        allowInsecureHttp: result.allowInsecureHttp,
      );
    }
  }

  Future<bool> _showVerificationDialog(
    PanelApiClient api, {
    required String? verificationType,
  }) async {
    var codeInput = '';
    var busy = false;
    String? error;
    final verified = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          Future<void> verify() async {
            final code = codeInput.trim();
            if (code.isEmpty || busy) return;
            setDialogState(() {
              busy = true;
              error = null;
            });
            try {
              await api.verifySecondFactor(code);
              if (dialogContext.mounted) {
                Navigator.pop(dialogContext, true);
              }
            } catch (exception) {
              setDialogState(() => error = exception.toString());
            } finally {
              if (dialogContext.mounted) setDialogState(() => busy = false);
            }
          }

          Future<void> resend() async {
            if (busy) return;
            setDialogState(() {
              busy = true;
              error = null;
            });
            try {
              await api.resendVerificationCode();
              setDialogState(() => error = '验证码已重新发送');
            } catch (exception) {
              setDialogState(() => error = exception.toString());
            } finally {
              if (dialogContext.mounted) setDialogState(() => busy = false);
            }
          }

          final isEmailCode = verificationType == 'code';
          return AlertDialog(
            title: Text(isEmailCode ? '输入安全验证码' : '输入身份验证器代码'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  maxLength: 12,
                  onChanged: (value) => setDialogState(() => codeInput = value),
                  onFieldSubmitted: (_) => verify(),
                  decoration: InputDecoration(
                    labelText: isEmailCode ? '验证码' : 'TOTP 验证码',
                    counterText: '',
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    error!,
                    style: TextStyle(
                      color: error == '验证码已重新发送'
                          ? Theme.of(dialogContext).colorScheme.primary
                          : Theme.of(dialogContext).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: busy
                    ? null
                    : () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              if (isEmailCode)
                TextButton(
                  onPressed: busy ? null : resend,
                  child: const Text('重新发送'),
                ),
              FilledButton(
                onPressed: busy || codeInput.trim().isEmpty ? null : verify,
                child: busy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('验证'),
              ),
            ],
          );
        },
      ),
    );
    return verified == true;
  }

  Future<void> _refresh() async {
    final manager = _manager;
    final api = _api;
    final epoch = _overviewReadEpoch;
    if (manager == null || api == null || _loading || !_foreground) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final tasks = await manager.fetchTasks();
      if (!_currentOverviewRead(api, epoch) || !identical(_manager, manager)) {
        return;
      }
      setState(() {
        _tasks = tasks;
        _loading = false;
      });
    } catch (error) {
      if (!_currentOverviewRead(api, epoch) || !identical(_manager, manager)) {
        return;
      }
      if (await _expireSession(error, expectedActive: api)) return;
      if (!_currentOverviewRead(api, epoch)) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _refreshDashboard() async {
    final manager = _dashboardManager;
    final api = _api;
    final epoch = _overviewReadEpoch;
    if (manager == null || api == null || _dashboardLoading || !_foreground) {
      return;
    }
    setState(() => _dashboardLoading = true);
    try {
      final dashboard = await manager.fetch();
      if (!_currentOverviewRead(api, epoch) ||
          !identical(_dashboardManager, manager)) {
        return;
      }
      setState(() {
        _dashboard = dashboard;
        _dashboardLoading = false;
      });
    } catch (error) {
      if (!_currentOverviewRead(api, epoch) ||
          !identical(_dashboardManager, manager)) {
        return;
      }
      if (await _expireSession(error, expectedActive: api)) return;
      if (!_currentOverviewRead(api, epoch)) return;
      setState(() {
        _dashboardLoading = false;
        _error = error.toString();
      });
    }
  }

  bool _currentOverviewRead(PanelApiClient api, int epoch) =>
      mounted &&
      _foreground &&
      epoch == _overviewReadEpoch &&
      identical(_api, api);

  Future<void> _refreshOverview() async {
    final api = _api;
    final epoch = _overviewReadEpoch;
    if (api == null || !_foreground) return;
    await _refresh();
    if (_currentOverviewRead(api, epoch)) await _refreshDashboard();
  }

  Future<void> _refreshSelectedTab() async {
    if (_destination == PanelDestination.overview) {
      await _refreshOverview();
    } else if (_destination == PanelDestination.tasks) {
      if (_taskSection == 1) {
        await _collectionsKey.currentState?.refresh();
      } else {
        await _refresh();
        await _loadTaskPage(page: _taskPage?.page ?? 1);
      }
    } else if (_destination == PanelDestination.records) {
      await _recordsKey.currentState?.refresh();
    } else if (_destination == PanelDestination.scripts) {
      if (_scriptSection == 0) {
        await _filesKey.currentState?.refresh();
      } else {
        await _onlineScriptsKey.currentState?.refresh();
      }
    }
  }

  Future<void> _loadTaskPage({int page = 1}) async {
    final manager = _manager;
    if (manager == null) return;
    final request = ++_taskPageRequest;
    setState(() {
      _taskPageLoading = true;
      _taskError = null;
    });
    try {
      final data = await manager.fetchTaskPage(
        query: _query,
        status: switch (_filter) {
          _TaskFilter.all => 'all',
          _TaskFilter.running => 'running',
          _TaskFilter.enabled => 'enabled',
          _TaskFilter.disabled => 'disabled',
        },
        sort: _sort,
        order: _sortOrder,
        page: page,
      );
      if (!mounted || request != _taskPageRequest) return;
      setState(() {
        _taskPage = data;
        _taskPageLoading = false;
      });
    } catch (error) {
      if (!mounted || request != _taskPageRequest) return;
      if (await _expireSession(error)) return;
      if (!mounted) return;
      setState(() {
        _taskError = error.toString();
        _taskPageLoading = false;
      });
    }
  }

  Future<bool> _confirmTaskAction(String action, List<String> taskIds) async {
    if (!{'run', 'stop', 'delete'}.contains(action)) return true;
    final label = switch (action) {
      'run' => '立即运行',
      'stop' => '停止运行',
      _ => '删除',
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('$label ${taskIds.length} 个任务？'),
        scrollable: true,
        content: Text(
          action == 'delete'
              ? '删除会停止正在运行的任务并从面板移除，无法从 APP 撤销。'
              : '将对已选的 ${taskIds.length} 个任务执行$label。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(label),
          ),
        ],
      ),
    );
    return confirmed == true && mounted;
  }

  Future<void> _performTaskAction(String action, List<String> taskIds) async {
    final manager = _manager;
    if (manager == null || _busyTaskId != null || taskIds.isEmpty) return;
    if (!await _confirmTaskAction(action, taskIds)) return;
    final pending = _PendingTaskAction(
      action: action,
      taskIds: List.unmodifiable(taskIds),
      requestId: PanelTasksManager.newRequestId(),
    );
    setState(() {
      _busyTaskId = taskIds.length == 1 ? taskIds.single : '*';
      _lastTaskAction = null;
    });
    await _sendTaskAction(pending);
  }

  Future<void> _sendTaskAction(_PendingTaskAction pending) async {
    final manager = _manager;
    if (manager == null) return;
    if (_busyTaskId == null && mounted) {
      setState(
        () => _busyTaskId = pending.taskIds.length == 1
            ? pending.taskIds.single
            : '*',
      );
    }
    try {
      final result = pending.action == 'pin' || pending.action == 'unpin'
          ? await manager.performAction(
              'pin',
              pending.taskIds.single,
              pinned: pending.action == 'pin',
              requestId: pending.requestId,
            )
          : pending.action == 'assign_collection'
          ? await manager.addTasksToCollection(
              collectionId: pending.targetCollectionId!,
              taskIds: pending.taskIds,
              expectedCollections: pending.expectedCollections,
              requestId: pending.requestId,
            )
          : pending.action == 'clear_collection'
          ? await manager.removeTasksFromCollections(
              taskIds: pending.taskIds,
              expectedCollections: pending.expectedCollections,
              requestId: pending.requestId,
            )
          : await manager.performBulkAction(
              pending.action,
              pending.taskIds,
              requestId: pending.requestId,
            );
      if (!mounted) return;
      final completed = _stringList(result['completed_ids']);
      final unknown = _stringList(result['unknown_ids']);
      setState(() {
        _pendingTaskAction = unknown.isEmpty ? null : pending;
        _lastTaskAction = result;
        _busyTaskId = null;
        _selectedTaskIds.removeAll(completed);
        for (final id in completed) {
          _selectedTaskSnapshots.remove(id);
        }
        if (result['ok'] == true && completed.isEmpty) {
          _selectedTaskIds.removeAll(pending.taskIds);
          for (final id in pending.taskIds) {
            _selectedTaskSnapshots.remove(id);
          }
        }
      });
      unawaited(_refresh());
      await _loadTaskPage(page: _taskPage?.page ?? 1);
    } catch (error) {
      if (!mounted) return;
      if (await _expireSession(error)) return;
      if (!mounted) return;
      final hasServerResult = error is PanelApiException && error.data != null;
      setState(() {
        _pendingTaskAction = hasServerResult ? null : pending;
        _lastTaskAction = hasServerResult ? error.data : null;
        _busyTaskId = null;
        _taskError = error.toString();
      });
      if (hasServerResult) {
        unawaited(_refresh());
        unawaited(_loadTaskPage(page: _taskPage?.page ?? 1));
      }
    }
  }

  Future<void> _retryFailedTaskItems() async {
    final result = _lastTaskAction;
    final action = result?['action']?.toString();
    final ids = _stringList(result?['retry_ids']);
    if (action == null || ids.isEmpty || _busyTaskId != null) return;
    await _performTaskAction(action, ids);
  }

  List<String> _stringList(Object? value) => value is List
      ? value.whereType<String>().toList(growable: false)
      : const [];

  void _toggleTaskSelection(PanelTaskSummary task, bool selected) {
    setState(() {
      if (selected) {
        _selectedTaskIds.add(task.id);
        _selectedTaskSnapshots[task.id] = task;
      } else {
        _selectedTaskIds.remove(task.id);
        _selectedTaskSnapshots.remove(task.id);
      }
    });
  }

  Future<PanelCollection?> _chooseCollection() async {
    final manager = _manager;
    if (manager == null) return null;
    try {
      var page = await manager.fetchCollections(limit: 100);
      final collections = [...page.items];
      for (var index = 2; index <= page.pages; index++) {
        page = await manager.fetchCollections(page: index, limit: 100);
        collections.addAll(page.items);
      }
      if (!mounted) return null;
      if (collections.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请先创建任务合集')));
        return null;
      }
      return await showDialog<PanelCollection>(
        context: context,
        builder: (dialogContext) => SimpleDialog(
          title: const Text('加入任务合集'),
          children: collections
              .map(
                (collection) => SimpleDialogOption(
                  onPressed: () => Navigator.pop(dialogContext, collection),
                  child: Text(
                    '${collection.name} · ${collection.memberCount} 个任务',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(growable: false),
        ),
      );
    } catch (error) {
      if (await _expireSession(error)) return null;
      if (!mounted) return null;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
      return null;
    }
  }

  Future<void> _performMembershipAction(String action) async {
    final ids = _selectedTaskIds.toList(growable: false);
    if (ids.isEmpty || _busyTaskId != null) return;
    String? targetCollectionId;
    var targetIds = ids;
    if (action == 'assign_collection') {
      final collection = await _chooseCollection();
      if (collection == null || !mounted) return;
      targetCollectionId = collection.id;
    } else {
      targetIds = ids
          .where(
            (id) => (_selectedTaskSnapshots[id]?.collectionId ?? '').isNotEmpty,
          )
          .toList(growable: false);
      if (targetIds.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('所选任务不属于任何合集')));
        return;
      }
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(action == 'assign_collection' ? '加入合集？' : '移出合集？'),
        content: Text(
          action == 'assign_collection'
              ? '将 ${targetIds.length} 个任务加入所选合集。'
              : '将 ${targetIds.length} 个任务从各自所属的合集移出，任务仍会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(action == 'assign_collection' ? '加入' : '移出'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final expected = {
      for (final id in targetIds)
        id: _selectedTaskSnapshots[id]?.collectionId ?? '',
    };
    final pending = _PendingTaskAction(
      action: action,
      taskIds: targetIds,
      requestId: PanelTasksManager.newRequestId(),
      targetCollectionId: targetCollectionId,
      expectedCollections: expected,
    );
    setState(() {
      _busyTaskId = '*';
      _lastTaskAction = null;
    });
    await _sendTaskAction(pending);
  }

  Future<void> _reloadScheduler() async {
    final manager = _manager;
    if (manager == null) return;
    try {
      await manager.reloadScheduler();
      if (!mounted) return;
      setState(() => _lastTaskAction = null);
      await _refresh();
      await _loadTaskPage(page: _taskPage?.page ?? 1);
    } catch (error) {
      if (!mounted) return;
      if (!await _expireSession(error) && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _openTaskDetails(PanelTaskSummary task) =>
      _openTaskById(task.id, task.name);

  Future<void> _openTaskById(String id, String name) async {
    final manager = _manager;
    final api = _api;
    final recordsManager = _recordsManager;
    if (manager == null || api == null || !_foreground) return;
    final navigator = Navigator.of(context);
    late final MaterialPageRoute<void> route;
    route = MaterialPageRoute<void>(
      builder: (_) => PanelTaskDetailView(
        manager: manager,
        recordsManager: recordsManager,
        isCurrent: () => mounted && _foreground && identical(_api, api),
        taskId: id,
        taskName: name,
        onUnauthorized: (error) async {
          if (await _expireSession(error, expectedActive: api) &&
              mounted &&
              route.isActive) {
            navigator.removeRoute(route);
          }
        },
      ),
    );
    await navigator.push<void>(route);
    if (!mounted || !identical(_api, api)) return;
    if (_destination == PanelDestination.tasks) {
      await _loadTaskPage(page: _taskPage?.page ?? 1);
    } else {
      await _refreshOverview();
    }
  }

  Future<void> _performTaskMenu(PanelTaskSummary task, String action) async {
    await _performTaskAction(action, [task.id]);
  }

  Widget _taskActionBanner() {
    final pending = _pendingTaskAction;
    final result = _lastTaskAction;
    if (pending == null && result == null) return const SizedBox.shrink();
    final unknown = _stringList(result?['unknown_ids']);
    final retry = _stringList(result?['retry_ids']);
    final message = pending != null
        ? '原操作尚无可核对结果，请查询原请求。'
        : (result?['msg']?.toString() ?? '任务操作已返回');
    return MaterialBanner(
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            unknown.isEmpty
                ? message
                : '$message；${unknown.length} 项结果仍未知，请先核对任务状态或历史。',
          ),
          if (_stringList(result?['unknown_ids']).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '待核对 ID：${_stringList(result?['unknown_ids']).take(5).join('、')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (result?['results'] is List) ...[
            const SizedBox(height: 4),
            ...((result!['results'] as List)
                .whereType<Map>()
                .take(3)
                .map(
                  (row) => Text(
                    '${row['task_id'] ?? '任务'} · ${row['status'] ?? 'unknown'} · ${row['msg'] ?? ''}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )),
          ],
        ],
      ),
      actions: [
        if (pending != null)
          TextButton.icon(
            onPressed: _busyTaskId != null ? null : _openActionRecovery,
            icon: const Icon(Icons.sync),
            label: const Text('查询原请求'),
          ),
        if (pending == null &&
            retry.isNotEmpty &&
            !{
              'assign_collection',
              'clear_collection',
            }.contains(result?['action']))
          TextButton(
            onPressed: _busyTaskId != null ? null : _retryFailedTaskItems,
            child: Text('重试 ${retry.length} 项'),
          ),
        if (pending == null && result?['reload_required'] == true)
          TextButton(onPressed: _reloadScheduler, child: const Text('重新加载调度器')),
        if (pending == null)
          TextButton(
            onPressed: () => setState(() => _lastTaskAction = null),
            child: const Text('关闭'),
          ),
      ],
    );
  }

  Future<void> _perform(PanelTaskSummary task, String action) async {
    if (action == 'details') {
      await _openTaskDetails(task);
      return;
    }
    await _performTaskMenu(task, action);
  }

  Future<bool> _expireSession(
    Object error, {
    PanelApiClient? candidate,
    PanelApiClient? expectedActive,
  }) async {
    if (error is! PanelApiException || error.statusCode != 401) return false;
    if (expectedActive != null && !identical(_api, expectedActive)) {
      return false;
    }
    try {
      await widget.credentialStore.delete(widget.server.url);
    } catch (_) {}
    if (expectedActive != null && !identical(_api, expectedActive)) {
      return false;
    }
    final active = _api;
    candidate?.close();
    active?.close();
    if (!mounted) return true;
    setState(() {
      _resetWorkspace();
      _api = null;
      _dashboardManager = null;
      _manager = null;
      _recordsManager = null;
      _logCleanupManager = null;
      _tasks = const [];
      _taskPage = null;
      _selectedTaskIds.clear();
      _selectedTaskSnapshots.clear();
      _pendingTaskAction = null;
      _lastTaskAction = null;
      _busyTaskId = null;
      _taskPageRequest++;
      _taskPageLoading = false;
      _dashboard = null;
      _dashboardLoading = false;
      _loading = false;
      _hasCredential = false;
      _error = '面板会话已过期，请重新连接';
    });
    return true;
  }

  Future<void> _openWebPanel() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RemoteWebView(server: widget.server),
      ),
    );
    if (mounted && _manager != null) await _refresh();
  }

  Future<void> _openGlobalEnvironment() async {
    final api = _api;
    if (api == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelGlobalEnvView(
          manager: PanelGlobalEnvManager(api),
          onUnauthorized: (error) async {
            await _expireSession(error);
          },
        ),
      ),
    );
  }

  Future<void> _openPanelConfig() async {
    final api = _api;
    if (api == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelConfigView(
          manager: PanelConfigManager(api),
          recovery: _configRecovery,
          onUnauthorized: (error) async {
            await _expireSession(error, expectedActive: api);
          },
        ),
      ),
    );
  }

  Future<void> _openProxies() async {
    final api = _api;
    if (api == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelProxyView(
          manager: PanelProxyManager(api),
          recovery: _proxyRecovery,
          onUnauthorized: (error) async {
            await _expireSession(error);
          },
        ),
      ),
    );
  }

  Future<void> _openNotifications() async {
    final api = _api;
    if (api == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PanelNotifyView(
          manager: PanelNotifyManager(api),
          recovery: _notifyRecovery,
          onUnauthorized: _expireSession,
        ),
      ),
    );
  }

  Future<void> _openRuntimeDependencies() async {
    final api = _api;
    if (api == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelRuntimeDepsView(
          manager: PanelRuntimeDepsManager(api),
          onUnauthorized: (error) async {
            await _expireSession(error);
          },
        ),
      ),
    );
  }

  Future<void> _openBackup() async {
    final api = _api;
    if (api == null) return;
    final manager = PanelBackupManager(
      api,
      recovery: _backupRecoveries.putIfAbsent(
        api.panelId,
        () => PanelBackupRecovery(api.panelId),
      ),
    );
    final panelRoute = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelBackupView(
          manager: manager,
          onUnauthorized: (error) async {
            if (await _expireSession(error, candidate: api) &&
                mounted &&
                navigator.mounted &&
                panelRoute != null) {
              navigator.popUntil((route) => route == panelRoute);
            }
          },
        ),
      ),
    );
    if (mounted && identical(_api, api) && _manager != null) await _refresh();
  }

  Future<void> _openMaintenance() async {
    final api = _api;
    if (api == null) return;
    final panelRoute = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelMaintenanceView(
          manager: PanelMaintenanceManager(
            api,
            recovery: _sourceRecoveries.putIfAbsent(
              api.panelId,
              () => PanelSourceRecovery(api.panelId),
            ),
          ),
          onUnauthorized: (error) async {
            if (await _expireSession(
                  error,
                  candidate: api,
                  expectedActive: api,
                ) &&
                mounted &&
                navigator.mounted &&
                panelRoute != null) {
              navigator.popUntil((route) => route == panelRoute);
            }
          },
        ),
      ),
    );
  }

  Future<void> _openActionRecovery() async {
    final api = _api;
    if (api == null) return;
    final panelRoute = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelActionRecoveryView(
          manager: PanelActionRecoveryManager(api, widget.actionStore),
          onUnauthorized: (error) async {
            if (await _expireSession(
                  error,
                  candidate: api,
                  expectedActive: api,
                ) &&
                mounted &&
                navigator.mounted &&
                panelRoute != null) {
              navigator.popUntil((route) => route == panelRoute);
            }
          },
        ),
      ),
    );
  }

  Future<void> _createTask() async {
    final manager = _manager;
    final api = _api;
    if (manager == null || api == null) return;
    final navigator = Navigator.of(context);
    final panelRoute = ModalRoute.of(context);
    final created = await navigator.push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PanelTaskEditorView(
          manager: manager,
          onUnauthorized: (error) async {
            if (await _expireSession(
                  error,
                  candidate: api,
                  expectedActive: api,
                ) &&
                mounted &&
                navigator.mounted &&
                panelRoute != null) {
              navigator.popUntil((route) => route == panelRoute);
            }
          },
        ),
      ),
    );
    if (created == true &&
        mounted &&
        identical(_manager, manager) &&
        identical(_api, api)) {
      await _refresh();
      await _loadTaskPage();
    }
  }

  void _resetWorkspace() {
    _overviewReadEpoch++;
    _dashboard = null;
    _dashboardLoading = false;
    _retainedPages.clear();
    _collectionsKey = GlobalKey<PanelCollectionsViewState>();
    _onlineScriptsKey = GlobalKey<PanelOnlineScriptsViewState>();
    _recordsKey = GlobalKey<PanelRecordsViewState>();
    _filesKey = GlobalKey<PanelScriptFilesViewState>();
    _visitedDestinations
      ..clear()
      ..add(PanelDestination.overview);
    _visitedTaskSections
      ..clear()
      ..add(0);
    _visitedScriptSections
      ..clear()
      ..add(0);
    _destination = PanelDestination.overview;
    _taskSection = 0;
    _scriptSection = 0;
  }

  void _selectDestination(PanelDestination destination) {
    if (destination == _destination) return;
    FocusScope.of(context).unfocus();
    final firstVisit = !_visitedDestinations.contains(destination);
    setState(() {
      _destination = destination;
      _visitedDestinations.add(destination);
    });
    if (firstVisit && destination == PanelDestination.tasks) {
      unawaited(_loadTaskPage());
    }
  }

  Future<void> _disconnect() async {
    final api = _api;
    if (api != null) {
      try {
        await api.logout();
      } catch (_) {}
      api.close();
    }
    await widget.credentialStore.delete(widget.server.url);
    if (!mounted || !identical(_api, api)) return;
    setState(() {
      _resetWorkspace();
      _api = null;
      _dashboardManager = null;
      _manager = null;
      _recordsManager = null;
      _logCleanupManager = null;
      _tasks = const [];
      _taskPage = null;
      _selectedTaskIds.clear();
      _selectedTaskSnapshots.clear();
      _pendingTaskAction = null;
      _lastTaskAction = null;
      _busyTaskId = null;
      _taskPageRequest++;
      _taskPageLoading = false;
      _dashboard = null;
      _loading = false;
      _dashboardLoading = false;
      _hasCredential = false;
      _error = null;
    });
  }

  Future<void> _openManagement(PanelManagementAction action) async {
    switch (action) {
      case PanelManagementAction.environment:
        await _openGlobalEnvironment();
      case PanelManagementAction.config:
        await _openPanelConfig();
      case PanelManagementAction.runtime:
        await _openRuntimeDependencies();
      case PanelManagementAction.proxies:
        await _openProxies();
      case PanelManagementAction.notifications:
        await _openNotifications();
      case PanelManagementAction.backup:
        await _openBackup();
      case PanelManagementAction.maintenance:
        await _openMaintenance();
      case PanelManagementAction.recovery:
        await _openActionRecovery();
      case PanelManagementAction.web:
        await _openWebPanel();
    }
  }

  Widget _retainedPage(String name) => _retainedPages.putIfAbsent(name, () {
    final api = _api!;
    Future<void> unauthorized(Object error) async {
      await _expireSession(error, expectedActive: api);
    }

    return switch (name) {
      'collections' => PanelCollectionsView(
        key: _collectionsKey,
        manager: _manager!,
        onUnauthorized: unauthorized,
      ),
      'files' => PanelScriptFilesView(
        key: _filesKey,
        embedded: true,
        manager: PanelScriptFilesManager(api),
        importManager: PanelScriptImportManager(api),
        pullManager: PanelScriptPullManager(api),
        debugManager: PanelScriptDebugManager(api),
        onUnauthorized: unauthorized,
      ),
      'online' => PanelOnlineScriptsView(
        key: _onlineScriptsKey,
        manager: PanelOnlineScriptsManager(api),
        onUnauthorized: unauthorized,
      ),
      'records' => PanelRecordsView(
        key: _recordsKey,
        manager: _recordsManager!,
        cleanupManager: _logCleanupManager,
        onUnauthorized: unauthorized,
      ),
      _ => throw StateError('Unknown panel page: $name'),
    };
  });

  Widget _sectionTabs({
    required Key key,
    required List<String> labels,
    required int selected,
    required ValueChanged<int> onSelected,
    required List<Widget> children,
  }) => DefaultTabController(
    key: key,
    length: labels.length,
    initialIndex: selected,
    child: Column(
      children: [
        TabBar(
          onTap: onSelected,
          tabs: [for (final label in labels) Tab(text: label)],
        ),
        Expanded(
          child: IndexedStack(
            index: selected,
            children: [
              for (var index = 0; index < children.length; index++)
                TickerMode(enabled: index == selected, child: children[index]),
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return PanelWorkspace(
      panelName: widget.server.name,
      panelUrl: widget.server.url,
      connected: _hasCredential && _manager != null,
      destination: _destination,
      onDestinationSelected: _selectDestination,
      actions: [
        if (_destination != PanelDestination.manage)
          IconButton(
            tooltip: '刷新${_destination.label}',
            onPressed: _manager == null || _loading || _dashboardLoading
                ? null
                : _refreshSelectedTab,
            icon: const Icon(Icons.refresh),
          ),
        if (_hasCredential &&
            _manager != null &&
            _destination == PanelDestination.tasks &&
            _taskSection == 0)
          IconButton(
            tooltip: '新建任务',
            onPressed: _loading ? null : _createTask,
            icon: const Icon(Icons.add),
          ),
        PopupMenuButton<String>(
          tooltip: '面板选项',
          onSelected: (value) async {
            if (value == 'auth') await _signIn();
            if (value == 'web') await _openWebPanel();
            if (value == 'logout') await _disconnect();
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'auth', child: Text('更换 Token')),
            const PopupMenuItem(value: 'web', child: Text('打开 Web 面板')),
            if (_hasCredential)
              const PopupMenuItem(value: 'logout', child: Text('断开原生连接')),
          ],
        ),
      ],
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading && _manager == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!_hasCredential) return _buildSignInPrompt(context);
    if (_manager == null && _error != null) {
      return _buildConnectionError(context);
    }
    return IndexedStack(
      index: _destination.index,
      children:
          <Widget>[
                _buildDashboardBody(context),
                if (_visitedDestinations.contains(PanelDestination.tasks))
                  _sectionTabs(
                    key: const ValueKey('task-sections'),
                    labels: const ['任务列表', '合集'],
                    selected: _taskSection,
                    onSelected: (index) => setState(() {
                      _taskSection = index;
                      _visitedTaskSections.add(index);
                    }),
                    children: [
                      _buildTaskBody(context),
                      if (_visitedTaskSections.contains(1))
                        _retainedPage('collections')
                      else
                        const SizedBox.shrink(),
                    ],
                  )
                else
                  const SizedBox.shrink(),
                if (_visitedDestinations.contains(PanelDestination.scripts))
                  _sectionTabs(
                    key: const ValueKey('script-sections'),
                    labels: const ['面板文件', '在线脚本'],
                    selected: _scriptSection,
                    onSelected: (index) => setState(() {
                      _scriptSection = index;
                      _visitedScriptSections.add(index);
                    }),
                    children: [
                      _retainedPage('files'),
                      if (_visitedScriptSections.contains(1))
                        _retainedPage('online')
                      else
                        const SizedBox.shrink(),
                    ],
                  )
                else
                  const SizedBox.shrink(),
                if (_visitedDestinations.contains(PanelDestination.records))
                  _retainedPage('records')
                else
                  const SizedBox.shrink(),
                PanelManagementView(onSelected: _openManagement),
              ]
              .asMap()
              .entries
              .map(
                (entry) => TickerMode(
                  enabled: entry.key == _destination.index,
                  child: entry.value,
                ),
              )
              .toList(),
    );
  }

  Widget _buildTaskBody(BuildContext context) {
    final taskPage = _taskPage;
    final visible = taskPage?.items ?? const <PanelTaskSummary>[];
    final visibleIds = visible.map((task) => task.id).toSet();
    final allVisibleSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedTaskIds.contains);
    return RefreshIndicator(
      onRefresh: () async => _loadTaskPage(page: taskPage?.page ?? 1),
      child: CustomScrollView(
        key: const PageStorageKey('panel-task-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              children: [
                if (_error != null)
                  MaterialBanner(
                    content: Text(_error!),
                    actions: [
                      TextButton(onPressed: _refresh, child: const Text('重试')),
                    ],
                  ),
                if (_loading || _taskPageLoading)
                  const LinearProgressIndicator(minHeight: 2),
                if (_taskError != null)
                  MaterialBanner(
                    content: Text(_taskError!),
                    actions: [
                      TextButton(
                        onPressed: () =>
                            _loadTaskPage(page: taskPage?.page ?? 1),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                _taskActionBanner(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    children: [
                      TextField(
                        controller: _searchController,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search),
                          hintText: '搜索任务',
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清除搜索',
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _query = '');
                                    unawaited(_loadTaskPage());
                                  },
                                  icon: const Icon(Icons.close),
                                ),
                        ),
                        onSubmitted: (value) {
                          setState(() => _query = value.trim());
                          unawaited(_loadTaskPage());
                        },
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<_TaskFilter>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: _TaskFilter.all,
                              label: Text('全部'),
                            ),
                            ButtonSegment(
                              value: _TaskFilter.running,
                              label: Text(
                                '运行',
                                maxLines: 1,
                                softWrap: false,
                                semanticsLabel: '筛选运行中的任务',
                              ),
                            ),
                            ButtonSegment(
                              value: _TaskFilter.enabled,
                              label: Text(
                                '启用',
                                maxLines: 1,
                                softWrap: false,
                                semanticsLabel: '筛选已启用的任务',
                              ),
                            ),
                            ButtonSegment(
                              value: _TaskFilter.disabled,
                              label: Text(
                                '停用',
                                maxLines: 1,
                                softWrap: false,
                                semanticsLabel: '筛选已停用的任务',
                              ),
                            ),
                          ],
                          selected: {_filter},
                          onSelectionChanged: (value) {
                            setState(() => _filter = value.first);
                            unawaited(_loadTaskPage());
                          },
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                taskPage == null ? '' : '${taskPage.total} 项',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ),
                          Text(_sortLabel(_sort)),
                          IconButton(
                            tooltip: _sortOrder == 'desc' ? '降序' : '升序',
                            onPressed: () {
                              setState(
                                () => _sortOrder = _sortOrder == 'desc'
                                    ? 'asc'
                                    : 'desc',
                              );
                              unawaited(_loadTaskPage());
                            },
                            icon: Icon(
                              _sortOrder == 'desc' ? Icons.south : Icons.north,
                            ),
                          ),
                          PopupMenuButton<String>(
                            tooltip: '任务排序',
                            onSelected: (value) {
                              setState(() => _sort = value);
                              unawaited(_loadTaskPage());
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'default',
                                child: Text('默认排序'),
                              ),
                              PopupMenuItem(value: 'name', child: Text('按名称')),
                              PopupMenuItem(
                                value: 'recent_run',
                                child: Text('最近运行'),
                              ),
                              PopupMenuItem(
                                value: 'last_run',
                                child: Text('最后运行'),
                              ),
                              PopupMenuItem(
                                value: 'created',
                                child: Text('创建时间'),
                              ),
                            ],
                            child: const Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(Icons.sort, size: 20),
                            ),
                          ),
                        ],
                      ),
                      if (visible.isNotEmpty)
                        Row(
                          children: [
                            Checkbox(
                              value: allVisibleSelected,
                              onChanged: _busyTaskId != null
                                  ? null
                                  : (value) => setState(() {
                                      if (value == true) {
                                        _selectedTaskIds.addAll(visibleIds);
                                        for (final task in visible) {
                                          _selectedTaskSnapshots[task.id] =
                                              task;
                                        }
                                      } else {
                                        _selectedTaskIds.removeAll(visibleIds);
                                        _selectedTaskSnapshots.removeWhere(
                                          (id, _) => visibleIds.contains(id),
                                        );
                                      }
                                    }),
                            ),
                            Expanded(
                              child: Text(
                                _selectedTaskIds.isEmpty
                                    ? '选择当前页'
                                    : '已选 ${_selectedTaskIds.length} 个任务',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (_selectedTaskIds.isNotEmpty)
                              PopupMenuButton<String>(
                                tooltip: '批量操作',
                                enabled: _busyTaskId == null,
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'enable',
                                    child: Text('启用'),
                                  ),
                                  PopupMenuItem(
                                    value: 'disable',
                                    child: Text('停用'),
                                  ),
                                  PopupMenuItem(
                                    value: 'run',
                                    child: Text('立即运行'),
                                  ),
                                  PopupMenuItem(
                                    value: 'stop',
                                    child: Text('停止运行'),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text('删除'),
                                  ),
                                  PopupMenuItem(
                                    value: 'assign_collection',
                                    child: Text('加入合集'),
                                  ),
                                  PopupMenuItem(
                                    value: 'clear_collection',
                                    child: Text('移出合集'),
                                  ),
                                ],
                                onSelected: (action) {
                                  if (action == 'assign_collection' ||
                                      action == 'clear_collection') {
                                    _performMembershipAction(action);
                                  } else {
                                    _performTaskAction(
                                      action,
                                      _selectedTaskIds.toList(growable: false),
                                    );
                                  }
                                },
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (visible.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Column(
                children: [
                  const SizedBox(height: 80),
                  Icon(
                    taskPage?.total == 0 ? Icons.task_alt : Icons.search_off,
                    size: 36,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Text(
                      taskPage == null
                          ? '正在读取任务'
                          : taskPage.total == 0
                          ? '没有匹配的任务'
                          : '暂无任务',
                    ),
                  ),
                ],
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              sliver: SliverList.separated(
                itemCount: visible.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (context, index) =>
                    _buildTaskRow(context, visible[index]),
              ),
            ),
          if (taskPage != null && taskPage.pages > 1)
            SliverToBoxAdapter(
              child: _TaskPageControls(
                page: taskPage.page,
                pages: taskPage.pages,
                onPage: (page) => _loadTaskPage(page: page),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDashboardBody(BuildContext context) {
    if (!_foreground) return const SizedBox.shrink();
    return PanelDashboardView(
      snapshot: _dashboard,
      tasks: _tasks,
      loading: _dashboardLoading || _loading,
      error: _error,
      onRefresh: _refreshOverview,
      onOpenTasks: () => _selectDestination(PanelDestination.tasks),
      onOpenRecords: () => _selectDestination(PanelDestination.records),
      onOpenTask: (id, name) => unawaited(_openTaskById(id, name)),
    );
  }

  Widget _buildTaskRow(BuildContext context, PanelTaskSummary task) {
    final busy = _busyTaskId == task.id || _busyTaskId == '*';
    final selected = _selectedTaskIds.contains(task.id);
    final status = task.running
        ? '${task.executionLabel}${task.pid == null || task.pid == '-' ? '' : ' · PID ${task.pid}'}'
        : task.enabled
        ? '已启用'
        : '已停用';
    final detail = [
      if (task.cron.trim().isNotEmpty) task.cron.trim(),
      '运行 ${task.runCount} 次',
      status,
    ].join('  ·  ');
    void open() => _selectedTaskIds.isNotEmpty
        ? _toggleTaskSelection(task, !selected)
        : unawaited(_openTaskDetails(task));
    final title = Row(
      children: [
        Expanded(
          child: Text(task.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
        if (task.pinned) ...[
          const SizedBox(width: 6),
          Icon(
            Icons.push_pin,
            size: 16,
            color: Theme.of(context).colorScheme.tertiary,
          ),
        ],
      ],
    );
    final selection = Checkbox(
      value: selected,
      onChanged: busy
          ? null
          : (value) => _toggleTaskSelection(task, value == true),
    );
    final menu = busy
        ? const SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : PopupMenuButton<String>(
            tooltip: '任务操作',
            enabled: _busyTaskId == null,
            onSelected: (action) => _perform(task, action),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'details', child: const Text('查看详情')),
              PopupMenuItem(
                value: task.running ? 'stop' : 'run',
                child: Text(task.running ? '停止运行' : '立即运行'),
              ),
              PopupMenuItem(
                value: task.enabled ? 'disable' : 'enable',
                child: Text(task.enabled ? '停用任务' : '启用任务'),
              ),
              PopupMenuItem(
                value: task.pinned ? 'unpin' : 'pin',
                child: Text(task.pinned ? '取消置顶' : '置顶任务'),
              ),
              const PopupMenuItem(value: 'copy', child: Text('复制任务')),
              const PopupMenuItem(value: 'delete', child: Text('删除任务')),
            ],
          );
    return LayoutBuilder(
      builder: (context, constraints) => Card(
        child:
            constraints.maxWidth < MediaQuery.textScalerOf(context).scale(300)
            ? InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: open,
                onLongPress: () => _toggleTaskSelection(task, !selected),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title,
                      const SizedBox(height: 6),
                      Text(
                        detail,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Row(children: [selection, const Spacer(), menu]),
                    ],
                  ),
                ),
              )
            : ListTile(
                onTap: open,
                onLongPress: () => _toggleTaskSelection(task, !selected),
                title: title,
                subtitle: Text(
                  detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                leading: selection,
                trailing: menu,
              ),
      ),
    );
  }

  String _sortLabel(String sort) => switch (sort) {
    'name' => '名称',
    'recent_run' => '最近运行',
    'last_run' => '最后运行',
    'created' => '创建时间',
    _ => '默认排序',
  };

  Widget _buildSignInPrompt(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline, size: 36),
            const SizedBox(height: 12),
            Text('连接到 ${widget.server.name}', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _signIn,
              icon: const Icon(Icons.lock_open),
              label: const Text('连接面板'),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _setupPanel,
              icon: const Icon(Icons.settings_outlined),
              label: const Text('首次设置'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _buildConnectionError(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_outlined, size: 36),
          const SizedBox(height: 12),
          Text(_error ?? '无法连接到面板', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _signIn,
                icon: const Icon(Icons.key),
                label: const Text('更换 Token'),
              ),
              FilledButton.tonalIcon(
                onPressed: _loadSavedCredential,
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
