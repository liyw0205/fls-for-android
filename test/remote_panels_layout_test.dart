import 'package:fls_for_android/features/remote_panels_view.dart';
import 'package:fls_for_android/services/panel_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'script_layout_support.dart';

void main() {
  setUpAll(loadScriptLayoutFonts);
  for (final brightness in Brightness.values) {
    for (final size in [const Size(360, 640), const Size(900, 360)]) {
      final prefix = 'remote-panels-${brightness.name}-${size.width.toInt()}';
      testWidgets('$prefix edit, duplicate address and cancel', (tester) async {
        SharedPreferences.setMockInitialValues({
          'remote_panels_v1':
              '[{"name":"A","url":"https://one.example","isFavorite":true},{"name":"B","url":"https://two.example"}]',
        });
        final key = await mountScriptLayout(
          tester,
          size,
          brightness,
          const Scaffold(body: RemotePanelsView()),
        );
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.byTooltip('面板操作').first);
        await tester.pumpAndSettle();
        await tapScriptControl(tester, find.text('编辑'));
        await tester.pumpAndSettle();
        final name = find.widgetWithText(TextFormField, '名称');
        final address = find.widgetWithText(TextFormField, '面板地址');
        await tester.enterText(name, '新名称');
        await tester.enterText(address, 'https://two.example/');
        tester.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await tester.pumpAndSettle();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.text('此面板地址已保存'), findsOneWidget);
        await revealScriptControl(tester, find.text('此面板地址已保存'));
        await captureScriptLayout(tester, key, '$prefix-duplicate');
        expect((await PanelStore().load()).map((s) => s.name), ['A', 'B']);
        await tester.enterText(address, 'https://one.example/');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        final saved = await PanelStore().load();
        expect(saved.map((s) => s.name), ['新名称', 'B']);
        expect(saved.first.isFavorite, true);
        await captureScriptLayout(tester, key, '$prefix-list');
        await tapScriptControl(tester, find.byTooltip('添加面板'));
        await tester.pumpAndSettle();
        await tester.enterText(name, '未保存');
        await tapScriptControl(tester, find.text('取消'));
        await tester.pumpAndSettle();
        expect((await PanelStore().load()).map((s) => s.name), ['新名称', 'B']);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
