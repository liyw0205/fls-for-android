import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_action_recovery_view.dart';
import 'package:fls_for_android/features/panel_restore_recovery_view.dart';
import 'package:fls_for_android/services/panel_action_recovery.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_action_recovery_test.dart'
    show installationId, installationResponse, requestId;
import 'panel_backup_action_recovery_test.dart';
import 'panel_backup_maintenance_recovery_test.dart';
import 'panel_backup_original_view_test.dart'
    show waitForBackupQuery, backgroundBackupView, resumeBackupView;
import 'panel_backup_restore_recovery_test.dart';
import 'panel_data_recovery_auth_test.dart';
import 'panel_test_http.dart';
import 'script_layout_support.dart';

class DataRecoveryViewFixture {
  DataRecoveryViewFixture({this.orphan = false, this.lost = false});
  final bool orphan;
  final bool lost;
  final calls = <http.Request>[];
  final actions = <String, Map<String, Object?>>{};
  String? lastAction;
  String state = 'prepared';
  String? waitingStage;
  int delayedStatus = 200;
  final started = Completer<void>();
  final release = Completer<void>();

  Future<http.Response> handle(http.Request request) async {
    calls.add(request);
    final path = request.url.path;
    final stage = request.method == 'POST'
        ? 'post'
        : path.endsWith('/installation')
        ? 'installation'
        : path.endsWith('/capabilities')
        ? 'capability'
        : path.endsWith('/restores/$requestId')
        ? 'restore'
        : path.endsWith('/directory-maintenance/$requestId')
        ? 'directory'
        : 'other';
    if (stage == waitingStage) {
      if (!started.isCompleted) started.complete();
      await release.future;
      if (delayedStatus != 200) return backupJson({'ok': false}, delayedStatus);
    }
    if (path.endsWith('/installation')) {
      return request.headers.containsKey('X-FLS-Recovery-Restore')
          ? installationResponse()
          : dataBusy();
    }
    if (path.contains('/restore-action-requests/')) {
      final id = path.split('/').last;
      return backupJson({
        'ok': true,
        'receipt': actions[id] ?? restoreOriginal(),
      });
    }
    if (path.contains('/maintenance-action-requests/')) {
      return backupJson({'ok': true, 'receipt': actions[path.split('/').last]});
    }
    expect(request.headers['X-FLS-Recovery-Restore'], requestId);
    expect(request.headers['X-FLS-Installation'], installationId);
    expect(request.followRedirects, false);
    if (stage == 'capability') {
      return backupJson({
        'ok': true,
        'items': ['data', 'scripts'],
        'formats': ['tar.gz', 'zip'],
        'upload_limit_bytes': 10000,
        'extracted_limit_bytes': 10000,
        'entry_limit': 100,
        'restore_enabled': true,
        'directory_maintenance_enabled': true,
        'directory_finalization_enabled': true,
      });
    }
    if (path.endsWith('/restore-action-capabilities')) {
      return backupJson(restoreCapabilities());
    }
    if (path.endsWith('/maintenance-action-capabilities')) {
      return backupJson(maintenanceCapabilities());
    }
    if (stage == 'restore') {
      return orphan
          ? backupJson({'ok': false}, 503)
          : backupJson(
              currentRestorePayload(
                id: requestId,
                state: 'unknown',
                directory: state == 'prepared',
              ),
            );
    }
    if (stage == 'directory') {
      return backupJson({
        'ok': true,
        'directory': {
          'request_id': requestId,
          'version': 'e' * 64,
          'state': state,
          'outcome': state == 'prepared' ? 'pending' : 'not_applied',
          'restore_items': ['data'],
          'receipt_state': orphan ? 'unavailable' : 'available',
          'active': false,
          'recover_allowed': orphan && state == 'prepared',
          'finalize_allowed': orphan && state == 'rolled_back',
          'evidence_retained': true,
        },
      });
    }
    if (stage == 'post') {
      final body = jsonDecode(request.body) as Map;
      final id = body['request_id'] as String;
      expect(body['record_result'], true);
      expect(body['confirm'], true);
      expect(id, isNot(requestId));
      lastAction = id;
      final finalize = path.endsWith('/finalize');
      expect(
        path,
        orphan
            ? '/panel/api/backup/native/directory-maintenance/$requestId/${finalize ? 'finalize' : 'recover'}'
            : '/panel/api/backup/native/restores/$requestId/recover-directories',
      );
      final row = orphan
          ? {
              ...maintenanceOriginal(
                id: id,
                action: finalize
                    ? 'finalize_directories'
                    : 'recover_directories',
              ),
              'restore_id': requestId,
            }
          : restoreOriginal(
              id: id,
              action: 'recover_directories',
              target: requestId,
            );
      actions[id] = row;
      state = finalize ? 'finalized' : 'rolled_back';
      if (lost) throw http.ClientException('lost after effect');
      return backupJson({'ok': true, 'receipt': row});
    }
    throw StateError('Unexpected recovery request ${request.method} $path');
  }

  int get posts => calls.where((request) => request.method == 'POST').length;
  int get currentReads => calls
      .where(
        (request) =>
            request.url.path.endsWith('/restores/$requestId') ||
            request.url.path.endsWith('/directory-maintenance/$requestId'),
      )
      .length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'reconstructed original opens bound scene before current restore lookup',
    (tester) async {
      await const SharedPanelActionStore().add(dataRecord('backup_restore'));
      final fixture = DataRecoveryViewFixture(orphan: true);
      final api = dataApi(fixture.handle);
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelActionRecoveryView(
            manager: PanelActionRecoveryManager(
              api,
              const SharedPanelActionStore(),
            ),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await pumpUntilFound(tester, find.byTooltip('查询原请求'));
      expect(fixture.calls, isEmpty);
      await tapScriptControl(tester, find.byTooltip('查询原请求'));
      await pumpUntilFound(tester, find.text('打开恢复与目录现场'));
      expect(fixture.currentReads, 0);
      await tapScriptControl(tester, find.text('打开恢复与目录现场'));
      await pumpUntilFound(tester, find.text('恢复与目录现场'));
      expect(fixture.currentReads, 0);
      await tapScriptControl(tester, find.text('查询当前恢复与目录现场'));
      await pumpUntilFound(tester, find.text('原恢复回执无法读取，原结果仍未知'));
      expect(fixture.currentReads, 2);
      expect(fixture.posts, 0);
      expect(
        fixture.calls.any(
          (request) =>
              request.url.path.endsWith('/files') ||
              request.url.path.endsWith('/jobs'),
        ),
        false,
      );
    },
  );

  for (final orphan in [false, true]) {
    for (final lost in [false, true]) {
      testWidgets(
        'bound ${orphan ? 'orphan' : 'readable'} action lost=$lost keeps original separate from scene',
        (tester) async {
          final fixture = DataRecoveryViewFixture(orphan: orphan, lost: lost);
          final api = dataApi(fixture.handle);
          addTearDown(api.close);
          await tester.pumpWidget(
            MaterialApp(
              home: PanelRestoreRecoveryView(
                manager: PanelBackupManager(
                  api,
                  recoveryRestoreId: requestId,
                  expectedInstallation: installationId,
                ),
                onUnauthorized: (_) async {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(fixture.calls, isEmpty);
          await tapScriptControl(tester, find.text('查询当前恢复与目录现场'));
          await pumpUntilFound(tester, find.text('恢复目录现场'));
          await waitForBackupQuery(tester);
          await tapScriptControl(tester, find.text('恢复目录现场'));
          await pumpUntilFound(tester, find.text('确认恢复现场'));
          expect(fixture.posts, 0);
          await tapScriptControl(tester, find.text('确认恢复现场'));
          await pumpUntil(tester, () => fixture.posts == 1);
          await waitForBackupQuery(tester);
          expect(fixture.currentReads, 2);
          if (lost) {
            expect(find.text('操作已发送，结果尚未确认；请查询下方原结果'), findsOneWidget);
            await tapScriptControl(
              tester,
              find.byTooltip(orphan ? '查询原维护结果' : '查询原恢复结果'),
            );
            await pumpUntilFound(
              tester,
              find.text(orphan ? '本次已回滚目录替换' : '本次已回滚未完成的目录替换'),
            );
            expect(fixture.posts, 1);
            expect(fixture.currentReads, 2);
          }
          final records = await const SharedPanelActionStore().load(
            dataPanelId,
          );
          expect(
            records.single.kind,
            orphan ? 'backup_maintenance' : 'backup_restore',
          );
          expect(records.single.requestId, fixture.lastAction);
          expect(records.single.toJson().length, 5);
          await tapScriptControl(tester, find.text('查询当前恢复与目录现场'));
          await pumpUntilFound(tester, find.text('清单记录：原目录已回滚'));
          if (orphan) {
            await tapScriptControl(tester, find.text('结束现场维护'));
            await pumpUntilFound(tester, find.text('确认结束维护'));
            await tapScriptControl(tester, find.text('确认结束维护'));
            await pumpUntil(tester, () => fixture.posts == 2);
            await waitForBackupQuery(tester);
            expect(fixture.actions.keys.toSet(), hasLength(2));
            expect(fixture.currentReads, 4);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final stage in [
    'installation',
    'capability',
    'restore',
    'directory',
    'post',
  ]) {
    for (final status in [200, 401]) {
      for (final lifecycle in ['background', 'covered', 'replacement']) {
        testWidgets(
          '$stage late $status after $lifecycle cannot update or continue recovery',
          (tester) async {
            final fixture = DataRecoveryViewFixture()
              ..waitingStage = stage
              ..delayedStatus = status;
            final api = dataApi(fixture.handle);
            addTearDown(api.close);
            var manager = PanelBackupManager(
              api,
              recoveryRestoreId: requestId,
              expectedInstallation: installationId,
            );
            late StateSetter rebuild;
            var unauthorized = 0;
            final navigator = GlobalKey<NavigatorState>();
            await tester.pumpWidget(
              MaterialApp(
                navigatorKey: navigator,
                home: StatefulBuilder(
                  builder: (context, update) {
                    rebuild = update;
                    return PanelRestoreRecoveryView(
                      manager: manager,
                      onUnauthorized: (_) async {
                        unauthorized++;
                      },
                    );
                  },
                ),
              ),
            );
            await tapScriptControl(tester, find.text('查询当前恢复与目录现场'));
            if (stage == 'post') {
              await pumpUntilFound(tester, find.text('恢复目录现场'));
              await waitForBackupQuery(tester);
              await tapScriptControl(tester, find.text('恢复目录现场'));
              await pumpUntilFound(tester, find.text('确认恢复现场'));
              await tapScriptControl(tester, find.text('确认恢复现场'));
            }
            await pumpUntil(tester, () => fixture.started.isCompleted);
            if (lifecycle == 'background') {
              backgroundBackupView(tester);
            } else if (lifecycle == 'covered') {
              unawaited(
                navigator.currentState!.push<void>(
                  MaterialPageRoute(
                    builder: (_) => const Scaffold(body: Text('covered')),
                  ),
                ),
              );
              await tester.pumpAndSettle();
            } else {
              rebuild(
                () => manager = PanelBackupManager(
                  api,
                  recoveryRestoreId: requestId,
                  expectedInstallation: installationId,
                ),
              );
              await tester.pump();
            }
            final requests = fixture.calls.length;
            fixture.release.complete();
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 40)),
            );
            await tester.pumpAndSettle();
            expect(fixture.calls, hasLength(requests));
            expect(unauthorized, 0);
            expect(fixture.posts, stage == 'post' ? 1 : 0);
            if (lifecycle == 'background') {
              await resumeBackupView(tester);
            } else if (lifecycle == 'covered') {
              navigator.currentState!.pop();
              await tester.pumpAndSettle();
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final brightness in Brightness.values) {
    for (final size in [const Size(320, 640), const Size(900, 360)]) {
      for (final orphan in [false, true]) {
        testWidgets(
          'data recovery ${brightness.name} $size orphan=$orphan fits large text',
          (tester) async {
            final fixture = DataRecoveryViewFixture(orphan: orphan);
            final api = dataApi(fixture.handle);
            addTearDown(api.close);
            final key = await mountScriptLayout(
              tester,
              size,
              brightness,
              PanelRestoreRecoveryView(
                manager: PanelBackupManager(
                  api,
                  recoveryRestoreId: requestId,
                  expectedInstallation: installationId,
                ),
                onUnauthorized: (_) async {},
              ),
            );
            await tapScriptControl(tester, find.text('查询当前恢复与目录现场'));
            await pumpUntil(tester, () => fixture.currentReads == 2);
            await waitForBackupQuery(tester);
            final prefix =
                'data-recovery-${brightness.name}-${size.width.toInt()}-${orphan ? 'orphan' : 'readable'}';
            await revealScriptControl(tester, find.text('恢复目录现场'));
            await captureScriptLayout(tester, key, '$prefix-current');
            await tapScriptControl(tester, find.text('恢复目录现场'));
            await pumpUntilFound(tester, find.text('确认恢复现场'));
            await captureScriptLayout(tester, key, '$prefix-confirm');
            await tapScriptControl(tester, find.text('返回'));
            expect(fixture.posts, 0);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}
