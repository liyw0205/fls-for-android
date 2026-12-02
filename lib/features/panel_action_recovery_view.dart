import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_time.dart';
import '../models/panel_proxy_check.dart';
import '../models/panel_notify_delivery.dart';
import '../services/panel_action_recovery.dart';
import '../services/panel_action_store.dart';
import '../services/panel_api_client.dart';
import '../services/panel_script_files_manager.dart';
import 'panel_script_rename_recovery_view.dart';
import 'panel_directory_delete_view.dart';
import '../services/panel_directory_delete_manager.dart';
import '../services/panel_script_transfer_manager.dart';
import 'panel_script_transfer_recovery.dart';
import '../services/panel_runtime_deps_manager.dart';
import 'panel_environment_recovery.dart';
import '../services/panel_log_cleanup_actions.dart';
import 'panel_log_cleanup_recovery.dart';
import '../services/panel_backup_manager.dart';
import 'panel_backup_original_view.dart';
import 'panel_backup_maintenance_original_view.dart';
import 'panel_backup_view.dart';
import 'panel_restore_recovery_view.dart';
import '../services/panel_script_debug_manager.dart';
import 'panel_script_debug_view.dart';
import 'panel_script_debug_original.dart';
import '../services/panel_online_scripts_manager.dart';
import 'panel_online_script_admin_view.dart';
import 'panel_online_scripts_view.dart';

class PanelActionRecoveryView extends StatefulWidget {
  const PanelActionRecoveryView({
    super.key,
    required this.manager,
    required this.onUnauthorized,
  });

  final PanelActionRecoveryManager manager;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelActionRecoveryView> createState() =>
      _PanelActionRecoveryViewState();
}

class _PanelActionRecoveryViewState extends State<PanelActionRecoveryView>
    with WidgetsBindingObserver {
  List<PanelActionRecord>? _records;
  final _results = <String, PanelActionReceipt>{};
  final _errors = <String, String>{};
  final _transferManagers = <String, PanelScriptTransferManager>{};
  final _environmentManagers = <String, PanelRuntimeDepsManager>{};
  final _logActions = <String, PanelLogCleanupActions>{};
  final _backupManagers = <String, PanelBackupManager>{};
  String? _error;
  String? _busy;
  int _generation = 0;
  bool _active = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant PanelActionRecoveryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      _generation++;
      _records = null;
      _results.clear();
      _errors.clear();
      _transferManagers.clear();
      _environmentManagers.clear();
      _logActions.clear();
      _backupManagers.clear();
      unawaited(_load());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    _generation++;
    if (_active) unawaited(_load());
  }

  @override
  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  String _key(PanelActionRecord record) =>
      '${record.installationId}/${record.kind}/${record.requestId}';

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _error = null;
      _busy = null;
    });
    try {
      final records = await widget.manager.load();
      if (!mounted || !_active || generation != _generation) return;
      setState(() => _records = records);
    } catch (_) {
      if (!mounted || !_active || generation != _generation) return;
      setState(() => _error = '手机操作记录无法读取，原记录已保留');
    }
  }

  Future<void> _query(PanelActionRecord record) async {
    if (_busy != null || !_active) return;
    final key = _key(record);
    final generation = ++_generation;
    final manager = widget.manager;
    void check() {
      if (!mounted ||
          !_active ||
          generation != _generation ||
          ModalRoute.of(context)?.isCurrent != true ||
          !identical(manager, widget.manager)) {
        throw const PanelApiException('页面状态已变化，已忽略迟到响应');
      }
    }

    setState(() {
      _busy = key;
      _errors.remove(key);
      _results.remove(key);
    });
    try {
      final receipt = await manager.query(record, beforeAcceptResponse: check);
      if (!mounted || !_active || generation != _generation) return;
      setState(() {
        _results[key] = receipt;
        _busy = null;
      });
    } catch (error) {
      if (!mounted || !_active || generation != _generation) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await widget.onUnauthorized(error);
        return;
      }
      setState(() {
        _errors[key] = error.toString();
        _busy = null;
      });
    }
  }

  void _openRecovery(PanelActionRecord record, String restoreId) {
    if (!mounted || !_active || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final manager = PanelBackupManager(
      widget.manager.api,
      recoveryRestoreId: restoreId,
      expectedInstallation: record.installationId,
    );
    final onUnauthorized = widget.onUnauthorized;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PanelRestoreRecoveryView(
          manager: manager,
          onUnauthorized: onUnauthorized,
        ),
      ),
    );
  }

  Future<void> _remove(PanelActionRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移除手机记录？'),
        content: const Text('面板上的操作及回执会保留。结果未知的操作仍需核对，移除后无法从此处找回。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !_active) return;
    try {
      await widget.manager.store.remove(record);
      if (mounted && _active) await _load();
    } catch (_) {
      if (mounted && _active) setState(() => _error = '手机记录移除失败，原记录已保留');
    }
  }

  String _label(PanelActionRecord record) => switch (record.kind) {
    'collection_save' => '保存合集',
    'collection_delete' => '删除合集',
    'task_config' => '保存任务配置',
    'task_save' => '任务新建或编辑',
    'script_file' => '文件新建、编辑或删除',
    'script_rename' => '改名与恢复操作',
    'script_directory_delete' => '目录删除',
    'script_transfer' => '脚本拉取、导入与取消',
    'script_debug' => '脚本调试启动与停止',
    'online_script_source' => '脚本源管理',
    'online_script_task' => '在线任务导入与同步',
    'online_script_install' => '在线脚本安装',
    'environment' => '运行环境操作',
    'log_cleanup' => '日志清理与现场核对',
    'backup' => '备份创建、删除与取消',
    'backup_preflight' => '备份预检查上传与取消',
    'backup_restore' => '恢复提交与目录处理',
    'backup_followup' => '恢复后续处理',
    'backup_maintenance' => '独立现场维护',
    'source_job' => '源码刷新与切换',
    'panel_control' => '面板重启与停止',
    'panel_time' => '面板时间与调度',
    'global_env' => '全局变量操作',
    'config_save' => '保存应用配置',
    'config_apply' => '应用已保存配置',
    'proxy_config' => '代理配置操作',
    'proxy_check' => '代理检测',
    'notify_config' => '通知配置操作',
    'notify_delivery' => '通知投递',
    _ => '任务操作',
  };

  String _status(String status) => switch (status) {
    'succeeded' => '已完成',
    'skipped' => '已跳过',
    'failed' => '失败',
    'not_attempted' => '未尝试',
    _ => '结果未知',
  };

  Future<void> _openRename(PanelActionReceipt receipt) async {
    final manager = widget.manager;
    final files = PanelScriptFilesManager(manager.api);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PanelScriptRenameRecoveryView(
          manager: files,
          requestId: receipt.record.requestId,
          operationId: receipt.scriptRename!.operationId,
          installationId: receipt.record.installationId,
          isCurrent: () =>
              mounted && _active && identical(widget.manager, manager),
          onUnauthorized: widget.onUnauthorized,
        ),
      ),
    );
  }

  Future<void> _openDirectoryDelete(PanelActionReceipt receipt) async {
    final manager = widget.manager;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PanelDirectoryDeleteView(
          manager: PanelDirectoryDeleteManager(manager.api),
          requestId: receipt.record.requestId,
          installationId: receipt.record.installationId,
          isCurrent: () =>
              mounted && _active && identical(widget.manager, manager),
          onUnauthorized: widget.onUnauthorized,
        ),
      ),
    );
  }

  Future<void> _showResults(PanelActionReceipt receipt) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: FractionallySizedBox(
            heightFactor: 0.8,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('逐项结果 · ${receipt.results.length} 项'),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: receipt.results.length,
                    itemBuilder: (context, index) {
                      final result = receipt.results[index];
                      return ListTile(
                        title: Text(result.targetId),
                        subtitle: Text(_status(result.status)),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('原操作记录'),
      actions: [
        IconButton(
          tooltip: '刷新手机记录',
          onPressed: _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Column(
      children: [
        if (_error != null)
          MaterialBanner(
            content: Text(_error!),
            actions: [TextButton(onPressed: _load, child: const Text('重试'))],
          ),
        if (_busy != null || _records == null && _error == null)
          const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _records?.isEmpty == true
              ? const Center(child: Text('暂无操作记录'))
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _records?.length ?? 0,
                  separatorBuilder: (_, _) => const Divider(height: 24),
                  itemBuilder: (context, index) {
                    final record = _records![index];
                    final key = _key(record);
                    final receipt = _results[key];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _label(record),
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                            IconButton(
                              tooltip: '查询原请求',
                              onPressed: _busy == null
                                  ? () => _query(record)
                                  : null,
                              icon: const Icon(Icons.sync),
                            ),
                            IconButton(
                              tooltip: '移除手机记录',
                              onPressed: _busy == null
                                  ? () => _remove(record)
                                  : null,
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                        Text(
                          record.createdAt
                              .toLocal()
                              .toString()
                              .split('.')
                              .first,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        SelectableText(
                          record.requestId,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          receipt == null
                              ? '待核对'
                              : receipt.onlineInstall != null
                              ? '已读取原安装回执'
                              : receipt.onlineTask != null
                              ? '已读取原在线任务回执'
                              : receipt.onlineSource != null
                              ? '已读取原源管理回执'
                              : receipt.scriptDebug != null
                              ? '已读取原调试回执'
                              : receipt.time != null
                              ? '已读取原时间记录'
                              : receipt.control != null
                              ? '已读取原控制记录'
                              : receipt.sourceJob != null
                              ? '已读取原作业记录'
                              : receipt.state == 'unknown'
                              ? '结果仍未知'
                              : '已读取最终回执',
                        ),
                        if (_errors[key] != null)
                          Text(
                            _errors[key]!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        if (receipt != null) ...[
                          if (receipt.onlineInstall case final install?) ...[
                            Text(install.actionLabel),
                            Text(install.resultLabel),
                            Text(install.stopLabel),
                            Text(install.publicationLabel),
                            Text(install.schedulerLabel),
                            Text(install.explanation),
                            SelectableText('原安装：${install.installId}'),
                            if (install.childInstallId case final child?)
                              SelectableText('重试安装：$child'),
                            TextButton.icon(
                              icon: const Icon(Icons.open_in_new),
                              label: const Text('打开当前安装'),
                              onPressed: _busy != null
                                  ? null
                                  : () {
                                      if (!_active ||
                                          ModalRoute.of(context)?.isCurrent !=
                                              true) {
                                        return;
                                      }
                                      Navigator.of(context).push<void>(
                                        MaterialPageRoute<void>(
                                          builder: (_) =>
                                              PanelOnlineInstallRecordView(
                                                manager:
                                                    PanelOnlineScriptsManager(
                                                      widget.manager.api,
                                                      expectedInstallation:
                                                          record.installationId,
                                                    ),
                                                installId:
                                                    install.currentInstallId,
                                                onUnauthorized:
                                                    widget.onUnauthorized,
                                              ),
                                        ),
                                      );
                                    },
                            ),
                          ],
                          if (receipt.onlineTask case final task?) ...[
                            Text(task.actionLabel),
                            Text(task.resultLabel),
                            Text(task.publicationLabel),
                            Text(task.schedulerLabel),
                            Text(task.explanation),
                            SelectableText('原执行：${task.operationRequestId}'),
                            if (task.refreshRequestId case final refresh?)
                              SelectableText('关联刷新：$refresh'),
                            TextButton.icon(
                              icon: const Icon(Icons.open_in_new),
                              label: const Text('打开当前任务记录'),
                              onPressed: _busy != null
                                  ? null
                                  : () {
                                      if (!_active ||
                                          ModalRoute.of(context)?.isCurrent !=
                                              true) {
                                        return;
                                      }
                                      Navigator.of(context).push<void>(
                                        MaterialPageRoute<void>(
                                          builder: (_) =>
                                              PanelOnlineScriptTaskRecordView(
                                                manager:
                                                    PanelOnlineScriptsManager(
                                                      widget.manager.api,
                                                      expectedInstallation:
                                                          record.installationId,
                                                    ),
                                                requestId:
                                                    task.operationRequestId,
                                                taskImport: task.action
                                                    .startsWith('import_'),
                                                onUnauthorized:
                                                    widget.onUnauthorized,
                                              ),
                                        ),
                                      );
                                    },
                            ),
                          ],
                          if (receipt.onlineSource case final source?) ...[
                            Text(source.actionLabel),
                            Text(source.resultLabel),
                            Text(source.explanation),
                            if (source.refreshRequestId case final refresh?)
                              SelectableText('刷新请求：$refresh'),
                            if (source.originalRequestId case final original?)
                              SelectableText('关联原刷新：$original'),
                            TextButton.icon(
                              icon: const Icon(Icons.open_in_new),
                              label: Text(
                                source.action == 'source_save'
                                    ? '打开当前源 JSON'
                                    : '打开当前刷新',
                              ),
                              onPressed: _busy != null
                                  ? null
                                  : () {
                                      if (!_active ||
                                          ModalRoute.of(context)?.isCurrent !=
                                              true) {
                                        return;
                                      }
                                      final manager = PanelOnlineScriptsManager(
                                        widget.manager.api,
                                        expectedInstallation:
                                            record.installationId,
                                      );
                                      Navigator.of(context).push<void>(
                                        MaterialPageRoute<void>(
                                          builder: (_) =>
                                              source.action == 'source_save'
                                              ? Scaffold(
                                                  appBar: AppBar(
                                                    title: const Text(
                                                      '当前源 JSON',
                                                    ),
                                                  ),
                                                  body:
                                                      PanelOnlineScriptSourceEditorView(
                                                        manager: manager,
                                                        onUnauthorized: widget
                                                            .onUnauthorized,
                                                      ),
                                                )
                                              : PanelOnlineScriptRefreshView(
                                                  manager: manager,
                                                  requestId:
                                                      source.refreshRequestId!,
                                                  onUnauthorized:
                                                      widget.onUnauthorized,
                                                ),
                                        ),
                                      );
                                    },
                            ),
                          ],
                          if (receipt.scriptDebug case final debug?)
                            PanelScriptDebugOriginal(
                              receipt: debug,
                              onOpenCurrent: _busy != null
                                  ? null
                                  : () {
                                      if (!mounted ||
                                          !_active ||
                                          ModalRoute.of(context)?.isCurrent !=
                                              true) {
                                        return;
                                      }
                                      Navigator.of(context).push<void>(
                                        MaterialPageRoute(
                                          builder: (_) => PanelScriptDebugView(
                                            manager: PanelScriptDebugManager(
                                              widget.manager.api,
                                              expectedInstallation:
                                                  record.installationId,
                                            ),
                                            initialRunId: debug.debugId,
                                            onUnauthorized:
                                                widget.onUnauthorized,
                                          ),
                                        ),
                                      );
                                    },
                            ),
                          if (receipt.time case final time?) ...[
                            Text(timeModeLabel(time.mode)),
                            Text(switch (time.phase) {
                              'accepted' => '已保存阶段：请求已受理',
                              'sampling' => '已保存阶段：获取网络时间',
                              'saving' => '已保存阶段：保存时间配置中',
                              'saved' => '已保存阶段：时间配置已保存',
                              'applying' => '已保存阶段：应用调度中',
                              'completed' => '已保存阶段：操作已结束',
                              'rejected' => '已保存阶段：请求已拒绝',
                              _ => '已保存阶段：结果未知',
                            }),
                            Text(switch (time.saved) {
                              true =>
                                time.mode == 'apply'
                                    ? '原请求使用已保存配置'
                                    : '原请求时间配置已保存',
                              false => '原请求未保存时间配置',
                              null => '原请求时间配置保存结果未知',
                            }),
                            Text(switch (time.applyStatus) {
                              'succeeded' => '原请求调度已应用',
                              'failed' => '原请求调度应用失败',
                              'not_started' => '原请求未开始应用调度',
                              _ => '原请求调度应用结果未知',
                            }),
                            Text('当前观察：${time.label}'),
                            Text(
                              time.ownerActive
                                  ? '时间作业执行进程仍在运行'
                                  : '当前未观察到时间作业执行进程',
                            ),
                            if (time.message.isNotEmpty) Text(time.message),
                            if (time.savedRevision.isNotEmpty)
                              SelectableText('原请求配置版本：${time.savedRevision}'),
                            const Text('此记录不代表当前面板时间或当前调度状态'),
                          ],
                          if (receipt.control case final control?) ...[
                            Text(control.action == 'restart' ? '重启面板' : '停止面板'),
                            Text(switch (control.phase) {
                              'accepted' => '已保存阶段：请求已受理',
                              'ready' => '已保存阶段：等待派发',
                              'dispatched' => '已保存阶段：请求已派发',
                              'armed' => '已保存阶段：控制已授权',
                              'start_requested' => '已保存阶段：已请求启动',
                              'start_returned' => '已保存阶段：启动命令已返回',
                              'owner_released' => '已保存阶段：原进程已释放',
                              'rejected' => '已保存阶段：未获执行授权',
                              _ => '已保存阶段：结果未知',
                            }),
                            Text('当前观察：${control.label}'),
                            Text(
                              control.dispatcherActive
                                  ? '控制调度进程仍在运行'
                                  : '当前未观察到控制调度进程',
                            ),
                            if (control.message.isNotEmpty)
                              Text(control.message),
                            SelectableText('原实例：${control.instanceId}'),
                            SelectableText('原启动：${control.bootId}'),
                            if (control.observedBootId case final boot?)
                              SelectableText('新启动：$boot'),
                            Text(
                              control.action == 'stop'
                                  ? '连接中断或原进程释放不能确认面板已停止'
                                  : '启动命令返回不能单独确认面板重启完成',
                            ),
                          ],
                          if (receipt.sourceJob case final job?) ...[
                            Text(job.action == 'refresh' ? '刷新远程源码' : '切换源码'),
                            Text(switch (job.checkpointStatus) {
                              'accepted' => '已保存阶段：请求已受理',
                              'running' => '已保存阶段：执行中',
                              'succeeded' => '已保存阶段：操作已完成',
                              'rejected' => '已保存阶段：操作已拒绝',
                              'unknown' => '已保存阶段：结果未知',
                              _ => '旧版面板未提供独立持久阶段',
                            }),
                            Text('最后记录阶段：${job.events.last.label}'),
                            Text('当前观察：${job.label}'),
                            if (job.message.isNotEmpty) Text(job.message),
                            Text(
                              job.ownerActive ? '执行进程仍持有作业' : '当前未观察到作业执行进程',
                            ),
                            if (job.resourcesActive) const Text('维护资源仍被占用'),
                            SelectableText('原源码：${job.expectedHead}'),
                            if (job.target.isNotEmpty)
                              SelectableText('目标源码：${job.target}'),
                            if (job.after.isNotEmpty)
                              SelectableText('完成时源码：${job.after}'),
                            const Text('运行版本尚未由此记录确认'),
                          ],
                          if (receipt.backupMaintenance case final maintenance?)
                            PanelBackupMaintenanceOriginalView(
                              key: ValueKey(key),
                              manager: _backupManagers.putIfAbsent(
                                key,
                                () => PanelBackupManager(widget.manager.api),
                              ),
                              requestId: record.requestId,
                              expectedInstallation: record.installationId,
                              initialReceipt: maintenance,
                              onOpenRecovery:
                                  const {
                                    'recover_directories',
                                    'finalize_directories',
                                  }.contains(maintenance.action)
                                  ? () => _openRecovery(
                                      record,
                                      maintenance.restoreId!,
                                    )
                                  : null,
                              isCurrent: () =>
                                  mounted &&
                                  _active &&
                                  _records?.contains(record) == true,
                              onUnauthorized: widget.onUnauthorized,
                            ),
                          if (receipt.backupFollowup case final followup?)
                            PanelBackupOriginalView.followup(
                              key: ValueKey(key),
                              manager: _backupManagers.putIfAbsent(
                                key,
                                () => PanelBackupManager(widget.manager.api),
                              ),
                              requestId: record.requestId,
                              expectedInstallation: record.installationId,
                              initialFollowupReceipt: followup,
                              onOpenRecovery: () =>
                                  _openRecovery(record, followup.restoreId),
                              isCurrent: () =>
                                  mounted &&
                                  _active &&
                                  _records?.contains(record) == true,
                              onUnauthorized: widget.onUnauthorized,
                              onOpenRestore: (current) {
                                _openRecovery(record, current.requestId);
                              },
                            ),
                          if (receipt.backupRestore case final restore?)
                            PanelBackupOriginalView.restore(
                              key: ValueKey(key),
                              manager: _backupManagers.putIfAbsent(
                                key,
                                () => PanelBackupManager(
                                  widget.manager.api,
                                  recoveryRestoreId: restore.restoreId,
                                  expectedInstallation: record.installationId,
                                ),
                              ),
                              requestId: record.requestId,
                              expectedInstallation: record.installationId,
                              initialRestoreReceipt: restore,
                              onOpenRecovery: () =>
                                  _openRecovery(record, restore.restoreId),
                              isCurrent: () =>
                                  mounted &&
                                  _active &&
                                  _records?.contains(record) == true,
                              onUnauthorized: widget.onUnauthorized,
                              onOpenRestore: (current) {
                                _openRecovery(record, current.requestId);
                              },
                            ),
                          if (receipt.backupPreflight case final preflight?)
                            PanelBackupOriginalView.preflight(
                              key: ValueKey(key),
                              manager: _backupManagers.putIfAbsent(
                                key,
                                () => PanelBackupManager(widget.manager.api),
                              ),
                              requestId: record.requestId,
                              expectedInstallation: record.installationId,
                              initialPreflightReceipt: preflight,
                              isCurrent: () =>
                                  mounted &&
                                  _active &&
                                  _records?.contains(record) == true,
                              onUnauthorized: widget.onUnauthorized,
                              onOpenPreflight: (current) {
                                final manager = PanelBackupManager(
                                  widget.manager.api,
                                );
                                final onUnauthorized = widget.onUnauthorized;
                                Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) => PanelBackupView(
                                      manager: manager,
                                      initialPreflight: current,
                                      onUnauthorized: onUnauthorized,
                                    ),
                                  ),
                                );
                              },
                            ),
                          if (receipt.backup case final backup?)
                            PanelBackupOriginalView(
                              key: ValueKey(key),
                              manager: _backupManagers.putIfAbsent(
                                key,
                                () => PanelBackupManager(widget.manager.api),
                              ),
                              requestId: record.requestId,
                              expectedInstallation: record.installationId,
                              initialReceipt: backup,
                              isCurrent: () =>
                                  mounted &&
                                  _active &&
                                  _records?.contains(record) == true,
                              onUnauthorized: widget.onUnauthorized,
                            ),
                          if (receipt.logCleanup case final cleanup?)
                            PanelLogCleanupRecoveryView(
                              key: ValueKey(key),
                              actions: _logActions.putIfAbsent(
                                key,
                                () =>
                                    PanelLogCleanupActions(widget.manager.api),
                              ),
                              requestId: record.requestId,
                              expectedInstallation: record.installationId,
                              initialReceipt: cleanup,
                              isCurrent: () =>
                                  mounted &&
                                  _active &&
                                  _records?.contains(record) == true,
                              onUnauthorized: widget.onUnauthorized,
                            ),
                          if (receipt.environment case final environment?)
                            PanelEnvironmentRecovery(
                              key: ValueKey(key),
                              manager: _environmentManagers.putIfAbsent(
                                key,
                                () =>
                                    PanelRuntimeDepsManager(widget.manager.api),
                              ),
                              requestId: record.requestId,
                              expectedInstallation: record.installationId,
                              initialReceipt: environment,
                              isCurrent: () =>
                                  mounted &&
                                  _active &&
                                  _records?.contains(record) == true,
                              onUnauthorized: widget.onUnauthorized,
                            ),
                          if (receipt.scriptTransfer case final transfer?)
                            PanelScriptTransferRecovery(
                              key: ValueKey(key),
                              manager: _transferManagers.putIfAbsent(
                                key,
                                () => PanelScriptTransferManager(
                                  widget.manager.api,
                                ),
                              ),
                              requestId: record.requestId,
                              expectedInstallation: record.installationId,
                              initialReceipt: transfer,
                              isCurrent: () =>
                                  mounted &&
                                  _active &&
                                  _records?.contains(record) == true,
                              onUnauthorized: widget.onUnauthorized,
                            ),
                          if (receipt.directoryDelete case final deletion?) ...[
                            Text(deletion.label),
                            Text(
                              '原次已确认删除 ${deletion.deleted} / ${deletion.total} 项',
                            ),
                            TextButton.icon(
                              onPressed: _active && _busy == null
                                  ? () => _openDirectoryDelete(receipt)
                                  : null,
                              icon: const Icon(Icons.folder_delete_outlined),
                              label: const Text('查看目录删除'),
                            ),
                          ],
                          if (receipt.scriptRename case final rename?) ...[
                            Text(rename.actionLabel),
                            Text(rename.resultLabel),
                            Text(rename.reloadLabel),
                            TextButton.icon(
                              onPressed: _active && _busy == null
                                  ? () => _openRename(receipt)
                                  : null,
                              icon: const Icon(Icons.drive_file_rename_outline),
                              label: const Text('查看改名与恢复'),
                            ),
                          ],
                          if (receipt.scriptFile case final file?) ...[
                            Text(file.actionLabel),
                            Text(file.resultLabel),
                            const Text('原回执不代表当前文件状态'),
                          ],
                          if (receipt.taskSave case final save?) ...[
                            Text(
                              save.action == 'create' ? '原请求新建任务' : '原请求编辑任务',
                            ),
                            SelectableText('任务：${save.taskId}'),
                            Text(switch (save.reloadStatus) {
                              'succeeded' => '原次调度器重载已完成',
                              'failed' => '原次调度器重载失败',
                              'not_attempted' => '原次未尝试重载调度器',
                              _ => '原次调度器重载结果未知',
                            }),
                            const Text('原回执不代表当前任务内容或调度器状态'),
                          ],
                          if (receipt.notifyDelivery case final delivery?) ...[
                            Text(
                              '${delivery.action == 'test' ? '测试通知' : '重新投递'} · 第 ${delivery.attempt} 次',
                            ),
                            SelectableText('投递：${delivery.deliveryId}'),
                            Text(notifyDeliveryLabel(delivery.status)),
                            Text(notifyDeliveryMessage(delivery.code)),
                            const Text('仅表示原次尝试，不代表当前投递状态'),
                          ],
                          if (receipt.proxyCheck case final check?) ...[
                            Text(
                              '${check.kind == 'test' ? '连接检测' : '质量检测'} · ${proxyCheckStateLabel(check.status)}',
                            ),
                            Text(
                              check.source == 'draft'
                                  ? '原检测使用未保存草稿'
                                  : '原检测使用已保存代理',
                            ),
                            const Text('原检测结果不代表当前代理质量'),
                            Text(
                              '已记录 ${check.completed} / ${check.items.length} 项结果',
                            ),
                            if (check.retryOf.isNotEmpty)
                              SelectableText('原检测：${check.retryOf}'),
                            if (check.errorCode.isNotEmpty)
                              Text(proxyCheckErrorLabel(check.errorCode)),
                            for (var i = 0; i < check.items.length; i++) ...[
                              const SizedBox(height: 8),
                              Text(
                                '检测项 ${i + 1} · ${switch (check.items[i].mode) {
                                  'github_git' => 'Git 仓库',
                                  'github_raw' => 'GitHub 文件',
                                  'github_ping' => '代理服务',
                                  _ => 'HTTP 目标',
                                }}',
                              ),
                              Text(_status(check.items[i].status)),
                              if (check.items[i].reachable
                                  case final reachable?)
                                Text(reachable ? '网络可达' : '网络不可达'),
                              if (check.items[i].statusCode case final code?)
                                Text(
                                  'HTTP $code · ${check.items[i].httpSuccess == true ? '目标响应成功' : '目标返回非成功状态'}',
                                ),
                              if (check.items[i].elapsedMs case final elapsed?)
                                Text('$elapsed ms'),
                              if (check.items[i].errorCode.isNotEmpty)
                                Text(
                                  proxyCheckErrorLabel(
                                    check.items[i].errorCode,
                                  ),
                                ),
                            ],
                          ],
                          if (record.kind == 'proxy_config') ...[
                            Text(switch (receipt.action) {
                              'new' => '新增代理',
                              'edit' => '编辑代理',
                              'toggle' => '切换代理启用状态',
                              'delete' => '删除代理',
                              _ => '代理操作',
                            }),
                            const Text('原回执不代表当前代理配置'),
                          ],
                          if (record.kind == 'notify_config') ...[
                            Text(switch (receipt.action) {
                              'new' => '新增通知渠道',
                              'edit' => '编辑通知渠道',
                              'toggle' => '切换通知启用状态',
                              'delete' => '删除通知渠道',
                              'default' => '保存默认通知渠道选择',
                              _ => '通知配置操作',
                            }),
                            const Text('原回执不代表当前通知配置'),
                          ],
                          if (record.kind == 'config_apply')
                            const Text('本次仅应用此前已保存的配置')
                          else if (receipt.saved != null &&
                              receipt.onlineSource == null &&
                              receipt.onlineTask == null &&
                              receipt.scriptFile == null &&
                              receipt.scriptRename == null)
                            Text(receipt.saved! ? '原操作已保存' : '原操作未保存'),
                          if (receipt.applyStatus != null) ...[
                            Text(switch (receipt.applyStatus) {
                              'succeeded' => '原配置应用已完成',
                              'failed' => '原配置应用失败',
                              _ => '原配置应用结果未知',
                            }),
                            if (receipt.reauthRequired)
                              const Text('原提交涉及认证变更，请使用当前凭据核对'),
                          ],
                          if (record.kind == 'global_env') ...[
                            Text(switch (receipt.action) {
                              'new' => '新增变量',
                              'edit' => '编辑变量',
                              'delete' => '删除变量',
                              'replace' => '替换全部变量',
                              'import' => '从任务导入变量',
                              _ => '变量操作',
                            }),
                            if (receipt.changedCount != null)
                              Text(
                                '变更 ${receipt.changedCount} 项，跳过 ${receipt.skippedCount} 项',
                              ),
                          ],
                          if (receipt.reloadRequired)
                            const Text('原回执记录调度器仍需重新加载，请先核对当前状态'),
                          if (receipt.cleanupRequired)
                            const Text('原回执记录临时文件清理待处理，请先核对面板状态'),
                          ...receipt.results
                              .take(20)
                              .map(
                                (result) => Text(
                                  '${result.targetId} · ${_status(result.status)}',
                                ),
                              ),
                          if (receipt.results.length > 20)
                            TextButton(
                              onPressed: () => _showResults(receipt),
                              child: Text('查看全部 ${receipt.results.length} 项结果'),
                            ),
                        ],
                      ],
                    );
                  },
                ),
        ),
      ],
    ),
  );
}
