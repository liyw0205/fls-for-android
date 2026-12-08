import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/features/panel_backup_view.dart';
import 'package:fls_for_android/models/panel_backup.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_backup_manager.dart';
import 'package:fls_for_android/services/panel_backup_recovery.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'panel_test_http.dart';
import 'script_layout_support.dart';

const _filename = '区域归档与每日脚本核对-完整配置和脚本-20261129.tar.gz';
const _archive = '区域归档与每日脚本核对-完整配置和脚本-20261129.zip';
const _panel = 'https://backup.example.invalid';
const _bridge = MethodChannel('top.fls/file_bridge');
final _preflightId = 'a' * 32;
final _restoreId = 'c' * 32;
final _deleteId = 'd' * 32;
final _version = 'f' * 64;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(360, 640),
      const Size(900, 360),
      const Size(1280, 720),
    ]) {
      final prefix = 'backup-${brightness.name}-${size.width.toInt()}';

      testWidgets('$prefix files, pagination and empty create scope cancel', (
        tester,
      ) async {
        final fixture = _Fixture();
        final key = await _mount(tester, size, brightness, fixture);
        await _ready(tester);
        await captureScriptLayout(tester, key, '$prefix-files');
        await _tap(tester, find.byTooltip('下一页'));
        await _ready(tester);
        expect(fixture.fileReads.last.url.queryParameters['page'], '2');
        await _tap(tester, find.byTooltip('创建备份'));
        await _modal(tester);
        await captureScriptLayout(tester, key, '$prefix-create');
        await _tap(tester, find.text('配置数据'));
        await _tap(tester, find.text('脚本'));
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '开始备份'))
              .onPressed,
          isNull,
        );
        await captureScriptLayout(tester, key, '$prefix-create-empty');
        await _tap(tester, find.text('配置数据'));
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '开始备份'))
              .onPressed,
          isNotNull,
        );
        await _tap(tester, find.text('取消'));
        await _ready(tester);
        for (final label in ['原请求记录', '预检查备份', '创建备份', '刷新']) {
          expect(find.byTooltip(label).hitTestable(), findsOneWidget);
        }
        expectScriptSingleLineLabel(tester, find.text('备份恢复'));
        expect(fixture.posts, isEmpty);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix streamed export, retry and full delete target', (
        tester,
      ) async {
        final fixture = _Fixture();
        await _fileBridge(tester, fixture);
        final key = await _mount(tester, size, brightness, fixture);
        await _ready(tester);
        await _fileAction(tester, '导出');
        await pumpUntil(tester, () => fixture.downloads.length == 1);
        fixture.downloads.single.add(List.filled(1024, 1));
        await pumpUntilFound(tester, find.text('1 KB / 2 KB · 50%'));
        await captureScriptLayout(tester, key, '$prefix-download-half');
        expectScriptTextUnclipped(tester, find.text('1 KB / 2 KB · 50%'));
        final list = find.byType(ListView).hitTestable().first;
        expect(tester.getSize(list).height, greaterThanOrEqualTo(48));
        fixture.downloads.single.addError(StateError('fixture stream lost'));
        unawaited(fixture.downloads.single.close());
        await pumpUntilFound(tester, find.byTooltip('备份操作'));
        await captureScriptLayout(tester, key, '$prefix-download-failed');
        expect(fixture.exports, isEmpty);
        await _fileAction(tester, '导出');
        await pumpUntil(tester, () => fixture.downloads.length == 2);
        fixture.downloads.last.add(List.filled(2048, 2));
        unawaited(fixture.downloads.last.close());
        await pumpUntil(tester, () => fixture.exports.length == 1);
        await pumpUntilFound(tester, find.byTooltip('备份操作'));
        await _fileAction(tester, '删除');
        await _modal(tester);
        await captureScriptLayout(tester, key, '$prefix-delete-confirm');
        final target = find.text('$_filename\n2 KB');
        expectScriptTextUnclipped(tester, target);
        await _reveal(tester, target);
        await _tap(tester, find.text('取消'));
        expect(fixture.downloadReads, hasLength(2));
        expect(fixture.exports.single, List.filled(2048, 2));
        expect(fixture.posts, isEmpty);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$prefix jobs and lost cancel query original ID once', (
        tester,
      ) async {
        final fixture = _Fixture();
        final key = await _mount(tester, size, brightness, fixture);
        await _ready(tester);
        await _tap(tester, find.text('作业 · 26'));
        await _ready(tester);
        await _tap(tester, find.byTooltip('下一页'));
        await _ready(tester);
        expect(fixture.jobReads.last.url.queryParameters['page'], '2');
        await captureScriptLayout(tester, key, '$prefix-job-running');
        await _tap(tester, find.byTooltip('取消备份'));
        await pumpUntilFound(tester, find.text('已取消'));
        await _ready(tester);
        expect(
          fixture.posts.single.url.path,
          endsWith('/jobs/job-original/cancel'),
        );
        expect(jsonDecode(fixture.posts.single.body), isEmpty);
        expect(fixture.jobQueries, 1);
        await _tap(tester, find.byTooltip('原请求记录'));
        await _modal(tester);
        await _tap(tester, find.byTooltip('查询原请求'));
        await _ready(tester);
        await captureScriptLayout(tester, key, '$prefix-job-original');
        expect(fixture.jobQueries, 2);
        expect(fixture.posts, hasLength(1));
        expect(_selectable('job-original'), findsOneWidget);
        await _tap(tester, find.text('关闭'));
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        '$prefix unavailable lists retain unknown original deletion',
        (tester) async {
          final fixture = _Fixture()..failLists = true;
          fixture.recovery.admitDelete(
            _deleteId,
            PanelBackupFile.fromJson(_file()),
          );
          final key = await _mount(tester, size, brightness, fixture);
          await pumpUntilFound(tester, find.text('重试'));
          await captureScriptLayout(tester, key, '$prefix-list-error');
          await _tap(tester, find.byTooltip('原请求记录'));
          await _modal(tester);
          await _reveal(tester, _selectable(_deleteId));
          await captureScriptLayout(tester, key, '$prefix-original-id');
          _expectSelectableFull(tester, _deleteId);
          await _reveal(tester, _selectable(_version));
          _expectSelectableFull(tester, _version);
          await _tap(tester, find.byTooltip('查询原请求'));
          await _ready(tester);
          await captureScriptLayout(tester, key, '$prefix-original-unknown');
          expect(fixture.deleteQueries, 1);
          expect(find.byTooltip('已核对，移除记录'), findsNothing);
          expect(fixture.recovery.find(_deleteId)!.canReview, isFalse);
          await _tap(tester, find.text('关闭'));
          expect(fixture.posts, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('$prefix archive staging, upload, checking and ready scope', (
        tester,
      ) async {
        final fixture = _Fixture()..gateUpload = true;
        await _fileBridge(tester, fixture);
        final key = await _mount(tester, size, brightness, fixture);
        await _ready(tester);
        await _tap(tester, find.text('恢复'));
        await _ready(tester);
        await _tap(tester, find.text('选择备份文件'));
        await pumpUntilFound(tester, find.text('读取本机文件'));
        await captureScriptLayout(tester, key, '$prefix-staging');
        fixture.releaseCopy.complete();
        await pumpUntil(tester, () => fixture.uploadStarted.isCompleted);
        await captureScriptLayout(tester, key, '$prefix-upload');
        fixture.releaseUpload.complete();
        await pumpUntilFound(tester, find.text('上传完成，面板正在校验归档'));
        await captureScriptLayout(tester, key, '$prefix-uploaded-checking');
        fixture.releasePreflight.complete();
        await pumpUntilFound(tester, find.text(_archive));
        await _ready(tester);
        await captureScriptLayout(tester, key, '$prefix-preflight-ready');
        expectScriptTextUnclipped(tester, find.text(_archive));
        await _reveal(tester, find.text('恢复依赖'));
        await _tap(tester, find.text('恢复依赖'));
        final dependencies = tester.widget<CheckboxListTile>(
          find.widgetWithText(CheckboxListTile, '恢复依赖'),
        );
        expect(dependencies.value, isTrue);
        for (final warning in [
          '恢复配置数据可能改变面板登录、安全验证或服务配置。',
          '归档包含原生会话数据库；本次预检查不会修改当前会话。',
        ]) {
          await _reveal(tester, find.text(warning));
          expectScriptTextUnclipped(tester, find.text(warning));
        }
        await captureScriptLayout(tester, key, '$prefix-preflight-warnings');
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(find.text(_archive), findsNothing);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await _ready(tester);
        expect(fixture.posts, hasLength(1));
        expect(fixture.uploadBodies.single, isNotEmpty);
        expect(
          fixture.recovery.find(fixture.uploadId!, kind: 'preflight'),
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        '$prefix checking preflight cancels once and queries original',
        (tester) async {
          final fixture = _Fixture()..preflightStatus = 'checking';
          fixture.recovery.admitPreflight(_preflightId, _archive);
          final key = await _mount(tester, size, brightness, fixture);
          await _ready(tester);
          await _openPreflight(tester);
          await _tap(tester, find.text('取消预检查'));
          await pumpUntilFound(tester, find.text('已请求取消，等待面板确认结果。'));
          await captureScriptLayout(tester, key, '$prefix-preflight-cancel');
          await _tap(tester, find.text('查询原预检查'));
          await _ready(tester);
          expect(fixture.preflightQueries, 2);
          expect(fixture.posts, hasLength(1));
          expect(
            fixture.posts.single.url.path,
            '/api/backup/native/preflights/$_preflightId/cancel',
          );
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '$prefix restore confirmation, history, unknown and followups',
        (tester) async {
          final fixture = _Fixture();
          fixture.recovery.admitPreflight(_preflightId, _archive);
          final key = await _mount(tester, size, brightness, fixture);
          await _ready(tester);
          await _openPreflight(tester);
          await _tap(tester, find.text('恢复依赖'));
          await _tap(tester, find.text('检查并提交恢复'));
          await _modal(tester);
          await captureScriptLayout(tester, key, '$prefix-restore-confirm');
          final confirmation = find.textContaining('归档：$_archive');
          expectScriptTextUnclipped(tester, confirmation);
          expect(
            tester.widget<Text>(confirmation).data,
            contains('范围：配置数据、脚本'),
          );
          await _reveal(tester, confirmation);
          await revealScriptDialogTextEnd(tester, '结果未知时只查询原请求，不要重新导入。');
          expectScriptDialogActionsReachable(tester, ['返回检查', '提交恢复']);
          await captureScriptLayout(tester, key, '$prefix-restore-confirm-end');
          await _tap(tester, find.text('返回检查'));
          await _tap(tester, find.byTooltip('下一页'));
          await pumpUntilFound(
            tester,
            find.textContaining('配置数据 + 脚本 · $_restoreId'),
          );
          await _ready(tester);
          expect(fixture.historyReads.last.url.queryParameters['offset'], '25');
          fixture.restoreState = 'unknown';
          await _tap(tester, find.byTooltip('查询此恢复请求'));
          await _ready(tester);
          await _reveal(tester, find.text('恢复结果未知'));
          await captureScriptLayout(tester, key, '$prefix-restore-unknown');
          await _tap(tester, find.text('确认归档已应用'));
          await _modal(tester);
          await captureScriptLayout(tester, key, '$prefix-resolve-confirm');
          expectScriptTextUnclipped(tester, find.textContaining('请先在面板实际检查'));
          await _tap(tester, find.text('继续检查'));
          fixture.restoreState = 'restored';
          await _tap(tester, find.text('查询原恢复请求'));
          await _ready(tester);
          await _tap(tester, find.text('仅重新加载调度器'));
          await _modal(tester);
          await captureScriptLayout(tester, key, '$prefix-scheduler-confirm');
          expectScriptTextUnclipped(tester, find.textContaining('这只重新加载当前'));
          await _tap(tester, find.text('取消'));
          await _tap(tester, find.text('单独安装恢复依赖'));
          await _modal(tester);
          await captureScriptLayout(
            tester,
            key,
            '$prefix-dependencies-confirm',
          );
          expectScriptTextUnclipped(tester, find.textContaining('这会在面板环境运行'));
          await _tap(tester, find.text('取消'));
          expect(fixture.restoreQueries, 2);
          expect(fixture.posts, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '$prefix onsite directory and dependency queries and cancel',
        (tester) async {
          final fixture = _Fixture();
          final key = await _mount(tester, size, brightness, fixture);
          await _ready(tester);
          await _tap(tester, find.text('现场维护'));
          await _ready(tester);
          await _tap(tester, find.byTooltip('下一页现场'));
          await _top(tester);
          await pumpUntilFound(tester, _selectable(_restoreId));
          await _ready(tester);
          expect(
            fixture.directoryReads.last.url.queryParameters['offset'],
            '25',
          );
          await _tap(tester, find.byTooltip('查询目录现场'));
          await _ready(tester);
          expect(fixture.directoryQueries, 1);
          await _tap(tester, find.text('恢复目录现场'));
          await _modal(tester);
          await captureScriptLayout(tester, key, '$prefix-directory-confirm');
          expectScriptTextUnclipped(tester, find.textContaining('将按原事务清单回滚'));
          await revealScriptDialogTextEnd(tester, '维护完成前继续限制写入。');
          expectScriptDialogActionsReachable(tester, ['返回', '确认恢复现场']);
          await captureScriptLayout(
            tester,
            key,
            '$prefix-directory-confirm-end',
          );
          await _tap(tester, find.text('返回'));
          await _tap(tester, find.text('结束现场维护'));
          await _modal(tester);
          await captureScriptLayout(tester, key, '$prefix-finalize-confirm');
          expectScriptTextUnclipped(tester, find.textContaining('请先核对目录结果'));
          await revealScriptDialogTextEnd(tester, '此次维护不会安装依赖或重新加载调度器。');
          expectScriptDialogActionsReachable(tester, ['返回', '确认结束维护']);
          await captureScriptLayout(
            tester,
            key,
            '$prefix-finalize-confirm-end',
          );
          await _tap(tester, find.text('返回'));
          await _tap(tester, find.text('依赖资源'));
          await _ready(tester);
          await _tap(tester, find.byTooltip('下一页依赖现场'));
          await _top(tester);
          await pumpUntilFound(tester, _selectable(_restoreId));
          await _ready(tester);
          expect(
            fixture.dependencyReads.last.url.queryParameters['offset'],
            '25',
          );
          await _tap(tester, find.byTooltip('查询依赖现场'));
          await _ready(tester);
          expect(fixture.dependencyQueries, 1);
          await _reveal(tester, find.text('原安装与恢复结果未知'));
          await captureScriptLayout(tester, key, '$prefix-dependency-unknown');
          await _tap(tester, find.text('清理依赖资源'));
          await _modal(tester);
          await captureScriptLayout(tester, key, '$prefix-cleanup-confirm');
          expectScriptTextUnclipped(tester, find.textContaining('将清理原操作遗留'));
          await revealScriptDialogTextEnd(tester, '原安装与恢复结果仍未知。');
          expectScriptDialogActionsReachable(tester, ['返回', '确认清理资源']);
          await captureScriptLayout(tester, key, '$prefix-cleanup-confirm-end');
          await _tap(tester, find.text('返回'));
          expect(fixture.posts, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

Future<GlobalKey> _mount(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  _Fixture fixture,
) async {
  final api = PanelApiClient(
    baseUrl: _panel,
    credentials: const PanelSessionCredentials(
      cookie: 'fls_native_session=fixture',
      csrfToken: 'fixture-csrf',
    ),
    client: _FixtureClient(fixture),
  );
  addTearDown(api.close);
  return mountScriptLayout(
    tester,
    size,
    brightness,
    PanelBackupView(
      manager: PanelBackupManager(api, recovery: fixture.recovery),
      onUnauthorized: (_) async => fail('Unexpected unauthorized fixture'),
    ),
  );
}

Future<void> _ready(WidgetTester tester) async {
  await pumpUntil(
    tester,
    () =>
        find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        find.byType(LinearProgressIndicator).evaluate().isEmpty,
  );
  await tester.pumpAndSettle();
}

Future<void> _modal(WidgetTester tester) async {
  await pumpUntilFound(tester, find.byType(AlertDialog));
  await tester.pump(const Duration(milliseconds: 350));
}

Future<Finder> _reveal(WidgetTester tester, Finder target) async {
  if (target.hitTestable().evaluate().length == 1) return target.hitTestable();
  final dialog = find.byType(AlertDialog);
  if (dialog.evaluate().isNotEmpty) {
    final scoped = find.descendant(of: dialog, matching: target);
    await tester.ensureVisible(scoped);
    await tester.pump(const Duration(milliseconds: 350));
    return scoped;
  }
  if (target.evaluate().length == 1 &&
      find
          .ancestor(of: target, matching: find.byType(ListView))
          .evaluate()
          .isEmpty) {
    await tester.ensureVisible(target);
    await tester.pump(const Duration(milliseconds: 350));
    return target;
  }
  final list = find.byType(ListView).hitTestable().first;
  final scoped = find.descendant(of: list, matching: target);
  final scrollable = find
      .descendant(of: list, matching: find.byType(Scrollable))
      .first;
  if (scoped.evaluate().isEmpty) {
    // A prior action can leave the list below a lazily built target.
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pump();
    await tester.scrollUntilVisible(
      scoped,
      250,
      scrollable: scrollable,
      maxScrolls: 100,
    );
  }
  await tester.ensureVisible(scoped);
  await tester.pump(const Duration(milliseconds: 350));
  return scoped;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  final visible = (await _reveal(tester, target)).hitTestable();
  expect(visible, findsOneWidget);
  await tester.tap(visible);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _top(WidgetTester tester) async {
  final list = find.byType(ListView).hitTestable().first;
  final scrollable = find
      .descendant(of: list, matching: find.byType(Scrollable))
      .first;
  tester.state<ScrollableState>(scrollable).position.jumpTo(0);
  await tester.pump();
}

Future<void> _fileAction(WidgetTester tester, String action) async {
  await _tap(tester, find.byTooltip('备份操作'));
  await tester.pump(const Duration(milliseconds: 350));
  await _tap(tester, find.text(action));
}

Future<void> _openPreflight(WidgetTester tester) async {
  await _tap(tester, find.byTooltip('原请求记录'));
  await _modal(tester);
  await _tap(tester, find.byTooltip('查询原请求'));
  await pumpUntilFound(tester, find.byTooltip('查看原请求详情'));
  await _tap(tester, find.byTooltip('查看原请求详情'));
  await _ready(tester);
}

Finder _selectable(String text) => find.byWidgetPredicate(
  (widget) => widget is SelectableText && widget.data == text,
);

void _expectSelectableFull(WidgetTester tester, String text) {
  final editable = find.descendant(
    of: _selectable(text),
    matching: find.byType(EditableText),
  );
  final render = tester.state<EditableTextState>(editable).renderEditable;
  final boxes = render.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: text.length),
  );
  expect(boxes, isNotEmpty);
  final bounds = (Offset.zero & render.size).inflate(1);
  for (final box in boxes) {
    expect(bounds.contains(box.toRect().center), isTrue);
  }
}

Future<void> _fileBridge(WidgetTester tester, _Fixture fixture) async {
  final directory = await tester.runAsync(
    () => Directory.systemTemp.createTemp('backup-layout-'),
  );
  final originalProvider = PathProviderPlatform.instance;
  PathProviderPlatform.instance = _TemporaryPath(directory!.path);
  addTearDown(() async {
    PathProviderPlatform.instance = originalProvider;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _bridge,
      null,
    );
    await directory.delete(recursive: true);
  });
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_bridge, (
    call,
  ) async {
    final args = call.arguments as Map?;
    switch (call.method) {
      case 'pickScriptImport':
        return {'uri': 'content://fixture/backup', 'name': _archive};
      case 'copyUriToPath':
        expectSync(args!['uri'], 'content://fixture/backup');
        expectSync(args['maxBytes'], 1024 * 1024);
        if (fixture.gateUpload) await fixture.releaseCopy.future;
        await File(args['path'] as String).writeAsBytes(List.filled(4096, 3));
        return true;
      case 'saveFile':
        expectSync(args!['filename'], _filename);
        fixture.exports.add(await File(args['path'] as String).readAsBytes());
        return true;
      default:
        throw StateError('Unexpected bridge method ${call.method}');
    }
  });
}

class _TemporaryPath extends PathProviderPlatform {
  _TemporaryPath(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

class _Fixture {
  final recovery = PanelBackupRecovery(_panel);
  final posts = <http.Request>[];
  final fileReads = <http.Request>[];
  final jobReads = <http.Request>[];
  final historyReads = <http.Request>[];
  final directoryReads = <http.Request>[];
  final dependencyReads = <http.Request>[];
  final downloadReads = <http.BaseRequest>[];
  final downloads = <StreamController<List<int>>>[];
  final exports = <List<int>>[];
  final uploadBodies = <List<int>>[];
  final releaseCopy = Completer<void>();
  final uploadStarted = Completer<void>();
  final releaseUpload = Completer<void>();
  final releasePreflight = Completer<void>();
  bool failLists = false;
  bool gateUpload = false;
  bool cancelled = false;
  String restoreState = 'restored';
  String preflightStatus = 'ready';
  String? uploadId;
  int jobQueries = 0;
  int deleteQueries = 0;
  int restoreQueries = 0;
  int directoryQueries = 0;
  int dependencyQueries = 0;
  int preflightQueries = 0;

  Future<http.Response> handle(http.Request request) async {
    expectSync(request.headers['cookie'], 'fls_native_session=fixture');
    final path = request.url.path;
    if (request.method == 'POST') {
      expectSync(request.headers['X-CSRF-Token'], 'fixture-csrf');
      posts.add(request);
      if (path.endsWith('/preflights/$_preflightId/cancel')) {
        expectSync(jsonDecode(request.body), isEmpty);
        preflightStatus = 'cancelled';
        return _json({
          'ok': true,
          'preflight': _preflight(_preflightId, status: preflightStatus),
        });
      }
      expectSync(path, '/api/backup/native/jobs/job-original/cancel');
      cancelled = true;
      return _json({'ok': false, 'msg': 'fixture cancel response lost'}, 503);
    }
    expectSync(request.method, 'GET');
    if (path.endsWith('/capabilities')) {
      return _json({
        'ok': true,
        'items': ['data', 'scripts'],
        'formats': ['zip', 'tar.gz'],
        'upload_limit_bytes': 1024 * 1024,
        'extracted_limit_bytes': 2 * 1024 * 1024,
        'entry_limit': 100,
        'preflight_enabled': true,
        'restore_enabled': true,
        'directory_maintenance_enabled': true,
        'directory_finalization_enabled': true,
        'dependency_maintenance_enabled': true,
      });
    }
    if (path.endsWith('/files') || path.endsWith('/jobs')) {
      final isFiles = path.endsWith('/files');
      (isFiles ? fileReads : jobReads).add(request);
      if (failLists) {
        return _json({
          'ok': false,
          'msg': 'fixture backup lists unavailable',
        }, 503);
      }
      return _json({
        'ok': true,
        'items': [isFiles ? _file() : _job(cancelled: cancelled)],
        'page': int.parse(request.url.queryParameters['page']!),
        'pages': 2,
        'total': 26,
      });
    }
    if (path.endsWith('/jobs/job-original')) {
      jobQueries++;
      return _json({'ok': true, 'job': _job(cancelled: cancelled)});
    }
    if (path.endsWith('/restore-maintenance')) {
      return _json({'ok': true, 'maintenance': null});
    }
    if (path.endsWith('/restores')) {
      historyReads.add(request);
      return _json(_offsetPage(request, _restore(restoreState)));
    }
    if (path.endsWith('/preflights/$_preflightId')) {
      preflightQueries++;
      return _json({
        'ok': true,
        'preflight': _preflight(_preflightId, status: preflightStatus),
      });
    }
    if (path.endsWith('/restores/$_restoreId')) {
      restoreQueries++;
      return _json({'ok': true, 'restore': _restore(restoreState)});
    }
    if (path.endsWith('/requests/$_deleteId')) {
      deleteQueries++;
      return _json({
        'ok': true,
        'request': {
          'request_id': _deleteId,
          'kind': 'delete',
          'status': 'unknown',
          'active': false,
          'accepted': null,
          'deleted': null,
          'filename': _filename,
          'version': _version,
        },
      });
    }
    if (path.endsWith('/directory-maintenance')) {
      directoryReads.add(request);
      return _json(_offsetPage(request, _directory()));
    }
    if (path.endsWith('/directory-maintenance/$_restoreId')) {
      directoryQueries++;
      return _json({'ok': true, 'directory': _directory()});
    }
    if (path.endsWith('/dependency-maintenance')) {
      dependencyReads.add(request);
      return _json(_offsetPage(request, _dependency()));
    }
    if (path.endsWith('/dependency-maintenance/$_restoreId/$_preflightId')) {
      dependencyQueries++;
      return _json({'ok': true, 'dependency': _dependency()});
    }
    throw StateError('Unexpected fixture request ${request.method} $path');
  }
}

class _FixtureClient extends http.BaseClient {
  _FixtureClient(this.fixture) {
    ordinary = panelMockClient(fixture.handle);
  }
  final _Fixture fixture;
  late final http.Client ordinary;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/download')) {
      expectSync(request.method, 'GET');
      expectSync(
        Uri.decodeComponent(request.url.path),
        '/api/backup/native/files/$_filename/download',
      );
      expectSync(request.url.queryParameters['version'], _version);
      expectSync(request.headers['cookie'], 'fls_native_session=fixture');
      fixture.downloadReads.add(request);
      final stream = StreamController<List<int>>();
      fixture.downloads.add(stream);
      return http.StreamedResponse(stream.stream, 200, contentLength: 2048);
    }
    if (request.method == 'POST' && request.url.path.endsWith('/preflights')) {
      expectSync(request.headers['cookie'], 'fls_native_session=fixture');
      expectSync(request.headers['X-CSRF-Token'], 'fixture-csrf');
      final bytes = <int>[];
      await for (final chunk in request.finalize()) {
        bytes.addAll(chunk);
        if (!fixture.uploadStarted.isCompleted) {
          fixture.uploadStarted.complete();
          if (fixture.gateUpload) await fixture.releaseUpload.future;
        }
      }
      fixture.uploadBodies.add(bytes);
      final multipart = latin1.decode(bytes);
      final id = RegExp(
        r'name="preflight_id"\r\n\r\n([a-f0-9]{32})',
      ).firstMatch(multipart)!.group(1)!;
      fixture.uploadId = id;
      fixture.posts.add(http.Request('POST', request.url));
      if (fixture.gateUpload) await fixture.releasePreflight.future;
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(jsonEncode({'ok': true, 'preflight': _preflight(id)})),
        ),
        200,
      );
    }
    return ordinary.send(request);
  }

  @override
  void close() {
    ordinary.close();
    for (final download in fixture.downloads) {
      if (!download.isClosed) unawaited(download.close());
    }
  }
}

http.Response _json(Object value, [int status = 200]) =>
    utf8Response(jsonEncode(value), status);

Map<String, dynamic> _file() => {
  'name': _filename,
  'version': _version,
  'size_bytes': 2048,
  'modified_at': '2026-11-29 18:00:00',
};

Map<String, dynamic> _job({required bool cancelled}) => {
  'id': 'job-original',
  'items': ['data', 'scripts'],
  'status': cancelled ? 'cancelled' : 'running',
  'active': !cancelled,
  'cancel_allowed': !cancelled,
  'cancel_requested': cancelled,
  'filename': _filename,
  'size_bytes': 2048,
  'created_at': '2026-11-29 18:00:00',
  'updated_at': '2026-11-29 18:00:01',
  'cleanup_required': false,
};

Map<String, dynamic> _preflight(String id, {String status = 'ready'}) => {
  'preflight_id': id,
  'status': status,
  'active': status == 'checking',
  'cancel_allowed': status == 'checking',
  'filename': _archive,
  'format': 'zip',
  'archive_size_bytes': 4096,
  'archive_sha256': 'b' * 64,
  'items': ['data', 'scripts'],
  'entry_count': 2,
  'expanded_bytes': 8192,
  'dependency_files': ['requirements.txt', 'dependencies.txt'],
  'warnings': [
    'data_restore_may_change_panel_access',
    'contains_native_session_store',
  ],
  'error_code': status == 'cancelled' ? 'preflight_cancelled' : '',
  'expires_at': 1796000000,
};

Map<String, dynamic> _restore(String state) => {
  'request_id': _restoreId,
  'preflight_id': _preflightId,
  'filename': _archive,
  'archive_sha256': 'b' * 64,
  'archive_size_bytes': 4096,
  'restore_items': ['data', 'scripts'],
  'restore_dependencies': true,
  'state': state,
  'phase': state,
  'active': false,
  'committed': state == 'restored',
  'live_state_unchanged': false,
  'restore_outcome_unknown': state == 'unknown',
  'error': '',
  'created_at': 1,
  'updated_at': 2,
  'scheduler': {
    'state': 'pending',
    'required': true,
    'operation_id': '',
    'error': '',
  },
  'dependencies': {
    'state': 'pending',
    'operation_id': '',
    'error': '',
    'output': '',
  },
};

Map<String, dynamic> _offsetPage(
  http.Request request,
  Map<String, dynamic> item,
) {
  final offset = int.tryParse(request.url.queryParameters['offset'] ?? '0')!;
  return {
    'ok': true,
    'items': offset == 0
        ? [
            for (var index = 0; index < 25; index++)
              {
                ...item,
                'request_id': (index + 1).toRadixString(16).padLeft(32, '0'),
              },
          ]
        : [item],
    'total': 26,
    'limit': 25,
    'offset': offset,
    'has_more': offset == 0,
  };
}

Map<String, dynamic> _directory() => {
  'request_id': _restoreId,
  'version': _version,
  'state': 'rolled_back',
  'outcome': 'not_applied',
  'restore_items': ['data'],
  'receipt_state': 'unavailable',
  'active': false,
  'recover_allowed': true,
  'finalize_allowed': true,
  'evidence_retained': true,
};

Map<String, dynamic> _dependency() => {
  'request_id': _restoreId,
  'operation_id': _preflightId,
  'version': _version,
  'state': 'pending',
  'resource_state': 'pending',
  'original_result': 'unknown',
  'receipt_state': 'unavailable',
  'owner_active': false,
  'cleanup_allowed': true,
  'evidence_retained': true,
};
