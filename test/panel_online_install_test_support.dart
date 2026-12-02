import 'package:http/http.dart' as http;
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_online_scripts_manager.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_control_recovery_test.dart' show controlJson, controlPanel;

const installParent = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const installChild = 'cccccccccccccccccccccccccccccccc';
const installActions = [
  'install',
  'install_stop',
  'install_retry',
  'install_start_retry',
  'install_task_confirm',
  'install_task_retry',
  'install_reload',
];

Map<String, dynamic> installCapabilities() => {
  'ok': true,
  'capabilities': {
    'version': 1,
    'original_results': true,
    'actions': installActions,
    'max_records': 4096,
    'max_record_bytes': 16384,
    'automatic_expiry': false,
  },
};

http.Response? installProtocolRead(http.Request request) {
  if (request.url.path.endsWith('/installation')) return installationResponse();
  if (request.url.path.endsWith('/install-action-capabilities')) {
    return controlJson(installCapabilities());
  }
  return null;
}

Map<String, dynamic> installResult(
  String action,
  String id, {
  String parent = installParent,
  String child = installChild,
  (String, String, String, String, String)? outcome,
  String state = 'recorded',
}) {
  final result =
      outcome ??
      switch (action) {
        'install' => (
          'accepted',
          'not_applicable',
          'unknown',
          'unknown',
          'install_accepted',
        ),
        'install_stop' => (
          'requested',
          'persisted',
          'not_applicable',
          'not_applicable',
          'stop_requested',
        ),
        'install_retry' => (
          'accepted',
          'not_applicable',
          'unknown',
          'unknown',
          'retry_accepted',
        ),
        'install_start_retry' => (
          'accepted',
          'not_applicable',
          'unknown',
          'unknown',
          'start_retry_accepted',
        ),
        'install_task_confirm' => (
          'confirmed',
          'not_applicable',
          'published',
          'not_attempted',
          'published',
        ),
        'install_task_retry' => (
          'imported',
          'not_applicable',
          'published',
          'applied',
          'tasks_imported',
        ),
        _ => (
          'applied',
          'not_applicable',
          'published',
          'applied',
          'scheduler_applied',
        ),
      };
  return {
    'request_id': id,
    'kind': 'online_script_install',
    'action': action,
    'state': state,
    'status': result.$1,
    'install_id': action == 'install' ? id : parent,
    'child_install_id':
        action == 'install_retry' &&
            const {'retry_accepted', 'retry_already_exists'}.contains(result.$5)
        ? child
        : null,
    'stop': result.$2,
    'publication': result.$3,
    'scheduler': result.$4,
    'code': result.$5,
  };
}

PanelActionRecord installRecord([String id = requestId]) => PanelActionRecord(
  panelId: controlPanel,
  installationId: installationId,
  kind: 'online_script_install',
  requestId: id,
  createdAt: DateTime.utc(2026, 12, 2),
);

Future<Map<String, dynamic>> submitManagedInstall(
  PanelOnlineScriptsManager manager,
  String action, {
  String id = requestId,
  void Function()? beforeDispatch,
}) => switch (action) {
  'install' => manager.startInstall(
    scriptId: 'private-script',
    requestId: id,
    proxyId: 'private-proxy',
    importTasks: true,
    taskIndexes: [2],
    beforeDispatch: beforeDispatch,
  ),
  'install_stop' => manager.stopInstall(
    installParent,
    requestId: id,
    beforeDispatch: beforeDispatch,
  ),
  'install_retry' => manager.retryInstall(
    installParent,
    requestId: id,
    proxyId: 'private-proxy',
    beforeDispatch: beforeDispatch,
  ),
  'install_start_retry' => manager.retryInstallStart(
    installParent,
    requestId: id,
    beforeDispatch: beforeDispatch,
  ),
  'install_task_confirm' => manager.confirmImportedTasks(
    installParent,
    requestId: id,
    beforeDispatch: beforeDispatch,
  ),
  'install_task_retry' => manager.retryImportedTasks(
    installParent,
    requestId: id,
    beforeDispatch: beforeDispatch,
  ),
  _ => manager.reloadScheduler(
    installParent,
    requestId: id,
    beforeDispatch: beforeDispatch,
  ),
};
