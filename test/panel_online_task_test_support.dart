import 'package:http/http.dart' as http;

import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_online_scripts_manager.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_control_recovery_test.dart' show controlJson, controlPanel;

const taskParent = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const taskRefresh = 'cccccccccccccccccccccccccccccccc';
const taskActions = [
  'import_tasks',
  'import_confirm',
  'import_reload',
  'import_archive',
  'task_link',
  'refresh_task_link',
  'task_link_confirm',
  'task_link_archive',
];

Map<String, dynamic> taskCapabilities() => {
  'ok': true,
  'capabilities': {
    'version': 1,
    'original_results': true,
    'actions': taskActions,
    'max_records': 4096,
    'max_record_bytes': 16384,
    'automatic_expiry': false,
  },
};

http.Response? taskProtocolRead(http.Request request) {
  if (request.url.path.endsWith('/installation')) return installationResponse();
  if (request.url.path.endsWith('/task-action-capabilities')) {
    return controlJson(taskCapabilities());
  }
  return null;
}

Map<String, dynamic> taskResult(
  String action,
  String id, {
  String parent = taskParent,
  String refresh = taskRefresh,
  (String, String, String, String)? outcome,
  String state = 'recorded',
}) {
  final result =
      outcome ??
      switch (action) {
        'import_tasks' => (
          'imported',
          'published',
          'applied',
          'tasks_imported',
        ),
        'import_confirm' => (
          'confirmed',
          'published',
          'not_attempted',
          'published',
        ),
        'import_reload' => (
          'applied',
          'published',
          'applied',
          'scheduler_applied',
        ),
        'import_archive' => (
          'archived',
          'unknown',
          'not_attempted',
          'request_archived',
        ),
        'task_link_confirm' => (
          'confirmed',
          'merged',
          'not_applicable',
          'merged',
        ),
        'task_link_archive' => (
          'archived',
          'unknown',
          'not_applicable',
          'request_archived',
        ),
        _ => ('synchronized', 'merged', 'not_applicable', 'tasks_synchronized'),
      };
  return {
    'request_id': id,
    'kind': 'online_script_task',
    'action': action,
    'state': state,
    'status': result.$1,
    'operation_request_id': const {'import_tasks', 'task_link'}.contains(action)
        ? id
        : parent,
    'refresh_request_id': action == 'refresh_task_link' ? refresh : null,
    'publication': result.$2,
    'scheduler': result.$3,
    'code': result.$4,
  };
}

PanelActionRecord taskRecord([String id = requestId]) => PanelActionRecord(
  panelId: controlPanel,
  installationId: installationId,
  kind: 'online_script_task',
  requestId: id,
  createdAt: DateTime.utc(2026, 12, 2),
);

Future<Map<String, dynamic>> submitManagedTask(
  PanelOnlineScriptsManager manager,
  String action, {
  String id = requestId,
  void Function()? beforeDispatch,
}) => switch (action) {
  'import_tasks' => manager.importTasks(
    scriptId: 'private-script',
    requestId: id,
    taskIndexes: [2],
    enableTasks: true,
    beforeDispatch: beforeDispatch,
  ),
  'import_confirm' => manager.confirmTaskImport(
    taskParent,
    requestId: id,
    beforeDispatch: beforeDispatch,
  ),
  'import_reload' => manager.reloadTaskImportScheduler(
    taskParent,
    requestId: id,
    beforeDispatch: beforeDispatch,
  ),
  'import_archive' => manager.archiveTaskImport(
    taskParent,
    requestId: id,
    beforeDispatch: beforeDispatch,
  ),
  'task_link' || 'refresh_task_link' => manager.linkTasks(
    scriptId: 'private-script',
    requestId: id,
    proxyId: 'private-proxy',
    refreshRequestId: action == 'refresh_task_link' ? taskRefresh : '',
    taskLinkRequestId: action == 'refresh_task_link' ? taskParent : null,
    beforeDispatch: beforeDispatch,
  ),
  'task_link_confirm' => manager.confirmTaskLink(
    taskParent,
    requestId: id,
    beforeDispatch: beforeDispatch,
  ),
  _ => manager.archiveTaskLink(
    taskParent,
    requestId: id,
    beforeDispatch: beforeDispatch,
  ),
};
