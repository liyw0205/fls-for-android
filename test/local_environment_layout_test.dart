import 'package:fls_for_android/features/local_setup_view.dart';
import 'package:fls_for_android/services/local_install_manager.dart';
import 'package:fls_for_android/services/operation_cancellation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'panel_test_http.dart';
import 'script_layout_support.dart';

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
      final prefix =
          'local-environment-${brightness.name}-${size.width.toInt()}';

      testWidgets('$prefix profiles and controlled mirror selection', (
        tester,
      ) async {
        final manager = _manager();
        final key = await _mount(tester, size, brightness, manager);
        await tapScriptControl(tester, find.text('环境'));
        await tester.pumpAndSettle();
        final profiles = find.byType(SegmentedButton<RuntimeProfile>);
        await revealScriptControl(tester, profiles);
        expect(
          tester.widget<SegmentedButton<RuntimeProfile>>(profiles).selected,
          {RuntimeProfile.python},
        );
        expect(find.textContaining('轻量容器，包含 Python'), findsOneWidget);
        expect(
          find.text('镜像大小：Python 64.0 MB  ·  Full 288.0 MB'),
          findsOneWidget,
        );
        await tapScriptControl(tester, find.text('Full 预装'));
        expect(
          tester.widget<SegmentedButton<RuntimeProfile>>(profiles).selected,
          {RuntimeProfile.all},
        );
        expect(find.textContaining('镜像预装常用 Linux 工具'), findsOneWidget);
        await captureScriptLayout(tester, key, '$prefix-profiles');

        final toggle = find.widgetWithText(SwitchListTile, '使用 GitHub 加速源');
        await tapScriptControl(tester, toggle);
        await tester.pumpAndSettle();
        expect(manager.savedMirror, builtinGithubMirrors.first.prefix);
        expect(find.byType(RadioListTile<String>), findsNWidgets(6));
        await tapScriptControl(tester, find.text('批量测速'));
        await tester.pumpAndSettle();
        expect(manager.measurements, 1);
        final fastest = find.widgetWithText(
          RadioListTile<String>,
          builtinGithubMirrors.last.name,
        );
        await revealScriptControl(tester, fastest, delta: -100);
        expect(
          tester
              .widget<RadioListTile<String>>(
                find.byType(RadioListTile<String>).first,
              )
              .value,
          builtinGithubMirrors.last.prefix,
        );
        expect(
          find.descendant(of: fastest, matching: find.text('42 ms')),
          findsOneWidget,
        );
        expect(find.text('受控超时'), findsOneWidget);
        await captureScriptLayout(tester, key, '$prefix-mirror-results');

        await tapScriptControl(
          tester,
          find.widgetWithText(RadioListTile<String>, '自定义'),
        );
        await tester.pumpAndSettle();
        final custom = find.byType(TextField);
        await tester.enterText(custom, 'https://mirror.example/region/%s');
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pumpAndSettle();
        await focusScriptField(tester, custom);
        await tester.pumpAndSettle();
        expect(manager.savedMirror, 'https://mirror.example/region/%s');
        await captureScriptLayout(tester, key, '$prefix-custom-keyboard');
        FocusManager.instance.primaryFocus?.unfocus();
        tester.testTextInput.hide();
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        await tapScriptControl(tester, toggle);
        await tester.pumpAndSettle();
        expect(manager.savedMirror, isEmpty);
        expect(find.byType(RadioListTile<String>), findsNothing);
        expect(manager.runtimeInstalls, 0);
        expect(manager.panelUpdates, isEmpty);
        expect(manager.panelStarts, 0);
        expect(tester.takeException(), isNull);
      });

      for (final knownTotal in [true, false]) {
        testWidgets(
          '$prefix ${knownTotal ? 'known' : 'unknown'} download and cancellation',
          (tester) async {
            final manager = _manager(knownTotal: knownTotal);
            final key = await _mount(tester, size, brightness, manager);
            await tapScriptControl(tester, find.text('Full 预装'));
            await tapScriptControl(tester, find.text('安装本机 FLS'));
            await pumpUntil(tester, () => manager.cancellation != null);
            expect(manager.requestedProfile, RuntimeProfile.all);
            final label = knownTotal
                ? '8.0 MB / 32.0 MB  25%'
                : '8.0 MB / -- MB';
            await revealScriptControl(tester, find.text(label), delta: -100);
            expect(
              tester
                  .widget<LinearProgressIndicator>(
                    find.byType(LinearProgressIndicator),
                  )
                  .value,
              knownTotal ? 0.25 : isNull,
            );
            if (!knownTotal) expect(find.textContaining('%'), findsNothing);
            await captureScriptLayout(
              tester,
              key,
              '$prefix-${knownTotal ? 'known' : 'unknown'}-download',
            );
            if (knownTotal) {
              manager.emit(
                const DownloadProgress(
                  receivedBytes: 24 * 1048576,
                  totalBytes: 32 * 1048576,
                ),
              );
              await tester.pump();
              await revealScriptControl(
                tester,
                find.text('24.0 MB / 32.0 MB  75%'),
              );
              expect(
                tester
                    .widget<LinearProgressIndicator>(
                      find.byType(LinearProgressIndicator),
                    )
                    .value,
                0.75,
              );
              await captureScriptLayout(tester, key, '$prefix-known-advanced');
            }
            await tapScriptControl(tester, find.text('取消'));
            await pumpUntil(tester, () => manager.cancellation!.isCancelled);
            await tester.pumpAndSettle();
            await revealScriptControl(tester, find.text('安装本机 FLS'));
            expect(find.byType(LinearProgressIndicator), findsNothing);
            expect(manager.runtimeInstalls, 1);
            expect(manager.panelUpdates, isEmpty);
            expect(manager.panelStarts, 0);
            await captureScriptLayout(
              tester,
              key,
              '$prefix-${knownTotal ? 'known' : 'unknown'}-cancelled',
            );
            expect(tester.takeException(), isNull);
          },
        );
      }

      testWidgets('$prefix ten release logs and explicit version selection', (
        tester,
      ) async {
        final manager = _manager(installed: true);
        final key = await _mount(tester, size, brightness, manager);
        await tapScriptControl(tester, find.text('环境'));
        await tester.pumpAndSettle();
        expect(manager.releaseLimits, [10]);
        await tapScriptControl(tester, find.text('版本与更新日志'));
        await tester.pumpAndSettle();
        expect(find.text('FLS 版本与更新日志'), findsOneWidget);
        await captureScriptLayout(tester, key, '$prefix-release-list');
        final oldest = manager.releases.last;
        final target = find.widgetWithText(ExpansionTile, oldest.name);
        final scrollable = find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          target,
          120,
          scrollable: scrollable,
          maxScrolls: 100,
        );
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text(oldest.name));
        await tester.pumpAndSettle();
        final log = find
            .textContaining('第 10 版变更：修正归档结果与任务日志', findRichText: true)
            .first;
        await revealScriptControl(tester, log);
        await captureScriptLayout(tester, key, '$prefix-tenth-release-log');
        final select = find.descendant(
          of: target,
          matching: find.text('切换到此版本'),
        );
        await tapScriptControl(tester, select);
        await pumpUntil(tester, () => manager.panelUpdates.isNotEmpty);
        expect(manager.panelUpdates, [oldest.tagName]);
        expect(manager.runtimeInstalls, 0);
        await revealScriptControl(
          tester,
          find.text('8.0 MB / 32.0 MB  25%'),
          delta: -100,
        );
        await captureScriptLayout(tester, key, '$prefix-version-download');
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect(manager.cancellation!.isCancelled, isTrue);
        expect(manager.panelStarts, 0);
        expect(manager.panelUpdates, [oldest.tagName]);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

_LocalEnvironmentManager _manager({
  bool installed = false,
  bool knownTotal = true,
}) {
  final client = panelMockClient(
    (request) async =>
        throw TestFailure('Unexpected real HTTP path: ${request.url}'),
  );
  addTearDown(client.close);
  return _LocalEnvironmentManager(
    client: client,
    installed: installed,
    knownTotal: knownTotal,
  );
}

Future<GlobalKey> _mount(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  _LocalEnvironmentManager manager,
) async {
  const channel = MethodChannel('top.fls/local_panel');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    channel,
    (call) async => switch (call.method) {
      'status' => {
        'state': 'stopped',
        'autoRestart': false,
        'restartAttempts': 0,
      },
      'notificationsGranted' => true,
      'supportedAbis' => ['arm64-v8a'],
      _ => throw TestFailure('Unexpected native action: ${call.method}'),
    },
  );
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  final key = await mountScriptLayout(
    tester,
    size,
    brightness,
    Scaffold(body: LocalSetupView(manager: manager)),
  );
  await tester.pumpAndSettle();
  return key;
}

class _LocalEnvironmentManager extends LocalInstallManager {
  _LocalEnvironmentManager({
    required http.Client client,
    required this.installed,
    required this.knownTotal,
  }) : super(client: client);

  final bool installed;
  final bool knownTotal;
  String savedMirror = '';
  int measurements = 0;
  int runtimeInstalls = 0;
  int panelStarts = 0;
  RuntimeProfile? requestedProfile;
  OperationCancellation? cancellation;
  void Function(DownloadProgress?)? _onDownloadProgress;
  final panelUpdates = <String>[];
  final releaseLimits = <int>[];
  final releases = List.generate(
    10,
    (index) => PanelRelease(
      tagName: '20261130.${20 - index}',
      name: 'FLS ${20 - index}',
      body:
          '## 更新记录\n\n第 ${index + 1} 版变更：修正归档结果与任务日志，保留配置和脚本目录。\n\n支持跨区域任务状态核对及长日志查看。',
      publishedAt: DateTime.utc(2026, 11, 30 - index),
      revision: '${20 - index}'.padLeft(40, 'a'),
      htmlUrl: Uri.parse(
        'https://github.com/liyw0205/fls/releases/tag/20261130.${20 - index}',
      ),
    ),
  );

  @override
  Future<RuntimeProfile?> installedRuntimeProfile() async =>
      installed ? RuntimeProfile.python : null;
  @override
  Future<bool> hasProject() async => installed;
  @override
  Future<bool> hasRuntime({RuntimeProfile? profile}) async => installed;
  @override
  Future<String?> currentPanelVersion() async =>
      installed ? releases.first.tagName : null;
  @override
  Future<String> loadGithubMirror() async => savedMirror;
  @override
  Future<void> saveGithubMirror(String value) async => savedMirror = value;
  @override
  Future<Map<RuntimeProfile, RuntimeAsset>> fetchRuntimeAssets({
    required List<String> supportedAbis,
    String? githubMirror,
  }) async {
    expect(supportedAbis, ['arm64-v8a']);
    return {
      for (final profile in RuntimeProfile.values)
        profile: RuntimeAsset(
          name: '${profile.id}.tar.gz',
          url: Uri.parse('https://example.invalid/${profile.id}.tar.gz'),
          sha256: '0' * 64,
          size: (profile == RuntimeProfile.python ? 64 : 288) * 1048576,
        ),
    };
  }

  @override
  Future<List<PanelRelease>> fetchPanelReleases({
    String? githubMirror,
    int limit = 10,
  }) async {
    releaseLimits.add(limit);
    return releases.take(limit).toList();
  }

  @override
  Future<List<GithubMirrorTestResult>> testGithubMirrors({
    String? customMirror,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    measurements++;
    return [
      for (final option in builtinGithubMirrors.reversed)
        GithubMirrorTestResult(
          mirror: option.prefix,
          name: option.name,
          latency: option == builtinGithubMirrors.first
              ? null
              : const Duration(milliseconds: 42),
          error: option == builtinGithubMirrors.first ? '受控超时' : null,
        ),
    ];
  }

  void emit(DownloadProgress progress) => _onDownloadProgress!(progress);
  Future<void> _download(
    OperationCancellation operation,
    void Function(DownloadProgress?)? onDownloadProgress,
  ) async {
    cancellation = operation;
    _onDownloadProgress = onDownloadProgress;
    emit(
      DownloadProgress(
        receivedBytes: 8 * 1048576,
        totalBytes: knownTotal ? 32 * 1048576 : null,
      ),
    );
    await operation.whenCancelled;
    operation.throwIfCancelled();
  }

  @override
  Future<void> installRuntime({
    required List<String> supportedAbis,
    required ValueChanged<double> onProgress,
    required OperationCancellation cancellation,
    RuntimeProfile profile = RuntimeProfile.python,
    String? githubMirror,
    void Function(DownloadProgress?)? onDownloadProgress,
  }) async {
    expect(supportedAbis, ['arm64-v8a']);
    runtimeInstalls++;
    requestedProfile = profile;
    await _download(cancellation, onDownloadProgress);
  }

  @override
  Future<void> updatePanel({
    required ValueChanged<double> onProgress,
    required OperationCancellation cancellation,
    String? githubMirror,
    PanelRelease? release,
    void Function(DownloadProgress?)? onDownloadProgress,
  }) async {
    panelUpdates.add(release!.tagName);
    await _download(cancellation, onDownloadProgress);
  }

  @override
  Future<void> startPanel({required OperationCancellation cancellation}) async {
    panelStarts++;
    throw TestFailure('Cancelled fixture must never start the panel');
  }
}
