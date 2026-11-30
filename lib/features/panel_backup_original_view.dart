import 'package:flutter/material.dart';

import '../models/panel_backup.dart';
import '../models/panel_backup_receipt.dart';
import '../models/panel_backup_preflight_receipt.dart';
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
       initialReceipt = null,
       onReceipt = null;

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

  @override
  State<PanelBackupOriginalView> createState() =>
      _PanelBackupOriginalViewState();
}

class _PanelBackupOriginalViewState extends State<PanelBackupOriginalView>
    with WidgetsBindingObserver {
  PanelBackupReceipt? _receipt;
  PanelBackupPreflightReceipt? _preflightReceipt;
  PanelBackupJob? _current;
  PanelBackupPreflight? _currentPreflight;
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
        oldWidget.expectedInstallation != widget.expectedInstallation) {
      _generation++;
      _receipt = widget.initialReceipt;
      _preflightReceipt = widget.initialPreflightReceipt;
      _installation = widget.expectedInstallation;
      _current = null;
      _currentPreflight = null;
      _originalError = null;
      _currentError = null;
      _busy = false;
      _authorized = true;
    } else if (oldWidget.initialReceipt != widget.initialReceipt) {
      _receipt = widget.initialReceipt;
    } else if (oldWidget.initialPreflightReceipt !=
        widget.initialPreflightReceipt) {
      _preflightReceipt = widget.initialPreflightReceipt;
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
    final targetId = widget.preflight
        ? _preflightReceipt?.preflightId
        : _receipt?.jobId;
    if (!_visible || _busy || current && targetId == null) return;
    final generation = _generation;
    setState(() {
      _busy = true;
      if (current) {
        _currentError = null;
        _currentPreflight = null;
      } else {
        _originalError = null;
      }
    });
    try {
      final saved = await (widget.preflight
          ? widget.manager.preflightActions.record(widget.requestId)
          : widget.manager.actions.record(widget.requestId));
      _check(generation);
      if (_installation != null && _installation != saved.installationId) {
        throw const PanelApiException('原操作记录的面板身份已变化');
      }
      if (current) {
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

  @override
  Widget build(BuildContext context) {
    final receipt = _receipt;
    final preflightReceipt = _preflightReceipt;
    final targetId = widget.preflight
        ? preflightReceipt?.preflightId
        : receipt?.jobId;
    final code = widget.preflight ? preflightReceipt?.code : receipt?.code;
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
              tooltip: widget.preflight ? '查询原预检查结果' : '查询原备份结果',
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
          (widget.preflight
                  ? preflightReceipt?.resultLabel
                  : receipt?.resultLabel) ??
              '原请求结果待查询',
        ),
        if (code != null)
          Text(switch (code) {
            'preflight_submitted' => '检查完成情况待核对',
            'capacity' => '预检查容量已满',
            'backup_submitted' => '归档完成情况待核对',
            'cancel_requested' => widget.preflight ? '预检查停止情况待核对' : '作业停止情况待核对',
            'busy' => '面板正忙',
            'not_found' => '原目标不存在',
            'stale_file' => '备份文件版本已变化',
            'not_cancellable' => widget.preflight ? '原预检查不可取消' : '原作业不可取消',
            'not_deleted' => '备份文件未删除',
            'legacy_result_unavailable' => '原次执行缺少独立结果',
            'interrupted' => '原次执行中断，结果未确认',
            _ => '删除结果已记录',
          }),
        if (_originalError != null)
          Text(
            _originalError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (targetId != null) ...[
          const Divider(),
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.preflight ? '当前预检查' : '当前作业',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              IconButton(
                tooltip: widget.preflight ? '核对当前预检查' : '核对当前备份作业',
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
            widget.preflight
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
        ],
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
