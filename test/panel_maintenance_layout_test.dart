import 'dart:convert';

import 'package:fls_for_android/features/panel_control_view.dart';
import 'package:fls_for_android/features/panel_maintenance_view.dart';
import 'package:fls_for_android/features/panel_time_view.dart';
import 'package:fls_for_android/models/panel_time.dart';
import 'package:fls_for_android/services/panel_control_manager.dart';
import 'package:fls_for_android/services/panel_maintenance_manager.dart';
import 'package:fls_for_android/services/panel_time_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_control_test.dart' show controlApi, controlInfo, controlReceipt;
import 'panel_source_jobs_test.dart' show sourceJob;
import 'panel_test_http.dart';
import 'panel_time_test.dart' show timeHistory, timeJob, timeSnapshot;
import 'script_layout_support.dart';

const _panel =
    'https://maintenance.example.invalid/region/production/long-panel-name';
const _subject = '修正任务调度与在线脚本更新记录，并保留完整配置说明以便核对服务端源码';
const _timeWarning = '此操作会保存面板时间并重载任务调度，任务的后续运行时间可能改变。系统时钟不受影响。';
final _sourceOriginal = 'd' * 32;
final _controlOriginal = 'e' * 32;
final _timeOriginal = 'f' * 32;
final _sourcePageId = _id(26);
final _timePageId = _id(126);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScriptLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(360, 640),
      const Size(900, 360),
      const Size(1280, 720),
    ]) {
      final prefix = 'maintenance-${brightness.name}-${size.width.toInt()}';

      testWidgets(
        '$prefix source identity, ten commits and native navigation',
        (tester) async {
          final fixture = _Fixture();
          final key = await _mount(tester, size, brightness, fixture, 'source');
          await _ready(tester);
          await captureScriptLayout(tester, key, '$prefix-source-info');
          await _checkText(tester, find.text('20261128.33 (188)'));
          final current = find.byKey(
            const ValueKey('maintenance-current-source'),
          );
          await _tap(tester, current);
          await _checkSelectable(
            tester,
            _within(current, _selectable('b' * 40)),
          );
          await _checkText(tester, _within(current, _fullText(_subject)));
          await captureScriptLayout(tester, key, '$prefix-source-expanded');
          await _tap(tester, find.text('刷新远程源码'));
          await _modal(tester);
          await _checkSelectable(tester, _dialog(_selectable('b' * 40)));
          await _checkText(
            tester,
            _dialog(find.text('将连接远程仓库读取更新记录，当前源码和运行版本保持不变。')),
          );
          await captureScriptLayout(tester, key, '$prefix-source-refresh');
          await _tap(tester, find.text('取消'));

          final target = find.byKey(
            ValueKey('maintenance-history-${'c' * 40}'),
          );
          await _tap(tester, target);
          await _checkSelectable(
            tester,
            _within(target, _selectable('c' * 40)),
          );
          await _tap(tester, _within(target, find.text('切换到此提交')));
          await _modal(tester);
          await _checkSelectable(tester, _dialog(_selectable('b' * 40)));
          await _checkSelectable(tester, _dialog(_selectable('c' * 40)));
          await _checkText(
            tester,
            _dialog(find.text('源码切换完成后仍需重启面板才能生效。本地修改或文件冲突会阻止切换。')),
          );
          await captureScriptLayout(tester, key, '$prefix-source-switch');
          await _tap(tester, find.text('取消'));
          expect(fixture.info['source']['commits'], hasLength(10));

          for (final entry in ['面板控制', '面板时间']) {
            await _tap(tester, find.text(entry));
            await pumpUntilFound(
              tester,
              entry == '面板控制'
                  ? find.byType(PanelControlView)
                  : find.byType(PanelTimeView),
            );
            await _ready(tester);
            final title = _within(find.byType(AppBar), find.text(entry));
            expectScriptSingleLineLabel(tester, title);
            await captureScriptLayout(
              tester,
              key,
              '$prefix-navigation-${entry == '面板控制' ? 'control' : 'time'}',
            );
            await _tap(tester, find.byType(BackButton));
            await _ready(tester);
          }
          _expectReadOnly(tester, fixture);
        },
      );

      testWidgets('$prefix source history, log and original request keyboard', (
        tester,
      ) async {
        final fixture = _Fixture()..sourcePages = true;
        final key = await _mount(tester, size, brightness, fixture, 'source');
        await _ready(tester);
        await _reveal(tester, find.text('源码维护作业'));
        await captureScriptLayout(tester, key, '$prefix-source-history');
        expectScriptSingleLineLabel(tester, find.text('源码维护作业'));
        await _tap(tester, find.byTooltip('下一页作业'));
        final record = find.byKey(ValueKey('source-job-$_sourcePageId'));
        await pumpUntilFound(tester, record);
        await _ready(tester);
        expect(fixture.sourceOffsets, [0, 25]);
        await _tap(tester, record);
        await _checkSelectable(
          tester,
          _within(record, _selectable(_sourcePageId)),
        );
        await _checkSelectable(
          tester,
          _within(record, _selectable('原提交：${'b' * 40}')),
        );
        await _checkText(
          tester,
          _within(record, find.text('源码已切换，当前运行版本需重启面板后生效')),
        );
        await _tap(tester, _within(record, find.byTooltip('读取作业日志')));
        await pumpUntil(tester, () => fixture.logIds.isNotEmpty);
        await _ready(tester);
        expect(fixture.logIds, [_sourcePageId]);
        await captureScriptLayout(tester, key, '$prefix-source-log');
        await _original(
          tester,
          key,
          size,
          '$prefix-source-original-keyboard',
          '查询原请求',
          _sourceOriginal,
        );
        final unknown = find.byKey(ValueKey('source-job-$_sourceOriginal'));
        await pumpUntilFound(tester, unknown);
        await _ready(tester);
        await _tap(tester, unknown);
        await _checkSelectable(
          tester,
          _within(unknown, _selectable(_sourceOriginal)),
        );
        await _checkText(tester, _within(unknown, find.text('原作业结果未知')));
        await captureScriptLayout(tester, key, '$prefix-source-unknown');
        expect(fixture.sourceQueries, [_sourceOriginal]);
        _expectReadOnly(tester, fixture);
      });

      testWidgets(
        '$prefix control confirmations retain full target and impact',
        (tester) async {
          final fixture = _Fixture();
          final key = await _mount(
            tester,
            size,
            brightness,
            fixture,
            'control',
          );
          await _ready(tester);
          await _checkSelectable(tester, _selectable(_panel));
          await captureScriptLayout(tester, key, '$prefix-control-info');
          for (final restart in [true, false]) {
            await _tap(tester, find.text(restart ? '重启面板' : '停止面板'));
            await _modal(tester);
            for (final value in [_panel, 'c' * 32, 'b' * 32]) {
              await _checkSelectable(tester, _dialog(_selectable(value)));
            }
            await _checkText(
              tester,
              _dialog(
                find.text(
                  restart
                      ? '将结束当前面板进程并尝试重新启动，连接会暂时中断。运行中的任务可能受到影响。'
                      : '将结束当前面板进程，连接会中断。运行中的任务可能受到影响，需要在主机上重新启动面板。',
                ),
              ),
            );
            expect(
              find.text(restart ? '确认重启' : '确认停止').hitTestable(),
              findsOneWidget,
            );
            await captureScriptLayout(
              tester,
              key,
              '$prefix-control-${restart ? 'restart' : 'stop'}',
            );
            await _tap(tester, find.text('取消'));
          }
          _expectReadOnly(tester, fixture);
        },
      );

      testWidgets(
        '$prefix unknown stop restores original identity by GET only',
        (tester) async {
          final fixture = _Fixture();
          final key = await _mount(
            tester,
            size,
            brightness,
            fixture,
            'control',
          );
          await _ready(tester);
          await _original(
            tester,
            key,
            size,
            '$prefix-control-original-keyboard',
            '查询原控制请求',
            _controlOriginal,
          );
          final record = find.byKey(ValueKey('control-$_controlOriginal'));
          await pumpUntil(tester, () => fixture.controlQueries.isNotEmpty);
          await _ready(tester);
          await _tap(tester, record);
          for (final value in [_controlOriginal, 'c' * 32, 'b' * 32]) {
            await _checkSelectable(tester, _within(record, _selectable(value)));
          }
          await _checkText(tester, find.text('断开连接不代表面板已停止'));
          await captureScriptLayout(tester, key, '$prefix-control-unknown');
          await _tap(tester, find.byTooltip('核对此控制请求'));
          await pumpUntil(tester, () => fixture.controlQueries.length == 2);
          await _ready(tester);
          expect(fixture.controlQueries, [_controlOriginal, _controlOriginal]);
          _expectReadOnly(tester, fixture);
        },
      );

      testWidgets('$prefix Beijing mode and schedule impact cancel', (
        tester,
      ) async {
        final fixture = _Fixture();
        final key = await _mount(tester, size, brightness, fixture, 'time');
        await _ready(tester);
        await _checkText(tester, find.text('系统 UTC'));
        await _checkText(tester, find.text('UTC+0 · 校准偏移 60 秒'));
        await _reveal(tester, find.byKey(const ValueKey('time-mode')));
        await captureScriptLayout(tester, key, '$prefix-time-info');
        await _timeConfirm(
          tester,
          key,
          '$prefix-time-beijing',
          '北京时间',
          '使用网络时间校准面板，并将时区设为 UTC+8。',
        );
        _expectReadOnly(tester, fixture);
      });

      testWidgets('$prefix UTC mode shows full zero and negative zones', (
        tester,
      ) async {
        final fixture = _Fixture();
        final key = await _mount(tester, size, brightness, fixture, 'time');
        await _ready(tester);
        await _mode(tester, key, '$prefix-time-mode-menu', 'utc_offset');
        for (final offset in [0, -12]) {
          final label = 'UTC${offset < 0 ? '' : '+'}$offset';
          await _select(
            tester,
            find.byKey(const ValueKey('time-offset')),
            label,
          );
          await _timeConfirm(
            tester,
            key,
            '$prefix-time-zone-${offset == 0 ? 'zero' : 'negative'}',
            'UTC 偏移',
            '使用网络时间校准面板，并将时区设为 $label。',
          );
        }
        _expectReadOnly(tester, fixture);
      });

      testWidgets('$prefix calendar labels remain complete at large text', (
        tester,
      ) async {
        final fixture = _Fixture();
        final key = await _mount(tester, size, brightness, fixture, 'time');
        await _ready(tester);
        await _mode(tester, key, '$prefix-time-calendar-menu', 'custom');
        await _tap(tester, find.byTooltip('选择日期'));
        await tester.pumpAndSettle();
        final dialog = find.byType(DatePickerDialog);
        final picker = tester.widget<DatePickerDialog>(dialog);
        final initial = picker.initialDate!;
        final localizations = MaterialLocalizations.of(tester.element(dialog));
        await captureScriptLayout(tester, key, '$prefix-time-calendar-labels');
        final clipped = <String>[];
        for (final label in [
          for (
            var day = 10;
            day <= DateTime(initial.year, initial.month + 1, 0).day;
            day++
          )
            localizations.formatDecimal(day),
          picker.calendarDelegate.formatMonthYear(initial, localizations),
          picker.calendarDelegate.formatMediumDate(initial, localizations),
        ]) {
          final text = _within(dialog, find.text(label)).hitTestable();
          expect(text, findsOneWidget, reason: label);
          final paragraph = tester.renderObject<RenderParagraph>(
            _within(text, find.byType(RichText)).first,
          );
          final natural =
              TextPainter(
                text: paragraph.text,
                textDirection: paragraph.textDirection,
                textScaler: paragraph.textScaler,
              )..layout(
                maxWidth:
                    label ==
                        picker.calendarDelegate.formatMediumDate(
                          initial,
                          localizations,
                        )
                    ? paragraph.size.width
                    : double.infinity,
              );
          if (paragraph.size.width + 1 < natural.width ||
              paragraph.size.height + 1 < natural.height ||
              paragraph.didExceedMaxLines) {
            clipped.add('$label: ${paragraph.size}, needs ${natural.size}');
          }
          natural.dispose();
        }
        expect(
          clipped,
          isEmpty,
          reason: 'Calendar labels must remain complete',
        );
        await _tap(
          tester,
          _within(find.byType(CalendarDatePicker), find.text('19')),
        );
        await tester.pumpAndSettle();
        await _tap(tester, find.text(localizations.okButtonLabel));
        await _tap(tester, find.text('应用时间设置'));
        await _modal(tester);
        final selectedDate = DateTime(
          initial.year,
          initial.month,
          19,
        ).toIso8601String().substring(0, 10);
        expect(
          _dialog(find.textContaining('将面板时间设为 $selectedDate ')),
          findsOneWidget,
        );
        await _tap(tester, find.text('取消'));
        _expectReadOnly(tester, fixture);
      });

      testWidgets(
        '$prefix custom date, time input, seconds and target cancel',
        (tester) async {
          final fixture = _Fixture();
          final key = await _mount(tester, size, brightness, fixture, 'time');
          await _ready(tester);
          await _mode(tester, key, '$prefix-time-custom-menu', 'custom');
          await _tap(tester, find.byTooltip('选择日期'));
          await tester.pumpAndSettle();
          var localizations = MaterialLocalizations.of(
            tester.element(find.byType(DatePickerDialog)),
          );
          await captureScriptLayout(tester, key, '$prefix-time-date-calendar');
          await _tap(tester, find.text(localizations.cancelButtonLabel));
          await _tap(tester, find.byTooltip('选择日期'));
          await tester.pumpAndSettle();
          await _tap(
            tester,
            find.byTooltip(localizations.inputDateModeButtonLabel),
          );
          final date = _within(
            find.byType(DatePickerDialog),
            find.byType(TextFormField),
          );
          _keyboard(tester, size);
          await tester.pumpAndSettle();
          await focusScriptField(tester, date);
          await tester.enterText(date, '11/29/2026');
          await tester.pump();
          expectScriptFieldTextVisible(tester, date, '11/29/2026');
          await captureScriptLayout(tester, key, '$prefix-time-date-input');
          await _tap(tester, find.text(localizations.okButtonLabel));
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();

          await _tap(tester, find.byTooltip('选择时间'));
          await tester.pumpAndSettle();
          localizations = MaterialLocalizations.of(
            tester.element(find.byType(TimePickerDialog)),
          );
          await captureScriptLayout(tester, key, '$prefix-time-clock');
          await _tap(tester, find.text(localizations.cancelButtonLabel));
          await _tap(tester, find.byTooltip('选择时间'));
          await tester.pumpAndSettle();
          final initial = tester
              .widget<TimePickerDialog>(find.byType(TimePickerDialog))
              .initialTime;
          await _tap(
            tester,
            find.byTooltip(localizations.inputTimeModeButtonLabel),
          );
          final fields = _within(
            find.byType(TimePickerDialog),
            find.byType(TextFormField),
          );
          expect(fields, findsNWidgets(2));
          _keyboard(tester, size);
          await tester.pumpAndSettle();
          await captureScriptLayout(
            tester,
            key,
            '$prefix-time-clock-before-input',
          );
          await _focusTimeField(tester, fields.at(0));
          await tester.enterText(fields.at(0), '9');
          await tester.pump();
          await captureScriptLayout(tester, key, '$prefix-time-clock-hour');
          await _focusTimeField(tester, fields.at(1));
          await tester.enterText(fields.at(1), '45');
          await tester.pump();
          expectScriptFieldTextVisible(tester, fields.at(1), '45');
          await captureScriptLayout(tester, key, '$prefix-time-clock-input');
          await _tap(tester, find.text(localizations.okButtonLabel));
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          final seconds = find.byWidgetPredicate(
            (widget) =>
                widget is DropdownButtonFormField<int> &&
                widget.decoration.labelText == '秒',
          );
          await _select(tester, seconds, '37');
          await _tap(tester, find.text('应用时间设置'));
          await _modal(tester);
          final hour = (initial.period == DayPeriod.pm ? 21 : 9)
              .toString()
              .padLeft(2, '0');
          await _checkText(
            tester,
            _dialog(find.text('将面板时间设为 2026-11-29 $hour:45:37（UTC+8）。')),
          );
          await _checkSelectable(tester, _dialog(_selectable(_panel)));
          await _checkText(tester, _dialog(find.text(_timeWarning)));
          await captureScriptLayout(tester, key, '$prefix-time-custom-confirm');
          await _tap(tester, find.text('取消'));
          _expectReadOnly(tester, fixture);
        },
      );

      testWidgets('$prefix reset preserves timezone and clears only offset', (
        tester,
      ) async {
        final fixture = _Fixture()..timezone = -12;
        final key = await _mount(tester, size, brightness, fixture, 'time');
        await _ready(tester);
        await _checkText(tester, find.text('UTC-12 · 校准偏移 60 秒'));
        await _mode(tester, key, '$prefix-time-reset-menu', 'reset');
        await _timeConfirm(
          tester,
          key,
          '$prefix-time-reset',
          '重置校准',
          '清除面板时间校准偏移，保留当前时区。',
        );
        _expectReadOnly(tester, fixture);
      });

      testWidgets(
        '$prefix time history, independent apply and original query',
        (tester) async {
          final fixture = _Fixture()..timePages = true;
          final key = await _mount(tester, size, brightness, fixture, 'time');
          await _ready(tester);
          await _tap(tester, find.byTooltip('下一页'));
          await pumpUntil(tester, () => fixture.timeOffsets.contains(25));
          await _ready(tester);
          expect(fixture.timeOffsets, [0, 25]);
          await _checkSelectable(tester, _selectable(_timePageId));
          await _checkText(tester, find.text('配置保存：已确认'));
          await _checkText(tester, find.text('调度应用：失败'));
          await captureScriptLayout(tester, key, '$prefix-time-history-failed');
          await _tap(tester, find.text('重新应用已保存调度'));
          await _modal(tester);
          await _checkSelectable(tester, _dialog(_selectable(_panel)));
          await _checkText(
            tester,
            _dialog(find.text('此操作会重载任务调度，不重新保存或校准时间。')),
          );
          await captureScriptLayout(tester, key, '$prefix-time-apply-confirm');
          await _tap(tester, find.text('取消'));
          await _original(
            tester,
            key,
            size,
            '$prefix-time-original-keyboard',
            '查询原时间请求',
            _timeOriginal,
          );
          await pumpUntil(tester, () => fixture.timeQueries.isNotEmpty);
          await _ready(tester);
          await _checkSelectable(tester, _selectable(_timeOriginal));
          await _checkText(tester, find.text('配置保存：结果未知'));
          await _checkText(tester, find.text('调度应用：尚未开始'));
          await captureScriptLayout(
            tester,
            key,
            '$prefix-time-original-unknown',
          );
          expect(fixture.timeQueries, [_timeOriginal]);
          _expectReadOnly(tester, fixture);
        },
      );
    }
  }

  testWidgets('time picker closes when the owning page is replaced', (
    tester,
  ) async {
    final fixture = _Fixture();
    await _mount(
      tester,
      const Size(320, 640),
      Brightness.light,
      fixture,
      'time',
    );
    await _ready(tester);
    await _select(
      tester,
      find.byKey(const ValueKey('time-mode')),
      timeModeLabel('custom'),
    );
    await _tap(tester, find.byTooltip('选择时间'));
    await tester.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    _expectReadOnly(tester, fixture);
  });
}

String _id(int value) => value.toRadixString(16).padLeft(32, '0');
Finder _within(Finder parent, Finder target) =>
    find.descendant(of: parent, matching: target);
Finder _dialog(Finder target) => _within(find.byType(AlertDialog), target);
Finder _selectable(String value) => find.byWidgetPredicate(
  (widget) => widget is SelectableText && widget.data == value,
);
Finder _fullText(String value) => find.byWidgetPredicate(
  (widget) => widget is Text && widget.data == value && widget.maxLines == null,
);

Future<GlobalKey> _mount(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  _Fixture fixture,
  String page,
) async {
  final api = controlApi(fixture.respond, url: _panel);
  addTearDown(api.close);
  return mountScriptLayout(tester, size, brightness, switch (page) {
    'source' => PanelMaintenanceView(
      manager: PanelMaintenanceManager(api),
      onUnauthorized: (_) async => fail('Unexpected fixture authorization'),
    ),
    'control' => PanelControlView(
      manager: PanelControlManager(api),
      onUnauthorized: (_) async => fail('Unexpected fixture authorization'),
    ),
    _ => PanelTimeView(
      manager: PanelTimeManager(api),
      onUnauthorized: (_) async => fail('Unexpected fixture authorization'),
    ),
  });
}

Future<void> _ready(WidgetTester tester) async {
  await pumpUntil(tester, () {
    final refresh = find.byWidgetPredicate(
      (widget) =>
          widget is IconButton &&
          const {'重新读取服务端信息', '重新读取面板信息', '重新读取面板时间'}.contains(widget.tooltip),
    );
    return refresh.evaluate().length == 1 &&
        tester.widget<IconButton>(refresh).onPressed != null;
  });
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
    final scoped = _dialog(target);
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
  final list = find.byType(ListView).hitTestable();
  expect(list, findsOneWidget);
  final scoped = _within(list, target);
  final scrollable = _within(list, find.byType(Scrollable)).first;
  if (scoped.evaluate().isEmpty) {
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

Future<void> _checkText(WidgetTester tester, Finder target) async {
  final visible = await _reveal(tester, target);
  expect(visible, findsOneWidget);
  expectScriptTextUnclipped(tester, visible);
}

Future<void> _checkSelectable(WidgetTester tester, Finder target) async {
  final visible = await _reveal(tester, target);
  expect(visible, findsOneWidget);
  final editable = _within(visible, find.byType(EditableText));
  final render = tester.state<EditableTextState>(editable).renderEditable;
  final value = tester.widget<SelectableText>(visible).data!;
  final boxes = render.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: value.length),
  );
  expect(boxes, isNotEmpty);
  final bounds = (Offset.zero & render.size).inflate(1);
  for (final box in boxes) {
    expect(
      bounds.contains(box.toRect().center),
      isTrue,
      reason: 'Full target $value must remain readable',
    );
  }
}

void _keyboard(WidgetTester tester, Size size) {
  tester.view.viewInsets = FakeViewPadding(
    bottom: size.height <= 360 ? 140 : 240,
  );
}

Future<void> _original(
  WidgetTester tester,
  GlobalKey key,
  Size size,
  String image,
  String tooltip,
  String id,
) async {
  await _tap(tester, find.byTooltip(tooltip));
  await _modal(tester);
  _keyboard(tester, size);
  await tester.pumpAndSettle();
  final field = _dialog(find.byType(TextField));
  await focusScriptField(tester, field);
  await tester.enterText(field, 'invalid');
  await tester.pump();
  expect(
    tester
        .widget<TextButton>(_dialog(find.widgetWithText(TextButton, '查询')))
        .onPressed,
    isNull,
  );
  await tester.enterText(field, id);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await captureScriptLayout(tester, key, image);
  expectScriptFieldTextVisible(tester, field, id);
  await _tap(tester, _dialog(find.text('查询')));
  tester.view.resetViewInsets();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _focusTimeField(WidgetTester tester, Finder field) async {
  final editable = _within(field, find.byType(EditableText));
  if (field.hitTestable().evaluate().isEmpty) {
    await Scrollable.ensureVisible(tester.element(field), alignment: 0.5);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }
  final geometry = <String>['field=${tester.getRect(field)}'];
  for (final element
      in find
          .ancestor(of: field, matching: find.byType(Scrollable))
          .evaluate()) {
    final state = (element as StatefulElement).state as ScrollableState;
    final render = element.findRenderObject()! as RenderBox;
    geometry.add(
      '${state.position.axis}: ${render.localToGlobal(Offset.zero) & render.size}, '
      'offset=${state.position.pixels}, max=${state.position.maxScrollExtent}',
    );
  }
  expect(field.hitTestable(), findsOneWidget, reason: geometry.join('\n'));
  await tester.tap(field.hitTestable());
  await tester.pump();
  expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
}

Future<void> _select(WidgetTester tester, Finder dropdown, String label) async {
  await _tap(tester, dropdown);
  await _tap(tester, find.text(label).hitTestable());
}

Future<void> _mode(
  WidgetTester tester,
  GlobalKey key,
  String image,
  String mode,
) async {
  await _tap(tester, find.byKey(const ValueKey('time-mode')));
  await captureScriptLayout(tester, key, image);
  final item = find.text(timeModeLabel(mode)).hitTestable();
  expectScriptSingleLineLabel(tester, item);
  await _tap(tester, item);
  final selected = _within(
    find.byKey(const ValueKey('time-mode')),
    find.text(timeModeLabel(mode)),
  );
  expectScriptSingleLineLabel(tester, selected);
}

Future<void> _timeConfirm(
  WidgetTester tester,
  GlobalKey key,
  String image,
  String mode,
  String description,
) async {
  await _tap(tester, find.text('应用时间设置'));
  await _modal(tester);
  await _checkText(tester, _dialog(find.text('$mode？')));
  await _checkSelectable(tester, _dialog(_selectable(_panel)));
  await _checkText(tester, _dialog(find.text(description)));
  await _checkText(tester, _dialog(find.text(_timeWarning)));
  await captureScriptLayout(tester, key, image);
  expect(find.text('确认应用').hitTestable(), findsOneWidget);
  await _tap(tester, find.text('取消'));
}

void _expectReadOnly(WidgetTester tester, _Fixture fixture) {
  expect(fixture.posts, isEmpty);
  expect(tester.takeException(), isNull);
}

class _Fixture {
  bool sourcePages = false, timePages = false;
  int timezone = 0;
  final posts = <http.Request>[];
  final sourceOffsets = <int>[];
  final timeOffsets = <int>[];
  final sourceQueries = <String>[];
  final controlQueries = <String>[];
  final timeQueries = <String>[];
  final logIds = <String>[];

  Map<String, dynamic> get info {
    final value = controlInfo();
    value['capabilities']['source_refresh'] = true;
    value['capabilities']['source_update'] = true;
    value['capabilities']['virtual_time'] = true;
    value['source']['current']['subject'] = _subject;
    value['source']['commits'] = [
      for (final sha in [
        'b' * 40,
        'c' * 40,
        for (var i = 0; i < 8; i++) i.toRadixString(16) * 40,
      ])
        {'sha': sha, 'date': '2026-11-28T11:00:00+00:00', 'subject': _subject},
    ];
    return value;
  }

  Future<http.Response> respond(http.Request request) async {
    expectSync(request.headers['cookie'], 'fls_native_session=control');
    expectSync(
      request.url.path,
      startsWith('/region/production/long-panel-name/api/about/native/'),
    );
    if (request.method != 'GET') {
      posts.add(request);
      expectSync(request.headers['x-csrf-token'], 'control-csrf');
      throw StateError('A canceled fixture operation must not write');
    }
    final path = request.url.path;
    if (path.endsWith('/info')) return _response(info);
    if (path.endsWith('/time')) {
      return _response(
        timeSnapshot(revision: timePages ? 'b' : 'a', offset: timezone),
      );
    }
    if (path.endsWith('/source-jobs') || path.endsWith('/time-requests')) {
      expectSync(
        request.url.queryParameters.keys,
        unorderedEquals(['limit', 'offset']),
      );
      expectSync(request.url.queryParameters['limit'], '25');
      final offset = int.parse(request.url.queryParameters['offset']!);
      expectSync(offset, anyOf(0, 25));
      if (path.endsWith('/source-jobs')) {
        sourceOffsets.add(offset);
        final items = sourcePages
            ? [
                for (var i = offset; i < (offset == 0 ? 25 : 26); i++)
                  sourceJob(id: _id(i + 1), action: 'update'),
              ]
            : <Map<String, dynamic>>[];
        return _response({
          'ok': true,
          'items': items,
          'total': sourcePages ? 26 : 0,
          'limit': 25,
          'offset': offset,
          'has_more': sourcePages && offset == 0,
        });
      }
      timeOffsets.add(offset);
      return _response(
        timeHistory(
          items: timePages
              ? [
                  for (var i = offset; i < (offset == 0 ? 25 : 26); i++)
                    timeJob(
                      _id(i + 101),
                      apply: i == 25 ? 'failed' : 'succeeded',
                    )['job'],
                ]
              : [],
          total: timePages ? 26 : 0,
          offset: offset,
        ),
      );
    }
    if (path.contains('/source-jobs/')) {
      if (path.endsWith('/log')) {
        final id =
            request.url.pathSegments[request.url.pathSegments.length - 2];
        logIds.add(id);
        return _response({
          'ok': true,
          'request_id': id,
          'status': 'succeeded',
          'events': sourceJob(id: id, action: 'update')['events'],
        });
      }
      final id = request.url.pathSegments.last;
      sourceQueries.add(id);
      return _response({
        'ok': true,
        'job': sourceJob(id: id, status: 'unknown'),
      });
    }
    if (path.contains('/control-requests/')) {
      final id = request.url.pathSegments.last;
      controlQueries.add(id);
      return _response(
        controlReceipt(
          id,
          action: 'stop',
          phase: 'owner_released',
          status: 'unknown',
        ),
      );
    }
    if (path.contains('/time-requests/')) {
      final id = request.url.pathSegments.last;
      timeQueries.add(id);
      return _response(
        timeJob(
          id,
          phase: 'saving',
          status: 'unknown',
          saved: null,
          apply: 'not_started',
        ),
      );
    }
    throw StateError(
      'Unexpected fixture route ${request.method} ${request.url}',
    );
  }
}

http.Response _response(Object value) => utf8Response(jsonEncode(value), 200);
