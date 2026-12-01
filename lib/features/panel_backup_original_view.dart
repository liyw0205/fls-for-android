import 'package:flutter/material.dart';

import '../models/panel_backup.dart';
import '../models/panel_backup_receipt.dart';
import '../models/panel_backup_preflight_receipt.dart';
import '../models/panel_backup_restore_receipt.dart';
import '../models/panel_backup_followup_receipt.dart';
import '../services/panel_api_client.dart';
import '../services/panel_backup_manager.dart';

class PanelBackupOriginalView extends StatefulWidget {
  const PanelBackupOriginalView({
    super.key,
    required this.manager,
    required this.requestId,
    required this.isCurrent,
    required this.onUnauthorized,
    this.expectedInstallation,
    this.initialReceipt,
    this.onReceipt,
  }) : preflight = false,
       restore = false,
       followup = false,
       initialFollowupReceipt = null,
       onFollowupReceipt = null,
       initialRestoreReceipt = null,
       onRestoreReceipt = null,
       onCurrentRestore = null,
       onOpenRestore = null,
       onOpenRecovery = null,
       initialPreflightReceipt = null,
       onPreflightReceipt = null,
       onCurrentPreflight = null,
       onOpenPreflight = null;

  const PanelBackupOriginalView.preflight({
    super.key,
    required this.manager,
    required this.requestId,
    required this.isCurrent,
    required this.onUnauthorized,
    this.expectedInstallation,
    this.initialPreflightReceipt,
    this.onPreflightReceipt,
    this.onCurrentPreflight,
    this.onOpenPreflight,
  }) : preflight = true,
       restore = false,
       followup = false,
       initialFollowupReceipt = null,
       onFollowupReceipt = null,
       initialRestoreReceipt = null,
       onRestoreReceipt = null,
       onCurrentRestore = null,
       onOpenRestore = null,
       onOpenRecovery = null,
       initialReceipt = null,
       onReceipt = null;

  const PanelBackupOriginalView.restore({
    super.key,
    required this.manager,
    required this.requestId,
    required this.isCurrent,
    required this.onUnauthorized,
    this.expectedInstallation,
    this.initialRestoreReceipt,
    this.onRestoreReceipt,
    this.onCurrentRestore,
    this.onOpenRestore,
    this.onOpenRecovery,
  }) : restore = true,
       preflight = false,
       followup = false,
       initialFollowupReceipt = null,
       onFollowupReceipt = null,
       initialReceipt = null,
       onReceipt = null,
       initialPreflightReceipt = null,
       onPreflightReceipt = null,
       onCurrentPreflight = null,
       onOpenPreflight = null;

  const PanelBackupOriginalView.followup({
    super.key,
    required this.manager,
    required this.requestId,
    required this.isCurrent,
    required this.onUnauthorized,
    this.expectedInstallation,
    this.initialFollowupReceipt,
    this.onFollowupReceipt,
    this.onCurrentRestore,
    this.onOpenRestore,
    this.onOpenRecovery,
  }) : followup = true,
       restore = true,
       preflight = false,
       initialReceipt = null,
       onReceipt = null,
       initialRestoreReceipt = null,
       onRestoreReceipt = null,
       initialPreflightReceipt = null,
       onPreflightReceipt = null,
       onCurrentPreflight = null,
       onOpenPreflight = null;

  final PanelBackupManager manager;
  final String requestId;
  final bool Function() isCurrent;
  final Future<void> Function(Object) onUnauthorized;
  final String? expectedInstallation;
  final PanelBackupReceipt? initialReceipt;
  final ValueChanged<PanelBackupReceipt>? onReceipt;
  final bool preflight;
  final PanelBackupPreflightReceipt? initialPreflightReceipt;
  final ValueChanged<PanelBackupPreflightReceipt>? onPreflightReceipt;
  final ValueChanged<PanelBackupPreflight>? onCurrentPreflight;
  final ValueChanged<PanelBackupPreflight>? onOpenPreflight;
  final bool restore;
  final bool followup;
  final PanelBackupFollowupReceipt? initialFollowupReceipt;
  final ValueChanged<PanelBackupFollowupReceipt>? onFollowupReceipt;
  final PanelBackupRestoreReceipt? initialRestoreReceipt;
  final ValueChanged<PanelBackupRestoreReceipt>? onRestoreReceipt;
  final ValueChanged<PanelBackupRestore>? onCurrentRestore;
  final ValueChanged<PanelBackupRestore>? onOpenRestore;
  final VoidCallback? onOpenRecovery;

  @override
  State<PanelBackupOriginalView> createState() =>
      _PanelBackupOriginalViewState();
}

class _PanelBackupOriginalViewState extends State<PanelBackupOriginalView>
    with WidgetsBindingObserver {
  PanelBackupReceipt? _receipt;
  PanelBackupPreflightReceipt? _preflightReceipt;
  PanelBackupRestoreReceipt? _restoreReceipt;
  PanelBackupFollowupReceipt? _followupReceipt;
  PanelBackupJob? _current;
  PanelBackupPreflight? _currentPreflight;
  PanelBackupRestore? _currentRestore;
  String? _installation;
  String? _originalError;
  String? _currentError;
  bool _active = true;
  bool _authorized = true;
  bool _busy = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _receipt = widget.initialReceipt;
    _preflightReceipt = widget.initialPreflightReceipt;
    _restoreReceipt = widget.initialRestoreReceipt;
    _followupReceipt = widget.initialFollowupReceipt;
    _installation = widget.expectedInstallation;
    _active =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant PanelBackupOriginalView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.requestId != widget.requestId ||
        oldWidget.preflight != widget.preflight ||
        oldWidget.restore != widget.restore ||
        oldWidget.followup != widget.followup ||
        oldWidget.expectedInstallation != widget.expectedInstallation) {
      _generation++;
      _receipt = widget.initialReceipt;
      _preflightReceipt = widget.initialPreflightReceipt;
      _restoreReceipt = widget.initialRestoreReceipt;
      _followupReceipt = widget.initialFollowupReceipt;
      _installation = widget.expectedInstallation;
      _current = null;
      _currentPreflight = null;
      _currentRestore = null;
      _originalError = null;
      _currentError = null;
      _busy = false;
      _authorized = true;
    } else if (oldWidget.initialReceipt != widget.initialReceipt) {
      _receipt = widget.initialReceipt;
    } else if (oldWidget.initialPreflightReceipt !=
        widget.initialPreflightReceipt) {
      _preflightReceipt = widget.initialPreflightReceipt;
    } else if (oldWidget.initialRestoreReceipt !=
        widget.initialRestoreReceipt) {
      _restoreReceipt = widget.initialRestoreReceipt;
    } else if (oldWidget.initialFollowupReceipt !=
        widget.initialFollowupReceipt) {
      _followupReceipt = widget.initialFollowupReceipt;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _generation++;
    setState(() {
      _active = state == AppLifecycleState.resumed;
      _busy = false;
      _current = null;
      _currentPreflight = null;
      _currentRestore = null;
      _currentError = null;
    });
  }

  @override
  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _visible =>
      mounted &&
      _active &&
      _authorized &&
      widget.isCurrent() &&
      ModalRoute.of(context)?.isCurrent == true;
  bool _valid(int generation) => _visible && generation == _generation;
  void _check(int generation) {
    if (!_valid(generation)) {
      throw const PanelApiException('页面状态已变化，已忽略迟到响应');
    }
  }

  Future<void> _query({bool current = false}) async {
    final targetId = widget.followup
        ? _followupReceipt?.restoreId
        : widget.restore
        ? _restoreReceipt?.restoreId
        : widget.preflight
        ? _preflightReceipt?.preflightId
        : _receipt?.jobId;
    if (!_visible || _busy || current && targetId == null) return;
    final generation = _generation;
    setState(() {
      _busy = true;
      if (current) {
        _currentError = null;
        _currentPreflight = null;
        _currentRestore = null;
      } else {
        _originalError = null;
      }
    });
    try {
      final saved = await (widget.followup
          ? widget.manager.followupActions.record(widget.requestId)
          : widget.restore
          ? widget.manager.restoreActions.record(widget.requestId)
          : widget.preflight
          ? widget.manager.preflightActions.record(widget.requestId)
          : widget.manager.actions.record(widget.requestId));
      _check(generation);
      if (_installation != null && _installation != saved.installationId) {
        throw const PanelApiException('原操作记录的面板身份已变化');
      }
      if (current) {
        if (widget.restore) {
          final restore = await widget.manager.currentRestore(
            targetId!,
            expectedInstallation: saved.installationId,
            beforeAcceptResponse: () => _check(generation),
          );
          _check(generation);
          setState(() => _currentRestore = restore);
          widget.onCurrentRestore?.call(restore);
          return;
        }
        if (widget.preflight) {
          final preflight = await widget.manager.currentPreflight(
            targetId!,
            expectedInstallation: saved.installationId,
            beforeAcceptResponse: () => _check(generation),
          );
          _check(generation);
          setState(() => _currentPreflight = preflight);
          widget.onCurrentPreflight?.call(preflight);
          return;
        }
        final job = await widget.manager.currentJob(
          _receipt!.jobId!,
          expectedInstallation: saved.installationId,
          beforeAcceptResponse: () => _check(generation),
        );
        _check(generation);
        setState(() => _current = job);
      } else {
        final operation = widget.manager.recovery.find(widget.requestId);
        if (widget.followup) {
          final original = operation?.usesReceipts == true
              ? await widget.manager.followupOriginalResult(
                  operation!,
                  beforeAcceptResponse: () => _check(generation),
                )
              : await widget.manager.followupActions.original(
                  widget.requestId,
                  expectedInstallation: saved.installationId,
                  beforeAcceptResponse: () => _check(generation),
                );
          _check(generation);
          setState(() {
            _followupReceipt = original;
            _installation = saved.installationId;
          });
          widget.onFollowupReceipt?.call(original);
          return;
        }
        if (widget.restore) {
          final original = operation?.usesReceipts == true
              ? await widget.manager.restoreOriginalResult(
                  operation!,
                  beforeAcceptResponse: () => _check(generation),
                )
              : await widget.manager.restoreActions.original(
                  widget.requestId,
                  expectedInstallation: saved.installationId,
                  beforeAcceptResponse: () => _check(generation),
                );
          _check(generation);
          setState(() {
            _restoreReceipt = original;
            _installation = saved.installationId;
          });
          widget.onRestoreReceipt?.call(original);
          return;
        }
        if (widget.preflight) {
          final original = operation?.usesReceipts == true
              ? await widget.manager.preflightOriginalResult(
                  operation!,
                  beforeAcceptResponse: () => _check(generation),
                )
              : await widget.manager.preflightActions.original(
                  widget.requestId,
                  expectedInstallation: saved.installationId,
                  beforeAcceptResponse: () => _check(generation),
                );
          _check(generation);
          setState(() {
            _preflightReceipt = original;
            _installation = saved.installationId;
          });
          widget.onPreflightReceipt?.call(original);
          return;
        }
        final original = operation?.usesReceipts == true
            ? await widget.manager.originalResult(
                operation!,
                beforeAcceptResponse: () => _check(generation),
              )
            : await widget.manager.actions.original(
                widget.requestId,
                expectedInstallation: saved.installationId,
                beforeAcceptResponse: () => _check(generation),
              );
        _check(generation);
        setState(() {
          _receipt = original;
          _installation = saved.installationId;
        });
        widget.onReceipt?.call(original);
      }
    } catch (error) {
      if (!_valid(generation)) return;
      if (error is PanelApiException && error.statusCode == 401) {
        setState(() {
          _authorized = false;
          _current = null;
          _currentPreflight = null;
          _currentRestore = null;
        });
        await widget.onUnauthorized(error);
        return;
      }
      final message = error is PanelApiException
          ? error.message
          : '暂时无法查询，请稍后重试';
      setState(() {
        if (current) {
          _currentError = message;
        } else {
          _originalError = message;
        }
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
      }
    }
  }

  String get _currentFollowupLabel {
    final original = _followupReceipt;
    final current = _currentRestore;
    if (original == null || current == null) return '尚未核对';
    final scheduler = original.action == 'reload_scheduler';
    final operation = scheduler ? current.scheduler : current.dependencies;
    if (operation.operationId != original.operationId) return '当前后续操作已更换';
    if (!scheduler && operation.cleanupRequired) return '当前依赖资源待清理';
    if (!scheduler && operation.state == 'running') return '当前依赖安装运行中';
    if (original.action == 'cleanup_dependencies') return '当前依赖资源已清理';
    return switch (operation.state) {
      'succeeded' => scheduler ? '当前调度器已加载' : '当前依赖安装已完成',
      'failed' => scheduler ? '当前调度器加载失败' : '当前依赖安装失败',
      'running' => scheduler ? '当前调度器加载中' : '当前依赖安装运行中',
      _ => '当前后续处理结果未知',
    };
  }

  @override
  Widget build(BuildContext context) {
    final receipt = _receipt;
    final preflightReceipt = _preflightReceipt;
    final restoreReceipt = _restoreReceipt;
    final followupReceipt = _followupReceipt;
    final targetId = widget.followup
        ? followupReceipt?.restoreId
        : widget.restore
        ? restoreReceipt?.restoreId
        : widget.preflight
        ? preflightReceipt?.preflightId
        : receipt?.jobId;
    final code = widget.followup
        ? followupReceipt?.code
        : widget.restore
        ? restoreReceipt?.code
        : widget.preflight
        ? preflightReceipt?.code
        : receipt?.code;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '原请求结果',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              tooltip: widget.followup
                  ? '查询原后续处理结果'
                  : widget.restore
                  ? '查询原恢复结果'
                  : widget.preflight
                  ? '查询原预检查结果'
                  : '查询原备份结果',
              onPressed: _visible && !_busy ? () => _query() : null,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        SelectableText(
          widget.requestId,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Text(
          (widget.followup
                  ? followupReceipt?.resultLabel
                  : widget.restore
                  ? restoreReceipt?.resultLabel
                  : widget.preflight
                  ? preflightReceipt?.resultLabel
                  : receipt?.resultLabel) ??
              '原请求结果待查询',
        ),
        if (code != null)
          Text(
            widget.followup
                ? followupReceipt!.detailLabel
                : widget.restore
                ? restoreReceipt!.detailLabel
                : switch (code) {
                    'preflight_submitted' => '检查完成情况待核对',
                    'capacity' => '预检查容量已满',
                    'backup_submitted' => '归档完成情况待核对',
                    'cancel_requested' =>
                      widget.preflight ? '预检查停止情况待核对' : '作业停止情况待核对',
                    'busy' => '面板正忙',
                    'not_found' => '原目标不存在',
                    'stale_file' => '备份文件版本已变化',
                    'not_cancellable' =>
                      widget.preflight ? '原预检查不可取消' : '原作业不可取消',
                    'not_deleted' => '备份文件未删除',
                    'legacy_result_unavailable' => '原次执行缺少独立结果',
                    'interrupted' => '原次执行中断，结果未确认',
                    _ => '删除结果已记录',
                  },
          ),
        if (followupReceipt != null)
          SelectableText(
            '目标操作：${followupReceipt.operationId}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (_originalError != null)
          Text(
            _originalError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (targetId != null) ...[
          if (widget.onOpenRecovery != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _visible && !_busy ? widget.onOpenRecovery : null,
                icon: const Icon(Icons.open_in_new),
                label: const Text('打开恢复与目录现场'),
              ),
            ),
          const Divider(),
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.followup
                      ? '当前后续处理'
                      : widget.restore
                      ? '当前恢复'
                      : widget.preflight
                      ? '当前预检查'
                      : '当前作业',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              IconButton(
                tooltip: widget.followup
                    ? '核对当前后续处理'
                    : widget.restore
                    ? '核对当前恢复'
                    : widget.preflight
                    ? '核对当前预检查'
                    : '核对当前备份作业',
                onPressed: _visible && !_busy
                    ? () => _query(current: true)
                    : null,
                icon: const Icon(Icons.manage_search),
              ),
            ],
          ),
          SelectableText(
            targetId,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Text(
            widget.followup
                ? _currentFollowupLabel
                : widget.restore
                ? _currentRestore == null
                      ? '尚未核对'
                      : _currentRestore!.directoryRecoveryRequired
                      ? '当前目录现场待处理'
                      : _currentRestore!.active
                      ? '当前恢复作业运行中'
                      : _currentRestore!.restoreOutcomeUnknown
                      ? '当前恢复结果未知'
                      : _currentRestore!.committed
                      ? '当前目录已恢复'
                      : '当前恢复未应用'
                : widget.preflight
                ? switch (_currentPreflight?.status) {
                    null => '尚未核对',
                    'ready' => '当前预检查已完成',
                    'failed' => '当前预检查失败',
                    'cancelled' => '当前预检查已取消',
                    'expired' => '当前预检查已过期',
                    'checking' => '当前预检查校验中',
                    'uploading' => '当前预检查接收中',
                    _ => '当前预检查结果未知',
                  }
                : _current == null
                ? '尚未核对'
                : switch (_current!.status) {
                    'succeeded' => '当前作业已完成',
                    'failed' => '当前作业失败',
                    'cancelled' => '当前作业已取消',
                    'running' => '当前作业运行中',
                    'cancelling' => '当前作业正在取消',
                    _ => '当前作业准备中',
                  },
          ),
          if (_currentError != null)
            Text(
              _currentError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (_currentPreflight?.status == 'ready' &&
              widget.onOpenPreflight != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _visible && !_busy
                    ? () => widget.onOpenPreflight!(_currentPreflight!)
                    : null,
                icon: const Icon(Icons.open_in_new),
                label: const Text('打开预检查'),
              ),
            ),
          if (_currentRestore != null && widget.onOpenRestore != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _visible && !_busy
                    ? () => widget.onOpenRestore!(_currentRestore!)
                    : null,
                icon: const Icon(Icons.open_in_new),
                label: const Text('打开恢复记录'),
              ),
            ),
        ],
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
