import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_backup.dart';
import '../models/panel_backup_restore_receipt.dart';
import '../models/panel_backup_maintenance_receipt.dart';
import '../models/panel_directory_maintenance.dart';
import '../services/panel_api_client.dart';
import '../services/panel_backup_manager.dart';
import 'panel_backup_original_view.dart';
import 'panel_backup_maintenance_original_view.dart';

class PanelRestoreRecoveryView extends StatefulWidget {
  const PanelRestoreRecoveryView({
    super.key,
    required this.manager,
    required this.onUnauthorized,
  });

  final PanelBackupManager manager;
  final Future<void> Function(Object) onUnauthorized;

  @override
  State<PanelRestoreRecoveryView> createState() =>
      _PanelRestoreRecoveryViewState();
}

class _PanelRestoreRecoveryViewState extends State<PanelRestoreRecoveryView>
    with WidgetsBindingObserver {
  PanelBackupRestore? _restore;
  PanelDirectoryMaintenance? _directory;
  PanelBackupCapabilities? _capabilities;
  String? _restoreError;
  String? _directoryError;
  String? _error;
  String? _pendingId;
  bool _needsOriginal = false;
  bool _queried = false;
  bool _busy = false;
  bool _active = true;
  bool _authorized = true;
  bool _routeCurrent = true;
  int _generation = 0;
  Route<bool>? _confirmation;
  final _restoreActions = <String, PanelBackupRestoreReceipt?>{};
  final _maintenanceActions = <String, PanelBackupMaintenanceReceipt?>{};

  String get _target => widget.manager.recoveryRestoreId!;
  String get _installation => widget.manager.expectedInstallation!;
  bool get _visible =>
      mounted &&
      _active &&
      _authorized &&
      ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    if (widget.manager.recoveryRestoreId == null ||
        widget.manager.expectedInstallation == null) {
      throw ArgumentError('独立恢复页面需要绑定恢复与面板身份');
    }
    final state = WidgetsBinding.instance.lifecycleState;
    _active = state == null || state == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.of(context)?.isCurrent == true;
    if (_routeCurrent && !current && _confirmation == null) {
      _generation++;
      _queried = false;
      _busy = false;
    }
    _routeCurrent = current;
  }

  @override
  void didUpdateWidget(covariant PanelRestoreRecoveryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      _generation++;
      _closeConfirmation();
      _restore = null;
      _directory = null;
      _capabilities = null;
      _restoreError = null;
      _directoryError = null;
      _error = null;
      _pendingId = null;
      _needsOriginal = false;
      _queried = false;
      _busy = false;
      _authorized = true;
      _restoreActions.clear();
      _maintenanceActions.clear();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _generation++;
    _closeConfirmation();
    setState(() {
      _active = state == AppLifecycleState.resumed;
      _queried = false;
      _busy = false;
    });
  }

  @override
  void dispose() {
    _generation++;
    _closeConfirmation();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _closeConfirmation() {
    final route = _confirmation;
    _confirmation = null;
    final navigator = route?.navigator;
    if (route != null && navigator != null) {
      scheduleMicrotask(() {
        if (navigator.mounted && route.isActive) navigator.removeRoute(route);
      });
    }
  }

  void _check(int generation) {
    if (!_visible || generation != _generation) {
      throw const PanelApiException('恢复页面状态已变化，已忽略操作');
    }
  }

  String _message(Object error) =>
      error is PanelApiException ? error.message : '查询未完成，请保留原记录并稍后核对';

  Future<void> _failed(Object error, int generation) async {
    if (!_visible || generation != _generation) return;
    if (error is PanelApiException && error.statusCode == 401) {
      setState(() => _authorized = false);
      _generation++;
      await widget.onUnauthorized(error);
      return;
    }
    setState(() => _error = _message(error));
  }

  Future<void> _query() async {
    if (!_visible || _busy || _confirmation != null) return;
    final generation = ++_generation;
    final manager = widget.manager;
    void check() => _check(generation);
    setState(() {
      _busy = true;
      _queried = false;
      _restore = null;
      _directory = null;
      _restoreError = null;
      _directoryError = null;
      _error = null;
    });
    try {
      final installation = await manager.verifyRecoveryInstallation(
        beforeAcceptResponse: check,
      );
      check();
      if (installation != _installation) {
        throw const PanelApiException('此地址的面板已更换，不能核对原恢复');
      }
      final capabilities = await manager.fetchCapabilities(
        beforeAcceptResponse: check,
      );
      check();
      setState(() => _capabilities = capabilities);
      try {
        final restore = await manager.currentRestore(
          _target,
          expectedInstallation: _installation,
          beforeAcceptResponse: check,
        );
        check();
        setState(() => _restore = restore);
      } on PanelApiException catch (error) {
        check();
        if (error.statusCode != 404 && error.statusCode != 503) rethrow;
        setState(() => _restoreError = '当前恢复回执无法读取，原操作结果保持不变');
      }
      if (capabilities.directoryMaintenanceEnabled) {
        final directory = await manager.fetchDirectoryEvidence(
          _target,
          beforeAcceptResponse: check,
        );
        check();
        setState(() => _directory = directory);
      } else {
        setState(() => _directoryError = '此面板版本不支持独立目录现场查询');
      }
      check();
      setState(() => _queried = true);
    } catch (error) {
      await _failed(error, generation);
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _act({bool finalize = false}) async {
    if (!_visible ||
        _busy ||
        !_queried ||
        _needsOriginal ||
        _confirmation != null) {
      return;
    }
    final directory = _directory;
    final restore = _restore;
    final orphan = directory != null && directory.receiptState != 'available';
    if (finalize
        ? !orphan ||
              !directory.finalizeAllowed ||
              _capabilities?.directoryFinalizationEnabled != true
        : orphan
        ? !directory.recoverAllowed
        : restore?.directoryRecoveryRequired != true || restore!.active) {
      return;
    }
    final generation = _generation;
    final manager = widget.manager;
    final route = DialogRoute<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(finalize ? '确认结束现场维护' : '确认恢复目录现场'),
        content: Text(
          finalize
              ? '将归档这笔已核对的事务清单和损坏回执，保留目录副本。原恢复结果仍未知。'
              : '将按这笔事务清单核对已提交目录，或回滚中断的目录替换。目录副本和原操作记录会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('返回'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(finalize ? '确认结束维护' : '确认恢复现场'),
          ),
        ],
      ),
    );
    _confirmation = route;
    final confirmed = await Navigator.of(
      context,
      rootNavigator: true,
    ).push(route);
    final current = identical(_confirmation, route);
    if (current) _confirmation = null;
    if (!_visible ||
        generation != _generation ||
        !current ||
        confirmed != true) {
      return;
    }
    final id = PanelBackupManager.newRequestId();
    void check() => _check(generation);
    void dispatched() {
      setState(() {
        _pendingId = id;
        _needsOriginal = true;
        _queried = false;
        if (orphan) {
          _maintenanceActions[id] = null;
        } else {
          _restoreActions[id] = null;
        }
      });
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (orphan) {
        final result = await manager.maintenanceActions.submit(
          requestId: id,
          action: finalize ? 'finalize_directories' : 'recover_directories',
          restoreId: _target,
          version: directory.version,
          beforeDispatch: check,
          onDispatch: dispatched,
        );
        check();
        setState(() {
          _maintenanceActions[id] = result;
          _needsOriginal = result.status == 'unknown';
        });
      } else {
        final result = await manager.recoverRestoreDirectoriesRecorded(
          requestId: id,
          restoreId: _target,
          expectedRestore: restore,
          beforeDispatch: check,
          onDispatch: dispatched,
        );
        check();
        setState(() {
          _restoreActions[id] = result;
          _needsOriginal = result.status == 'unknown';
        });
      }
    } catch (error) {
      await _failed(error, generation);
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final directory = _directory;
    final restore = _restore;
    final canAct = !_busy && _queried && !_needsOriginal;
    return Scaffold(
      appBar: AppBar(title: const Text('恢复与目录现场')),
      body: !_active || !_authorized
          ? const SizedBox.shrink()
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text('原恢复', style: Theme.of(context).textTheme.titleMedium),
                    SelectableText(_target),
                    const SizedBox(height: 16),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _query,
                        icon: const Icon(Icons.manage_search),
                        label: const Text('查询当前恢复与目录现场'),
                      ),
                    ),
                    if (_busy) const LinearProgressIndicator(),
                    if (_error != null)
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    if (_restoreError != null) Text(_restoreError!),
                    if (_directoryError != null) Text(_directoryError!),
                    if (restore != null) ...[
                      const Divider(),
                      Text(
                        '当前恢复',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        restore.directoryRecoveryRequired
                            ? '目录替换仍需处理'
                            : restore.restoreOutcomeUnknown
                            ? '当前恢复结果仍未知'
                            : restore.state == 'restored'
                            ? '当前恢复记录：目录已恢复'
                            : '当前恢复状态：${restore.state}',
                      ),
                      if (restore.active) const Text('原恢复仍在执行'),
                    ],
                    if (directory != null) ...[
                      const Divider(),
                      Text(
                        '当前目录现场',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(switch (directory.outcome) {
                        'restored' => '清单记录：目录已提交',
                        'not_applied' => '清单记录：原目录已回滚',
                        _ =>
                          directory.state == 'unavailable'
                              ? '目录事务证据无法读取'
                              : '目录替换中断，等待核对',
                      }),
                      if (directory.restoreItems.isNotEmpty)
                        Text('范围：${directory.restoreItems.join('、')}'),
                      Text(switch (directory.receiptState) {
                        'available' => '原恢复回执可读',
                        'missing' => '原恢复回执缺失，原结果仍未知',
                        _ => '原恢复回执无法读取，原结果仍未知',
                      }),
                      if (directory.active) const Text('原恢复仍在执行'),
                      Text(
                        directory.state == 'finalized'
                            ? '现场维护已结束，目录副本保留'
                            : '事务清单和目录副本保留',
                      ),
                    ],
                    if (_needsOriginal) const Text('操作已发送，结果尚未确认；请查询下方原结果'),
                    if (restore?.directoryRecoveryRequired == true &&
                            restore?.active == false &&
                            directory?.receiptState != 'missing' &&
                            directory?.receiptState != 'unavailable' ||
                        directory?.recoverAllowed == true)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.icon(
                          onPressed: canAct ? _act : null,
                          icon: const Icon(Icons.restore),
                          label: const Text('恢复目录现场'),
                        ),
                      ),
                    if (directory?.finalizeAllowed == true &&
                        _capabilities?.directoryFinalizationEnabled == true)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: canAct ? () => _act(finalize: true) : null,
                          icon: const Icon(Icons.inventory_2_outlined),
                          label: const Text('结束现场维护'),
                        ),
                      ),
                    for (final entry in _restoreActions.entries) ...[
                      const Divider(),
                      PanelBackupOriginalView.restore(
                        manager: widget.manager,
                        requestId: entry.key,
                        expectedInstallation: _installation,
                        initialRestoreReceipt: entry.value,
                        isCurrent: () => _visible && !_busy,
                        onUnauthorized: widget.onUnauthorized,
                        onRestoreReceipt: (receipt) => setState(() {
                          _restoreActions[entry.key] = receipt;
                          if (_pendingId == entry.key) {
                            _needsOriginal = receipt.status == 'unknown';
                          }
                        }),
                      ),
                    ],
                    for (final entry in _maintenanceActions.entries) ...[
                      const Divider(),
                      PanelBackupMaintenanceOriginalView(
                        manager: widget.manager,
                        requestId: entry.key,
                        expectedInstallation: _installation,
                        initialReceipt: entry.value,
                        isCurrent: () => _visible && !_busy,
                        onUnauthorized: widget.onUnauthorized,
                        onReceipt: (receipt) => setState(() {
                          _maintenanceActions[entry.key] = receipt;
                          if (_pendingId == entry.key) {
                            _needsOriginal = receipt.status == 'unknown';
                          }
                        }),
                      ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }
}
