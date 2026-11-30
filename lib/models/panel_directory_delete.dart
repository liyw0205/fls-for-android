import 'dart:convert';

import 'panel_script_file.dart';

bool _id(Object? value) =>
    value is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(value);
bool _path(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    utf8.encode(value).length <= 4096 &&
    !value.contains('\\') &&
    !RegExp(r'[\x00-\x1f]|^[a-zA-Z]:').hasMatch(value) &&
    value.split('/').every((part) => !{'', '.', '..'}.contains(part));
bool _count(Object? value, int maximum) =>
    value is int && value >= 0 && value <= maximum;
Map<String, dynamic> _row(Object? value, Set<String> fields) {
  if (value is! Map<String, dynamic> ||
      value.length != fields.length ||
      !fields.containsAll(value.keys)) {
    throw const FormatException('目录删除响应字段无效');
  }
  return value;
}

const _codes = {
  '',
  'interrupted',
  'deleted',
  'snapshot_conflict',
  'reference_conflict',
  'start_failed',
  'storage_unavailable',
  'atomic_move_unavailable',
  'entry_unknown',
  'attempt_limit',
};

bool _progress(Map<String, dynamic> row, {bool live = false}) {
  if (!_count(row['total'], 10000) ||
      row['total'] == 0 ||
      !_count(row['deleted'], row['total'] as int) ||
      !_codes.contains(row['code'])) {
    return false;
  }
  return switch (row['status']) {
    'completed' => row['deleted'] == row['total'] && row['code'] == 'deleted',
    'partial' || 'unknown' => !{'', 'deleted'}.contains(row['code']),
    'running' => live && row['active'] == true && row['code'] == '',
    _ => false,
  };
}

class PanelDirectoryDeleteReceipt {
  PanelDirectoryDeleteReceipt._(Map<String, dynamic> row)
    : requestId = row['request_id'] as String,
      jobId = row['job_id'] as String,
      action = row['action'] as String,
      status = row['status'] as String,
      deleted = row['deleted'] as int,
      total = row['total'] as int,
      code = row['code'] as String;

  final String requestId, jobId, action, status, code;
  final int deleted, total;

  factory PanelDirectoryDeleteReceipt.fromJson(
    Object? value,
    String requestId,
  ) {
    final row = _row(value, {
      'request_id',
      'job_id',
      'action',
      'status',
      'deleted',
      'total',
      'code',
    });
    if (!_id(requestId) ||
        row['request_id'] != requestId ||
        !_id(row['job_id']) ||
        !{'delete', 'continue'}.contains(row['action']) ||
        (row['action'] == 'delete'
            ? row['job_id'] != requestId
            : row['job_id'] == requestId) ||
        !_progress(row)) {
      throw const FormatException('原目录删除回执无效');
    }
    return PanelDirectoryDeleteReceipt._(row);
  }

  String get label => switch (status) {
    'completed' => '原次删除已完成',
    'partial' => '原次删除部分完成',
    _ => '原次删除结果仍未知',
  };
}

class PanelDirectoryDeleteJob {
  PanelDirectoryDeleteJob._(Map<String, dynamic> row)
    : jobId = row['job_id'] as String,
      requestId = row['request_id'] as String,
      path = row['path'] as String,
      status = row['status'] as String,
      active = row['active'] as bool,
      deleted = row['deleted'] as int,
      total = row['total'] as int,
      code = row['code'] as String;

  final String jobId, requestId, path, status, code;
  final bool active;
  final int deleted, total;

  factory PanelDirectoryDeleteJob.fromJson(Object? value, String jobId) {
    final row = _row(value, {
      'job_id',
      'request_id',
      'path',
      'status',
      'active',
      'deleted',
      'total',
      'code',
    });
    if (!_id(jobId) ||
        row['job_id'] != jobId ||
        !_id(row['request_id']) ||
        !_path(row['path']) ||
        row['active'] is! bool ||
        !_progress(row, live: true)) {
      throw const FormatException('当前目录删除作业无效');
    }
    return PanelDirectoryDeleteJob._(row);
  }

  String get label => switch (status) {
    'completed' => active ? '删除完成，正在收尾' : '删除已完成',
    'partial' => active ? '正在收尾' : '删除部分完成',
    'running' => '正在删除',
    _ => active ? '正在核对' : '当前结果未知',
  };
}

class PanelDirectoryDeletePreview {
  PanelDirectoryDeletePreview._({
    required this.path,
    required this.revision,
    required this.total,
    required this.deleted,
    required this.references,
    this.jobId,
    this.fileCount,
    this.directoryCount,
    this.sizeBytes,
  });

  final String path, revision;
  final String? jobId;
  final int total, deleted;
  final int? fileCount, directoryCount, sizeBytes;
  final List<PanelScriptDeleteReference> references;

  factory PanelDirectoryDeletePreview.fromJson(Object? value, {String? jobId}) {
    final remaining = jobId != null;
    final row = _row(
      value,
      remaining
          ? {'job_id', 'path', 'revision', 'deleted', 'total', 'references'}
          : {
              'path',
              'kind',
              'revision',
              'total_entries',
              'file_count',
              'directory_count',
              'size_bytes',
              'references',
            },
    );
    final total = row[remaining ? 'total' : 'total_entries'];
    if (!_path(row['path']) ||
        row['revision'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(row['revision'] as String) ||
        !_count(total, 10000) ||
        total == 0 ||
        row['references'] is! List ||
        (row['references'] as List).length > 200 ||
        (remaining
            ? !_id(jobId) ||
                  row['job_id'] != jobId ||
                  !_count(row['deleted'], (total as int) - 1)
            : row['kind'] != 'directory' ||
                  !_count(row['file_count'], total as int) ||
                  !_count(row['directory_count'], total) ||
                  row['directory_count'] == 0 ||
                  (row['file_count'] as int) +
                          (row['directory_count'] as int) !=
                      total ||
                  !_count(row['size_bytes'], 512 * 1024 * 1024))) {
      throw const FormatException('目录删除预览无效');
    }
    final ids = <String>{};
    final references = (row['references'] as List)
        .map((value) {
          final ref = _row(value, {'task_id', 'task_name', 'fields'});
          final parsed = PanelScriptDeleteReference.fromJson(ref);
          if (parsed.taskId.length > 200 ||
              RegExp(r'[\x00-\x1f]').hasMatch(parsed.taskId) ||
              !ids.add(parsed.taskId) ||
              parsed.fields.toSet().length != parsed.fields.length) {
            throw const FormatException('目录删除任务引用无效');
          }
          return parsed;
        })
        .toList(growable: false);
    return PanelDirectoryDeletePreview._(
      path: row['path'] as String,
      revision: row['revision'] as String,
      total: total,
      deleted: remaining ? row['deleted'] as int : 0,
      jobId: jobId,
      references: List.unmodifiable(references),
      fileCount: row['file_count'] as int?,
      directoryCount: row['directory_count'] as int?,
      sizeBytes: row['size_bytes'] as int?,
    );
  }
}

String directoryDeleteMessage(String code) => switch (code) {
  'snapshot_conflict' => '目录内容或身份发生变化，已停止删除',
  'reference_conflict' => '任务引用发生变化，需要重新确认',
  'start_failed' => '删除进程未能启动',
  'atomic_move_unavailable' => '当前存储不支持可靠交接，已停止处理',
  'entry_unknown' => '有条目的删除结果无法确认，不能继续',
  'attempt_limit' => '本次处理时限已到，可核对剩余范围后继续',
  'storage_unavailable' => '存储或记录写入失败，请核对当前作业',
  'interrupted' => '尚无可确认的最终结果',
  _ => '',
};
