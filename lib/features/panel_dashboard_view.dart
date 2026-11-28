import 'package:flutter/material.dart';

import '../models/panel_dashboard_snapshot.dart';
import '../models/panel_task_summary.dart';

class PanelDashboardView extends StatelessWidget {
  const PanelDashboardView({
    super.key,
    required this.snapshot,
    required this.tasks,
    required this.loading,
    required this.error,
    required this.onRefresh,
    required this.onOpenTasks,
    required this.onOpenRecords,
    required this.onOpenTask,
  });

  final PanelDashboardSnapshot? snapshot;
  final List<PanelTaskSummary> tasks;
  final bool loading;
  final String? error;
  final Future<void> Function() onRefresh;
  final VoidCallback onOpenTasks;
  final VoidCallback onOpenRecords;
  final void Function(String id, String name) onOpenTask;

  @override
  Widget build(BuildContext context) {
    final dashboard = snapshot;
    final theme = Theme.of(context);
    final resources = dashboard?.resources;
    final incidents = dashboard?.incidents;
    return Column(
      children: [
        if (error != null)
          MaterialBanner(
            content: Text(error!),
            actions: [
              TextButton(onPressed: onRefresh, child: const Text('重试')),
            ],
          ),
        if (loading) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: RefreshIndicator(
            onRefresh: onRefresh,
            child: ListView(
              key: const PageStorageKey('panel-dashboard-list'),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                if (dashboard != null) ...[
                  Text(
                    dashboard.currentTime,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(dashboard.timezone, style: theme.textTheme.bodySmall),
                ] else if (!loading)
                  const Text('尚无面板运行信息'),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns =
                        constraints.maxWidth >=
                            MediaQuery.textScalerOf(context).scale(360)
                        ? 4
                        : 2;
                    final width =
                        (constraints.maxWidth - 8 * (columns - 1)) / columns;
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _metric(
                          context,
                          width,
                          '任务总数',
                          '${tasks.length}',
                          Icons.checklist,
                        ),
                        _metric(
                          context,
                          width,
                          '运行中',
                          '${tasks.where((task) => task.running).length}',
                          Icons.play_circle_outline,
                        ),
                        _metric(
                          context,
                          width,
                          '已启用',
                          '${tasks.where((task) => task.enabled).length}',
                          Icons.toggle_on_outlined,
                        ),
                        _metric(
                          context,
                          width,
                          '累计运行',
                          '${tasks.fold<int>(0, (sum, task) => sum + task.runCount)}',
                          Icons.history,
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 20),
                Text('调度器', style: theme.textTheme.titleSmall),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    dashboard?.schedulerStatus == 'succeeded'
                        ? Icons.check_circle_outline
                        : Icons.schedule,
                    color: dashboard?.schedulerStatus == 'failed'
                        ? theme.colorScheme.error
                        : theme.colorScheme.primary,
                  ),
                  title: Text(dashboard?.schedulerStatusLabel ?? '读取中'),
                  subtitle: Text(
                    dashboard == null
                        ? '等待服务端状态'
                        : '${dashboard.scheduledCount} 个任务已加入调度',
                  ),
                ),
                if (dashboard?.schedulerError case final error?
                    when error.isNotEmpty && error != '-')
                  Text(
                    error,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                if (dashboard != null) ...[
                  const Divider(height: 32),
                  Text('面板运行', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  _value(context, '已运行', dashboard.panelUptime),
                  _value(context, '系统 CPU', dashboard.systemCpuPercent),
                  _value(
                    context,
                    '面板 CPU',
                    '${dashboard.panelCpuCurrent}（峰值 ${dashboard.panelCpuPeak}）',
                  ),
                  if (resources != null) ...[
                    _value(context, '峰值周期', resources.cpuPeakPeriod),
                    _value(context, '系统负载', resources.loadAverage),
                    _value(
                      context,
                      '进程内存 RSS',
                      resources.processRssBytes == null
                          ? '不可用'
                          : _bytes(resources.processRssBytes!),
                    ),
                    const SizedBox(height: 16),
                    _usage(
                      context,
                      'RAM',
                      Icons.memory_outlined,
                      resources.ram,
                      '可用',
                    ),
                    const SizedBox(height: 16),
                    _usage(
                      context,
                      '磁盘',
                      Icons.storage_outlined,
                      resources.disk,
                      '剩余',
                    ),
                  ] else ...[
                    const SizedBox(height: 12),
                    Text('当前面板未提供资源用量', style: theme.textTheme.bodySmall),
                  ],
                  const Divider(height: 32),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    children: [
                      Text('最近异常', style: theme.textTheme.titleSmall),
                      TextButton.icon(
                        onPressed: onOpenRecords,
                        icon: const Icon(Icons.receipt_long_outlined),
                        label: const Text('查看记录'),
                      ),
                    ],
                  ),
                  if (incidents == null)
                    const Text('当前面板未提供异常摘要')
                  else if (incidents.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('暂无异常记录'),
                    )
                  else
                    for (final incident in incidents)
                      ListTile(
                        key: ValueKey('dashboard-incident-${incident.id}'),
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          incident.status == 'unknown'
                              ? Icons.help_outline
                              : Icons.error_outline,
                          color: incident.status == 'unknown'
                              ? theme.colorScheme.onSurfaceVariant
                              : theme.colorScheme.error,
                        ),
                        title: Text(
                          incident.taskName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${incident.statusLabel}\n${incident.startAt}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _showIncident(context, incident),
                      ),
                  const Divider(height: 32),
                  Text('近期调度', style: theme.textTheme.titleSmall),
                  if (dashboard.jobs.isEmpty)
                    const ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('当前没有待运行的调度任务'),
                    )
                  else
                    for (final job in dashboard.jobs.take(8))
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.schedule_outlined),
                        title: Text(
                          job.id,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          [
                            job.trigger,
                            job.nextRunTime,
                          ].where((value) => value.isNotEmpty).join('  ·  '),
                        ),
                      ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _metric(
    BuildContext context,
    double width,
    String label,
    String value,
    IconData icon,
  ) => SizedBox(
    width: width,
    child: Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onOpenTasks,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                icon,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 8),
              Text(value, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(label, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _value(BuildContext context, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label  ',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          TextSpan(text: value),
        ],
      ),
    ),
  );

  Widget _usage(
    BuildContext context,
    String label,
    IconData icon,
    PanelByteUsage? usage,
    String remainingLabel,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          Text(
            usage == null
                ? '不可用'
                : '${(usage.fraction * 100).toStringAsFixed(1)}%',
          ),
        ],
      ),
      if (usage != null) ...[
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: usage.fraction,
          minHeight: 6,
          semanticsLabel: '$label 已使用',
        ),
        const SizedBox(height: 8),
        Text('${_bytes(usage.usedBytes)} / ${_bytes(usage.totalBytes)}'),
        Text(
          '$remainingLabel ${_bytes(usage.remainingBytes)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ],
  );

  Future<void> _showIncident(
    BuildContext context,
    PanelDashboardIncident incident,
  ) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => FractionallySizedBox(
      heightFactor: 0.85,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '异常详情',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(sheetContext),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            SelectableText(
              incident.taskName,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 16),
            _value(context, '状态', incident.statusLabel),
            _value(context, '开始时间', incident.startAt),
            _value(context, '结束时间', incident.endAt),
            _value(context, '耗时', '${incident.durationSeconds} 秒'),
            _value(context, '退出码', incident.returnCode?.toString() ?? '未知'),
            _value(
              context,
              '重试',
              '${incident.retryAttempt} / ${incident.maxRetries}',
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                if (incident.taskId.isNotEmpty)
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      onOpenTask(incident.taskId, incident.taskName);
                    },
                    icon: const Icon(Icons.checklist),
                    label: const Text('查看任务'),
                  ),
                TextButton.icon(
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    onOpenRecords();
                  },
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('查看记录'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  static String _bytes(int bytes) {
    const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
  }
}
