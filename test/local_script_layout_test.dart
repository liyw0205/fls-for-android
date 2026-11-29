import 'package:fls_for_android/features/online_scripts_view.dart';
import 'package:fls_for_android/services/local_install_manager.dart';
import 'package:fls_for_android/services/online_scripts_manager.dart';
import 'package:fls_for_android/services/operation_cancellation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
      testWidgets(
        'local scripts ${brightness.name} ${size.width.toInt()} cancel unknown-length install',
        (tester) async {
          final manager = _CancellationManager();
          addTearDown(manager.close);
          final busy = <bool>[];
          final key = await mountScriptLayout(
            tester,
            size,
            brightness,
            Scaffold(
              appBar: AppBar(title: const Text('本机脚本')),
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: OnlineScriptsView(
                  manager: manager,
                  runtimeAvailable: true,
                  installManager: LocalInstallManager(),
                  onOpenEnvironment: () => fail('Runtime is already available'),
                  onBusyChanged: busy.add,
                ),
              ),
            ),
          );
          await pumpUntilFound(tester, find.text(_CancellationManager.name));
          await tapScriptControl(tester, find.text(_CancellationManager.name));
          await pumpUntilFound(tester, find.text('安装脚本'));
          await tapScriptControl(tester, find.text('安装脚本'));
          await tester.pump(const Duration(milliseconds: 350));
          await tapScriptControl(tester, find.text('确认安装'));
          await pumpUntil(tester, () => manager.cancellation != null);
          await revealScriptControl(
            tester,
            find.byType(LinearProgressIndicator),
          );
          expect(
            tester
                .widget<LinearProgressIndicator>(
                  find.byType(LinearProgressIndicator).last,
                )
                .value,
            isNull,
          );
          expect(find.textContaining('%'), findsNothing);
          expect(busy, [true]);
          await revealScriptControl(tester, find.text('0.5 MB / -- MB'));
          await captureScriptLayout(
            tester,
            key,
            'local-script-${brightness.name}-${size.width.toInt()}-install',
          );
          await tapScriptControl(tester, find.text('取消'));
          await pumpUntil(tester, () => busy.length == 2 && !busy.last);
          expect(manager.cancellation!.isCancelled, isTrue);
          expect(manager.calls, 1);
          expect(busy, [true, false]);
          await revealScriptControl(tester, find.text('安装脚本'), delta: -100);
          expect(find.text('安装脚本'), findsOneWidget);
          expect(find.text('脚本已安装或更新'), findsNothing);
          await revealScriptControl(tester, find.text('已取消'), delta: -100);
          await captureScriptLayout(
            tester,
            key,
            'local-script-${brightness.name}-${size.width.toInt()}-cancelled',
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

class _CancellationManager extends OnlineScriptsManager {
  static const name = '每日跨区域同步与归档结果核对脚本';
  final _script = OnlineScript(
    id: 'archive-verification',
    name: name,
    type: 'raw',
    link: Uri.parse('https://example.invalid/archive.py'),
    linkName: 'archive.py',
    installCommand: '',
  );
  OperationCancellation? cancellation;
  int calls = 0;

  OnlineScriptsCatalogSnapshot get _snapshot => OnlineScriptsCatalogSnapshot(
    scripts: [_script],
    lastCheckedAt: DateTime.utc(2026, 11, 29),
    lastSyncedAt: DateTime.utc(2026, 11, 29),
    fromCache: false,
  );

  @override
  Future<OnlineScriptsCatalogSnapshot?> readCachedCatalog() async => _snapshot;

  @override
  Future<OnlineScriptsCatalogSnapshot> fetchCatalogSnapshot() async =>
      _snapshot;

  @override
  Future<String> fetchDocument(OnlineScript script) async =>
      '# 归档核对\n\n每日归档结果。';

  @override
  Future<bool> hasInstallTarget(
    OnlineScript script,
    LocalInstallManager installManager,
  ) async => false;

  @override
  Future<void> installOrUpdateNative({
    required OnlineScript script,
    required LocalInstallManager installManager,
    required bool overwriteExisting,
    required OperationCancellation cancellation,
    required OnlineScriptsStatusCallback onStatus,
    OnlineScriptsLogCallback? onLog,
    OnlineScriptsProgressCallback? onProgress,
  }) async {
    expect(script.id, _script.id);
    expect(overwriteExisting, isFalse);
    calls++;
    this.cancellation = cancellation;
    onStatus('下载脚本');
    onProgress?.call(524288, null);
    onLog?.call('download started');
    await cancellation.whenCancelled;
    cancellation.throwIfCancelled();
  }
}
