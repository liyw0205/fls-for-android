import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_time.dart';
import '../services/panel_api_client.dart';
import '../services/panel_time_manager.dart';

class PanelTimeView extends StatefulWidget {
  const PanelTimeView({
    super.key,
    required this.manager,
    required this.onUnauthorized,
  });
  final PanelTimeManager manager;
  final Future<void> Function(Object error) onUnauthorized;
  @override
  State<PanelTimeView> createState() => _PanelTimeViewState();
}

class _PanelTimeViewState extends State<PanelTimeView>
    with WidgetsBindingObserver {
  PanelTimeSnapshot? _snapshot;
  PanelTimePage? _history;
  String? _error;
  String _mode = 'beijing';
  int _offset = 8, _request = 0, _polls = 0;
  DateTime _custom = DateTime.now();
  bool _loading = true, _busy = false, _obscured = false, _unauthorized = false;
  Timer? _poll;
  ModalRoute<dynamic>? _dialog;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant PanelTimeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manager, widget.manager)) {
      oldWidget.manager.invalidate();
      _closeDialog();
      _mode = 'beijing';
      _offset = 8;
      _custom = DateTime.now();
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _request++;
    _poll?.cancel();
    _closeDialog();
    widget.manager.invalidate();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _request++;
    _poll?.cancel();
    _closeDialog();
    widget.manager.invalidate();
    setState(() {
      _obscured = state != AppLifecycleState.resumed;
      _snapshot = null;
      _history = null;
      _error = null;
      _loading = false;
      _busy = false;
    });
    if (!_obscured) unawaited(_load());
  }

  bool _current(int request, PanelTimeManager manager) =>
      mounted &&
      !_obscured &&
      request == _request &&
      identical(manager, widget.manager);

  void _closeDialog() {
    final route = _dialog;
    _dialog = null;
    if (route == null) return;
    scheduleMicrotask(() {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  Future<void> _failure(Object error) async {
    if (error is PanelApiException && error.statusCode == 401) {
      _poll?.cancel();
      _closeDialog();
      widget.manager.invalidate();
      _request++;
      setState(() {
        _snapshot = null;
        _history = null;
        _unauthorized = true;
        _busy = false;
        _loading = false;
        _error = '面板会话已过期，请重新连接';
      });
      await widget.onUnauthorized(error);
      return;
    }
    setState(
      () => _error = error is PanelApiException
          ? error.message
          : error is StateError
          ? error.message
          : '连接失败，时间操作结果未确认',
    );
  }

  Future<void> _load() async {
    if (_obscured) return;
    _closeDialog();
    _poll?.cancel();
    _polls = 0;
    final manager = widget.manager;
    manager.invalidate();
    final request = ++_request;
    setState(() {
      _loading = true;
      _busy = false;
      _snapshot = null;
      _history = null;
      _error = null;
    });
    try {
      final snapshot = await manager.fetchCurrent();
      if (!_current(request, manager)) return;
      setState(() {
        _snapshot = snapshot;
        _unauthorized = false;
      });
      if (snapshot != null) {
        final history = await manager.history();
        if (_current(request, manager)) setState(() => _history = history);
      }
    } catch (error) {
      if (_current(request, manager)) await _failure(error);
    } finally {
      if (_current(request, manager)) {
        setState(() => _loading = false);
        _schedulePoll();
      }
    }
  }

  String get _customText => _custom.toIso8601String().substring(0, 19);
  String _zone(int offset) => 'UTC${offset < 0 ? '' : '+'}$offset';
  String _date(String value) =>
      value.replaceFirst('T', ' ').replaceFirst(RegExp(r'\.\d+'), '');

  Future<void> _pickCustom({required bool date}) async {
    _poll?.cancel();
    final request = _request, manager = widget.manager;
    if (date) {
      final picked = await showDatePicker(
        context: context,
        initialDate: _custom,
        firstDate: DateTime(1),
        lastDate: DateTime(9999, 12, 31),
        calendarDelegate: const _PanelCalendarDelegate(),
        builder: (context, child) {
          _dialog = ModalRoute.of(context);
          final theme = Theme.of(context);
          return Theme(
            data: theme.copyWith(
              datePickerTheme: theme.datePickerTheme.copyWith(
                dayStyle: theme.textTheme.bodySmall,
                weekdayStyle: theme.textTheme.bodySmall,
                headerHeadlineStyle: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 20,
                ),
              ),
            ),
            child: child!,
          );
        },
      );
      _dialog = null;
      if (!_current(request, manager)) return;
      if (picked != null) {
        setState(
          () => _custom = DateTime.utc(
            picked.year,
            picked.month,
            picked.day,
            _custom.hour,
            _custom.minute,
          ),
        );
      }
    } else {
      final picked = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(_custom),
        builder: (context, child) {
          _dialog = ModalRoute.of(context);
          final insets = MediaQuery.viewInsetsOf(context);
          return Padding(
            padding: insets,
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  child: SizedBox(
                    width: constraints.maxWidth,
                    // The native input picker needs room for its minimum height.
                    height: constraints.maxHeight.clamp(360, double.infinity),
                    child: MediaQuery.removeViewInsets(
                      context: context,
                      removeTop: true,
                      removeBottom: true,
                      child: child!,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
      _dialog = null;
      if (!_current(request, manager)) return;
      if (picked != null) {
        setState(
          () => _custom = DateTime.utc(
            _custom.year,
            _custom.month,
            _custom.day,
            picked.hour,
            picked.minute,
          ),
        );
      }
    }
    _schedulePoll();
  }

  Future<void> _confirm({bool applyOnly = false}) async {
    if (_busy ||
        _loading ||
        _obscured ||
        _unauthorized ||
        _snapshot == null ||
        _dialog != null) {
      return;
    }
    _poll?.cancel();
    final request = _request, manager = widget.manager;
    final mode = applyOnly ? 'apply' : _mode;
    final custom = _customText, offset = _offset;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) {
        _dialog = ModalRoute.of(context);
        return AlertDialog(
          title: Text('${timeModeLabel(mode)}？'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(manager.panelId),
                const SizedBox(height: 16),
                Text(switch (mode) {
                  'beijing' => '使用网络时间校准面板，并将时区设为 UTC+8。',
                  'utc_offset' => '使用网络时间校准面板，并将时区设为 ${_zone(offset)}。',
                  'custom' => '将面板时间设为 ${_date(custom)}（${_zone(offset)}）。',
                  'reset' => '清除面板时间校准偏移，保留当前时区。',
                  _ => '重新应用当前配置的调度计划。',
                }),
                const SizedBox(height: 16),
                Text(
                  applyOnly
                      ? '此操作会重载任务调度，不重新保存或校准时间。'
                      : '此操作会保存面板时间并重载任务调度，任务的后续运行时间可能改变。系统时钟不受影响。',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认应用'),
            ),
          ],
        );
      },
    );
    _dialog = null;
    if (!_current(request, manager)) return;
    if (accepted == true) {
      try {
        final operation = manager.prepare(
          mode,
          offset: offset,
          customTime: mode == 'custom' ? custom : '',
        );
        _polls = 0;
        await _query(operation.requestId, operation: operation);
      } catch (error) {
        if (_current(request, manager)) await _failure(error);
      }
    } else {
      _schedulePoll();
    }
  }

  Future<void> _query(String id, {PanelTimeOperation? operation}) async {
    if (_busy || _obscured || _unauthorized) return;
    _poll?.cancel();
    final request = ++_request, manager = widget.manager;
    setState(() {
      _busy = true;
      _error = null;
      if (operation != null) _snapshot = null;
    });
    try {
      await (operation == null
          ? manager.query(id)
          : manager.submit(
              operation,
              beforeDispatch: () {
                if (!_current(request, manager) ||
                    ModalRoute.of(context)?.isCurrent != true) {
                  throw const PanelApiException('页面状态已变化，请查询原时间记录');
                }
              },
            ));
      if (_current(request, manager)) setState(() {});
    } catch (error) {
      if (_current(request, manager)) await _failure(error);
    } finally {
      if (_current(request, manager)) {
        setState(() => _busy = false);
        _schedulePoll();
      }
    }
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (_loading ||
        _busy ||
        _obscured ||
        _unauthorized ||
        _dialog != null ||
        _polls >= 30) {
      return;
    }
    final pending = widget.manager.recovery.operations.where(
      (op) => op.submitted && (op.result == null || op.result!.active),
    );
    if (pending.isEmpty) return;
    final id = pending.first.requestId;
    _poll = Timer(const Duration(seconds: 2), () {
      _polls++;
      unawaited(_query(id));
    });
  }

  Future<void> _original() async {
    _poll?.cancel();
    final request = _request, manager = widget.manager;
    var id = '';
    final selected = await showDialog<String>(
      context: context,
      builder: (context) {
        _dialog = ModalRoute.of(context);
        return StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('查询原时间请求'),
            scrollable: true,
            content: TextField(
              autofocus: true,
              maxLength: 32,
              decoration: const InputDecoration(labelText: '请求标识'),
              onChanged: (value) => update(() => id = value.trim()),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: validTimeId(id)
                    ? () => Navigator.pop(context, id)
                    : null,
                child: const Text('查询'),
              ),
            ],
          ),
        );
      },
    );
    _dialog = null;
    if (!_current(request, manager)) return;
    if (selected != null) {
      _polls = 0;
      await _query(selected);
    } else {
      _schedulePoll();
    }
  }

  Future<void> _page(int offset) async {
    if (_busy) return;
    _poll?.cancel();
    final request = ++_request, manager = widget.manager;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final history = await manager.history(offset: offset);
      if (_current(request, manager)) setState(() => _history = history);
    } catch (error) {
      if (_current(request, manager)) await _failure(error);
    } finally {
      if (_current(request, manager)) {
        setState(() => _busy = false);
        _schedulePoll();
      }
    }
  }

  Future<void> _recoverApply(PanelTimeJob job) async {
    final manager = widget.manager;
    await _load();
    if (!mounted ||
        _obscured ||
        _unauthorized ||
        !identical(manager, widget.manager)) {
      return;
    }
    if (_snapshot?.revision != job.savedRevision) {
      setState(() => _error = '时间配置已变化，请核对当前配置后重新确认调度应用');
      return;
    }
    await _confirm(applyOnly: true);
  }

  Widget _record(String id, {PanelTimeJob? job}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          job == null ? '提交结果未确认' : '${timeModeLabel(job.mode)} · ${job.label}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        SelectableText(id),
        if (job != null) ...[
          const SizedBox(height: 8),
          Text(
            job.mode == 'apply'
                ? '使用已有时间配置'
                : '配置保存：${job.saved == true
                      ? '已确认'
                      : job.saved == false
                      ? '未保存'
                      : '结果未知'}',
          ),
          Text(
            '调度应用：${switch (job.applyStatus) {
              'succeeded' => '已确认',
              'failed' => '失败',
              'unknown' => '结果未知',
              _ => '尚未开始',
            }}',
          ),
          if (job.message.isNotEmpty) Text(job.message),
          if (job.saved == true)
            Text('${_zone(job.timezoneAfter)} · 校准偏移 ${job.offsetAfter} 秒'),
        ],
        TextButton.icon(
          onPressed: _busy
              ? null
              : () {
                  _polls = 0;
                  unawaited(_query(id));
                },
          icon: const Icon(Icons.refresh),
          label: const Text('查询原请求'),
        ),
        if (job != null && job.saved == true && job.applyStatus == 'failed')
          OutlinedButton.icon(
            onPressed: _busy || _loading ? null : () => _recoverApply(job),
            icon: const Icon(Icons.event_repeat),
            label: const Text('重新应用已保存调度'),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('面板时间'),
      actions: [
        IconButton(
          tooltip: '查询原时间请求',
          onPressed: _busy || _obscured || _unauthorized ? null : _original,
          icon: const Icon(Icons.search),
        ),
        IconButton(
          tooltip: '重新读取面板时间',
          onPressed: _busy || _loading || _obscured ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: _obscured
          ? const Center(child: Icon(Icons.visibility_off_outlined))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SelectableText(widget.manager.panelId),
                const SizedBox(height: 16),
                if (_busy || _loading)
                  const LinearProgressIndicator()
                else
                  const SizedBox(height: 4),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (_snapshot case final snapshot?) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('系统 UTC'),
                    subtitle: Text(_date(snapshot.systemUtc)),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('面板时间'),
                    subtitle: Text(_date(snapshot.panelTime)),
                  ),
                  Text(
                    '${_zone(snapshot.timezoneOffsetHours)} · 校准偏移 ${snapshot.panelTimeOffsetSeconds} 秒',
                  ),
                  const SizedBox(height: 24),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('time-mode'),
                    initialValue: _mode,
                    decoration: const InputDecoration(labelText: '校准方式'),
                    isExpanded: true,
                    items: [
                      for (final mode in [
                        'beijing',
                        'utc_offset',
                        'custom',
                        'reset',
                      ])
                        DropdownMenuItem(
                          value: mode,
                          child: Text(timeModeLabel(mode)),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (mode) => setState(() => _mode = mode!),
                  ),
                  if (const {'utc_offset', 'custom'}.contains(_mode)) ...[
                    const SizedBox(height: 16),
                    DropdownButtonFormField<int>(
                      key: const ValueKey('time-offset'),
                      initialValue: _offset,
                      decoration: const InputDecoration(labelText: '面板时区'),
                      isExpanded: true,
                      items: [
                        for (var value = -23; value <= 23; value++)
                          DropdownMenuItem(
                            value: value,
                            child: Text(_zone(value)),
                          ),
                      ],
                      onChanged: _busy
                          ? null
                          : (value) => setState(() => _offset = value!),
                    ),
                  ],
                  if (_mode == 'custom') ...[
                    const SizedBox(height: 16),
                    Text(_date(_customText)),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<int>(
                      key: ValueKey('time-seconds-${_custom.minute}'),
                      initialValue: _custom.second,
                      decoration: const InputDecoration(labelText: '秒'),
                      isExpanded: true,
                      items: [
                        for (var second = 0; second < 60; second++)
                          DropdownMenuItem(
                            value: second,
                            child: Text(second.toString().padLeft(2, '0')),
                          ),
                      ],
                      onChanged: _busy
                          ? null
                          : (second) => setState(
                              () => _custom = DateTime.utc(
                                _custom.year,
                                _custom.month,
                                _custom.day,
                                _custom.hour,
                                _custom.minute,
                                second!,
                              ),
                            ),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        IconButton(
                          tooltip: '选择日期',
                          onPressed: _busy
                              ? null
                              : () => _pickCustom(date: true),
                          icon: const Icon(Icons.calendar_month),
                        ),
                        IconButton(
                          tooltip: '选择时间',
                          onPressed: _busy
                              ? null
                              : () => _pickCustom(date: false),
                          icon: const Icon(Icons.schedule),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _busy || _loading ? null : () => _confirm(),
                        icon: const Icon(Icons.check),
                        label: const Text('应用时间设置'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy || _loading
                            ? null
                            : () => _confirm(applyOnly: true),
                        icon: const Icon(Icons.event_repeat),
                        label: const Text('仅应用当前调度'),
                      ),
                    ],
                  ),
                ] else if (!_loading &&
                    !_unauthorized &&
                    _error == null &&
                    !widget.manager.recovery.operations.any(
                      (op) => op.submitted,
                    ))
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text('当前面板未提供原生时间管理'),
                  ),
                if (!_unauthorized) ...[
                  const SizedBox(height: 24),
                  const Divider(),
                  Text(
                    '当前会话请求',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final operation
                      in widget.manager.recovery.operations.where(
                        (op) => op.submitted,
                      ))
                    _record(operation.requestId, job: operation.result),
                  if (_history case final history?) ...[
                    const Divider(),
                    Text(
                      '时间记录（${history.total}）',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (history.items.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Text('暂无时间记录'),
                      ),
                    for (final job in history.items)
                      _record(job.requestId, job: job),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: '上一页',
                          onPressed: _busy || history.offset == 0
                              ? null
                              : () => _page(history.offset - 25),
                          icon: const Icon(Icons.chevron_left),
                        ),
                        Text(
                          '${history.offset ~/ 25 + 1} / ${((history.total + 24) ~/ 25).clamp(1, 40)}',
                        ),
                        IconButton(
                          tooltip: '下一页',
                          onPressed: _busy || !history.hasMore
                              ? null
                              : () => _page(history.offset + 25),
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                  ],
                ],
              ],
            ),
    ),
  );
}

class _PanelCalendarDelegate extends GregorianCalendarDelegate {
  const _PanelCalendarDelegate();

  @override
  String formatMonthYear(DateTime date, MaterialLocalizations localizations) {
    final month = localizations
        .formatDecimal(date.month)
        .padLeft(2, localizations.formatDecimal(0));
    return '${localizations.formatYear(date)}-$month';
  }
}
