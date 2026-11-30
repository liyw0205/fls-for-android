import 'panel_log_cleanup.dart';

class PanelLogCleanupReceipt {
  const PanelLogCleanupReceipt._({
    required this.requestId,
    required this.action,
    required this.state,
    required this.status,
    required this.cleanupId,
    required this.code,
    required this.counts,
  });

  final String requestId;
  final String action;
  final String state;
  final String status;
  final String? cleanupId;
  final String code;
  final Map<String, int>? counts;

  factory PanelLogCleanupReceipt.fromJson(Object? value, String requestId) {
    const keys = {
      'request_id',
      'kind',
      'action',
      'state',
      'status',
      'cleanup_id',
      'code',
      'counts',
    };
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.containsAll(value.keys) ||
        !validLogCleanupId(requestId) ||
        value['request_id'] != requestId ||
        value['kind'] != 'log_cleanup' ||
        !const {'delete', 'reconcile'}.contains(value['action'])) {
      throw const FormatException('原日志清理回执身份无效');
    }
    final action = value['action'] as String;
    final cleanupId = value['cleanup_id'];
    if (cleanupId != null &&
        (!validLogCleanupId(cleanupId) ||
            (action == 'delete') != (cleanupId == requestId))) {
      throw const FormatException('原日志清理目标身份无效');
    }
    final raw = value['counts'];
    Map<String, int>? counts;
    if (raw != null) {
      final outcomes = action == 'delete'
          ? logCleanupOutcomes.toSet()
          : const {'missing', 'conflict', 'unknown', 'skipped'};
      if (cleanupId == null ||
          raw is! Map<String, dynamic> ||
          raw.length != outcomes.length ||
          !outcomes.containsAll(raw.keys) ||
          raw.values.any((v) => v is! int || v < 0 || v > 200)) {
        throw const FormatException('原日志清理计数无效');
      }
      counts = {for (final key in outcomes) key: raw[key] as int};
      final total = counts.values.fold<int>(0, (a, b) => a + b);
      if (total < 1 || total > 200) {
        throw const FormatException('原日志清理总数无效');
      }
    }
    final state = value['state'],
        status = value['status'],
        code = value['code'];
    final unknown = counts?['unknown'] ?? 0;
    final valid =
        state == 'unknown' && status == 'unknown' && code == 'interrupted' ||
        state == 'recorded' &&
            (status == 'rejected' &&
                    counts == null &&
                    const {
                      'invalid_request',
                      'preview_expired',
                      'preview_mismatch',
                      'not_found',
                      'busy',
                    }.contains(code) ||
                counts != null &&
                    (status == 'completed' &&
                            unknown == 0 &&
                            code ==
                                (action == 'delete'
                                    ? 'delete_finished'
                                    : 'observation_finished') ||
                        status == 'unknown' &&
                            unknown > 0 &&
                            code ==
                                (action == 'delete'
                                    ? 'deletion_unknown'
                                    : 'observation_unknown')));
    if (!valid) throw const FormatException('原日志清理结论无效');
    return PanelLogCleanupReceipt._(
      requestId: requestId,
      action: action,
      state: state as String,
      status: status as String,
      cleanupId: cleanupId as String?,
      code: code as String,
      counts: counts == null ? null : Map.unmodifiable(counts),
    );
  }

  String get resultLabel => switch (status) {
    'completed' => action == 'delete' ? '原次清理已完成记录' : '本次现场核对已完成记录',
    'rejected' => action == 'delete' ? '原请求未开始删除' : '原请求未开始核对',
    _ => action == 'delete' ? '原次删除结果仍未知' : '本次现场核对结果仍未知',
  };
}
