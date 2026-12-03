import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_test_http.dart';

const historyLogName = 'previous run.log';
const historyLogText = 'recorded previous run\nWARNING previous retry\n';

Map<String, dynamic> historyLogRow({bool withLog = true}) => {
  'id': 'previous-run',
  'task_id': 'daily',
  'task_name': '每日历史任务',
  'command': 'python daily.py',
  'status': 'success',
  'start_at': '2026-12-02 08:00:00',
  'duration_seconds': 3,
  if (withLog) 'log_filename': historyLogName,
};

http.Response historyLogResponse(http.Request request, {bool withLog = true}) {
  final path = request.url.path;
  if (path == '/api/history') {
    return utf8Response(
      jsonEncode({
        'ok': true,
        'items': [historyLogRow(withLog: withLog)],
        'page': 1,
        'pages': 1,
        'total': 1,
      }),
      200,
    );
  }
  if (path == '/api/task/daily') {
    return utf8Response(
      jsonEncode({
        'ok': true,
        'task': {'id': 'daily', 'name': '每日历史任务', 'command': 'python daily.py'},
        'runtime': {'active': false, 'status': 'stopped'},
        'history': [historyLogRow(withLog: withLog)],
      }),
      200,
    );
  }
  if (path == '/api/task/daily/log') {
    return utf8Response(
      jsonEncode({'ok': true, 'log': 'different current log'}),
      200,
    );
  }
  if (request.url.pathSegments.length >= 3 &&
      request.url.pathSegments[2] == historyLogName) {
    if (path.endsWith('/download')) return utf8Response(historyLogText, 200);
    return utf8Response(
      jsonEncode({
        'ok': true,
        'filename': historyLogName,
        'lines': 2,
        'log': historyLogText,
      }),
      200,
    );
  }
  throw TestFailure('Unexpected history log request ${request.url}');
}
