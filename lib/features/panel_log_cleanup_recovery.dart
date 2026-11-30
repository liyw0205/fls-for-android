import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../models/panel_log_cleanup.dart';
import '../models/panel_log_cleanup_receipt.dart';
import '../services/panel_api_client.dart';
import '../services/panel_log_cleanup_actions.dart';

class PanelLogCleanupRecoveryView extends StatefulWidget {
  const PanelLogCleanupRecoveryView({
    super.key,
    required this.actions,
    required this.requestId,
    required this.isCurrent,
    required this.onUnauthorized,
    this.expectedInstallation,
    this.initialReceipt,
  });

  final PanelLogCleanupActions actions;
  final String requestId;
  final String? expectedInstallation;
  final PanelLogCleanupReceipt? initialReceipt;
  final bool Function() isCurrent;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelLogCleanupRecoveryView> createState() =>
      _PanelLogCleanupRecoveryViewState();
}

class _PanelLogCleanupRecoveryViewState
    extends State<PanelLogCleanupRecoveryView>
    with WidgetsBindingObserver {
  PanelLogCleanupReceipt? _receipt;
  PanelLogCleanupReceipt? _observation;
  PanelLogCleanupResult? _currentRecord;
  String? _installation;
  String? _pendingObservation;
  String? _error;
  bool _active = true;
  bool _authorized = true;
  bool _busy = false;
  int _generation = 0;
  DialogRoute<bool>? _confirmationRoute;

  @override
  void initState() {
    super.initState();
    _receipt = widget.initialReceipt;
    _installation = widget.expectedInstallation;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant PanelLogCleanupRecoveryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.actions != widget.actions ||
        oldWidget.requestId != widget.requestId ||
        oldWidget.expectedInstallation != widget.expectedInstallation) {
      _generation++;
      _closeDialog();
      _receipt = widget.initialReceipt;
      _installation = widget.expectedInstallation;
      _observation = null;
      _currentRecord = null;
      _pendingObservation = null;
      _error = null;
      _busy = false;
      _authorized = true;
    } else if (oldWidget.initialReceipt != widget.initialReceipt) {
      _receipt = widget.initialReceipt;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _generation++;
    _closeDialog();
    setState(() {
      _active = state == AppLifecycleState.resumed;
      _busy = false;
      _currentRecord = null;
      if (_pendingObservation != null &&
          !widget.actions.dispatchAttempted(_pendingObservation!)) {
        _pendingObservation = null;
      }
    });
  }

  @override
  void dispose() {
    _generation++;
    _closeDialog();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _visible =>
      mounted &&
      _active &&
      _authorized &&
      widget.isCurrent() &&
      ModalRoute.of(context)?.isCurrent == true;
  bool get _canAct => _visible && !_busy && _confirmationRoute == null;
  bool _valid(int generation) => _visible && generation == _generation;
  void _check(int generation) {
    if (!_valid(generation)) throw const PanelApiException('页面状态已变化，已忽略迟到响应');
  }

  void _closeDialog() {
    final route = _confirmationRoute;
    _confirmationRoute = null;
    final navigator = route?.navigator;
    if (route == null || navigator == null) return;
    scheduleMicrotask(() {
      if (navigator.mounted && route.isActive) navigator.removeRoute(route);
    });
  }

  Future<void> _fail(Object error, int generation) async {
    if (!_valid(generation)) return;
    if (error is PanelApiException && error.statusCode == 401) {
      setState(() {
        _authorized = false;
        _busy = false;
        _generation++;
      });
      _closeDialog();
      await widget.onUnauthorized(error);
    } else {
      setState(
        () => _error = error is FormatException
            ? error.message
            : error.toString(),
      );
    }
  }

  Future<String> _identity(int generation) async {
    final record = await widget.actions.record(widget.requestId);
    _check(generation);
    if (_installation != null && record.installationId != _installation) {
      throw const PanelApiException('原操作记录的面板身份已变化');
    }
    return _installation = record.installationId;
  }

  Future<void> _read({bool current = false, bool observation = false}) async {
    if (!_canAct) return;
    final generation = ++_generation;
    final actions = widget.actions;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final installation = await _identity(generation);
      if (current) {
        final cleanupId = _receipt?.cleanupId;
        if (cleanupId == null) return;
        final record = await actions.current(
          cleanupId,
          expectedInstallation: installation,
          beforeAcceptResponse: () => _check(generation),
        );
        _check(generation);
        setState(() => _currentRecord = record);
      } else {
        final id = observation ? _pendingObservation : widget.requestId;
        if (id == null) return;
        final receipt = await actions.original(
          id,
          expectedInstallation: installation,
          beforeAcceptResponse: () => _check(generation),
        );
        _check(generation);
        if (observation &&
            (receipt.action != 'reconcile' ||
                receipt.cleanupId != _receipt?.cleanupId)) {
          throw const FormatException('原现场核对回执与目标不匹配');
        }
        setState(() {
          if (observation) {
            _observation = receipt;
          } else {
            _receipt = receipt;
          }
        });
      }
    } catch (error) {
      await _fail(error, generation);
    } finally {
      if (_valid(generation)) setState(() => _busy = false);
    }
  }

  Future<void> _confirmObservation() async {
    final cleanupId = _receipt?.cleanupId;
    if (!_canAct ||
        cleanupId == null ||
        _currentRecord == null ||
        _currentRecord!.status != 'unknown' ||
        _pendingObservation != null) {
      return;
    }
    final generation = _generation;
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<bool>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('确认核对未知目标'),
        content: Text(
          '${widget.actions.api.panelId}\n\n'
          '只检查原清理目标是否缺失或变化，并保存本次观察。不会删除文件，也不能据此确认原次删除成功。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认核对'),
          ),
        ],
      ),
    );
    setState(() => _confirmationRoute = route);
    final confirmed = await navigator.push<bool>(route);
    if (!identical(_confirmationRoute, route)) return;
    _confirmationRoute = null;
    if (!_valid(generation)) return;
    setState(() {});
    if (confirmed != true || !_canAct) return;
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final actions = widget.actions;
    setState(() {
      _pendingObservation = id;
      _busy = true;
      _error = null;
    });
    try {
      final installation = await _identity(generation);
      final receipt = await actions.reconcile(
        cleanupId,
        id,
        expectedInstallation: installation,
        beforeDispatch: () => _check(generation),
      );
      _check(generation);
      setState(() => _observation = receipt);
    } catch (error) {
      if (_valid(generation) && !actions.dispatchAttempted(id)) {
        setState(() => _pendingObservation = null);
      }
      await _fail(error, generation);
    } finally {
      if (_valid(generation)) setState(() => _busy = false);
    }
  }

  Widget _counts(Map<String, int>? counts) => Wrap(
    spacing: 12,
    runSpacing: 4,
    children: [
      if (counts != null)
        for (final entry in counts.entries)
          if (entry.value > 0)
            Text('${_statusLabel(entry.key)} ${entry.value}'),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (!_active) return const SizedBox.shrink();
    if (!_authorized) return const Text('面板会话不可用，请重新连接');
    final receipt = _receipt, current = _currentRecord;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        Text('原请求结果', style: Theme.of(context).textTheme.titleSmall),
        SelectableText(
          widget.requestId,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Text(receipt == null ? '原日志清理结果待核对' : receipt.resultLabel),
        if (receipt != null) ...[
          Text(receipt.action == 'delete' ? '原次删除的直接记录' : '原次现场核对的观察记录'),
          _counts(receipt.counts),
        ],
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        TextButton.icon(
          onPressed: _busy || _confirmationRoute != null ? null : () => _read(),
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('查询原请求结果'),
        ),
        if (receipt?.cleanupId != null) ...[
          const Divider(height: 24),
          Text('当前清理记录', style: Theme.of(context).textTheme.titleSmall),
          const Text('现场核对后可能变化，不代表原次删除结果。'),
          TextButton.icon(
            onPressed: _busy || _confirmationRoute != null
                ? null
                : () => _read(current: true),
            icon: const Icon(Icons.refresh),
            label: const Text('读取当前清理记录'),
          ),
          if (current == null) const Text('尚未读取'),
          if (current != null) ...[
            Text(
              current.status == 'missing'
                  ? '当前清理记录缺失'
                  : current.status == 'unknown'
                  ? '当前记录仍有未知目标'
                  : '当前记录已记录全部目标状态',
            ),
            _counts(current.counts),
            for (final item in current.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text('${item.filename}\n${_statusLabel(item.status)}'),
              ),
            if (current.status == 'unknown' && _pendingObservation == null)
              OutlinedButton.icon(
                onPressed: _busy || _confirmationRoute != null
                    ? null
                    : _confirmObservation,
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('核对未知目标'),
              ),
          ],
        ],
        if (_pendingObservation != null) ...[
          const Divider(height: 24),
          Text('本次现场核对', style: Theme.of(context).textTheme.titleSmall),
          SelectableText(
            _pendingObservation!,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Text(_observation?.resultLabel ?? '本次核对结果待查询'),
          _counts(_observation?.counts),
          TextButton.icon(
            onPressed: _busy ? null : () => _read(observation: true),
            icon: const Icon(Icons.sync),
            label: const Text('查询本次核对结果'),
          ),
        ],
      ],
    );
  }
}

String _statusLabel(String status) => switch (status) {
  'deleted' => '已删除',
  'missing' => '当前缺失',
  'busy' => '正在使用',
  'conflict' => '文件已变化',
  'failed' => '失败',
  'skipped' => '未重新核对',
  _ => '结果未知',
};
