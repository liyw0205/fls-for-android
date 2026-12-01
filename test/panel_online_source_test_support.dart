import 'dart:convert';

import 'package:http/http.dart' as http;

import 'panel_action_recovery_test.dart' show installationResponse;
import 'panel_test_http.dart';

const sourceActions = [
  'source_save',
  'refresh',
  'refresh_retry',
  'refresh_confirm',
  'refresh_recover',
];

Map<String, dynamic> sourceCapabilities() => {
  'ok': true,
  'capabilities': {
    'version': 1,
    'original_results': true,
    'actions': sourceActions,
    'max_records': 4096,
    'max_record_bytes': 16384,
    'automatic_expiry': false,
  },
};

http.Response? sourceProtocolRead(http.Request request) {
  if (request.url.path.endsWith('/installation')) return installationResponse();
  if (request.url.path.endsWith('/source-action-capabilities')) {
    return utf8Response(jsonEncode(sourceCapabilities()), 200);
  }
  return null;
}

Map<String, dynamic> sourceResult(
  String action,
  String id, {
  String parent = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
  bool rejected = false,
}) => {
  'request_id': id,
  'kind': 'online_script_source',
  'action': action,
  'state': 'recorded',
  'status': rejected
      ? 'rejected'
      : switch (action) {
          'source_save' => 'saved',
          'refresh' || 'refresh_retry' => 'accepted',
          'refresh_confirm' => 'confirmed',
          _ => 'repaired',
        },
  'refresh_request_id': switch (action) {
    'source_save' => null,
    'refresh' || 'refresh_retry' => id,
    _ => parent,
  },
  'original_request_id': const {'source_save', 'refresh'}.contains(action)
      ? null
      : parent,
  'code': rejected
      ? 'conflict'
      : switch (action) {
          'source_save' => 'source_saved',
          'refresh' => 'refresh_accepted',
          'refresh_retry' => 'retry_accepted',
          'refresh_confirm' => 'published',
          _ => 'receipt_recovered',
        },
};
