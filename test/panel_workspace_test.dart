import 'dart:io';
import 'dart:ui' as ui;

import 'package:fls_for_android/features/panel_management_view.dart';
import 'package:fls_for_android/features/panel_workspace.dart';
import 'package:fls_for_android/main.dart';
import 'package:fls_for_android/theme/app_appearance.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fontPath = Platform.environment['FLS_UI_FONT'];
    if (fontPath == null) return;
    final bytes = ByteData.sublistView(await File(fontPath).readAsBytes());
    await (FontLoader('Roboto')..addFont(Future.value(bytes))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(360, 640),
      const Size(900, 360),
      const Size(1280, 720),
    ]) {
      for (final textScale in [1.0, 2.0]) {
        testWidgets(
          'workspace navigation and management fit $size $brightness at ${textScale}x text',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            var destination = PanelDestination.overview;
            SharedPreferences.setMockInitialValues({});
            final appearance = AppAppearance();
            addTearDown(appearance.dispose);
            final captureKey = GlobalKey();
            await tester.pumpWidget(
              RepaintBoundary(
                key: captureKey,
                child: AppAppearanceScope(
                  appearance: appearance,
                  child: MaterialApp(
                    debugShowCheckedModeBanner: false,
                    theme: buildFlsTheme(brightness),
                    home: StatefulBuilder(
                      builder: (context, setState) => MediaQuery(
                        data: MediaQuery.of(
                          context,
                        ).copyWith(textScaler: TextScaler.linear(textScale)),
                        child: PanelWorkspace(
                          panelName: 'Home FLS very long server name',
                          panelUrl: 'https://fls.example:5700/private',
                          connected: true,
                          destination: destination,
                          onDestinationSelected: (value) =>
                              setState(() => destination = value),
                          actions: const [],
                          body: PanelManagementView(onSelected: (_) {}),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            expect(find.text('fls.example:5700'), findsOneWidget);
            expect(find.textContaining('/private'), findsNothing);
            expect(
              find.byType(NavigationBar),
              size.width < 840 ? findsOneWidget : findsNothing,
            );
            if (size.width >= 840) {
              await tester.scrollUntilVisible(
                find.text('管理').hitTestable(),
                120,
                scrollable: find.descendant(
                  of: find.byType(ListView).first,
                  matching: find.byType(Scrollable),
                ),
              );
            }
            await tester.tap(find.text('管理'));
            await tester.pumpAndSettle();
            expect(destination, PanelDestination.manage);
            final scaleLabel = textScale == 1 ? '1x' : '2x';
            await _capture(
              tester,
              captureKey,
              '${brightness.name}-${size.width.toInt()}-$scaleLabel-top',
            );
            await tester.scrollUntilVisible(
              find.text('打开 Web 面板'),
              160,
              scrollable: find.byType(Scrollable).last,
            );
            await tester.pumpAndSettle();
            await _capture(
              tester,
              captureKey,
              '${brightness.name}-${size.width.toInt()}-$scaleLabel-settings',
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  test(
    'appearance persists explicit selection and defaults unknown values to system',
    () async {
      SharedPreferences.setMockInitialValues({
        AppAppearance.preferenceKey: 'unexpected',
      });
      final appearance = AppAppearance();
      addTearDown(appearance.dispose);
      await appearance.load();
      expect(appearance.mode, ThemeMode.system);
      await appearance.select(ThemeMode.dark);
      final restored = AppAppearance();
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.mode, ThemeMode.dark);
    },
  );
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  final directory = Platform.environment['FLS_UI_ARTIFACT_DIR'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(directory).create(recursive: true);
      await File(
        '$directory/$name.png',
      ).writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
