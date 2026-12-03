import 'dart:io';
import 'dart:ui' as ui;

import 'package:fls_for_android/main.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> loadScriptLayoutFonts() async {
  final path = Platform.environment['FLS_UI_FONT'];
  if (path == null) return;
  await (FontLoader('Roboto')..addFont(
        Future.value(ByteData.sublistView(await File(path).readAsBytes())),
      ))
      .load();
  final mono = Platform.environment['FLS_UI_MONO_FONT'];
  if (mono != null) {
    await (FontLoader('monospace')..addFont(
          Future.value(ByteData.sublistView(await File(mono).readAsBytes())),
        ))
        .load();
  }
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

Future<GlobalKey> mountScriptLayout(
  WidgetTester tester,
  Size size,
  Brightness brightness,
  Widget home,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  final key = GlobalKey();
  final theme = buildFlsTheme(brightness);
  // Widget tests do not provide Android's system font fallback.
  final reviewTheme = Platform.environment['FLS_UI_FONT'] == null
      ? theme
      : theme.copyWith(
          textTheme: theme.textTheme.apply(
            fontFamilyFallback: const ['Roboto'],
          ),
          primaryTextTheme: theme.primaryTextTheme.apply(
            fontFamilyFallback: const ['Roboto'],
          ),
        );
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: reviewTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  return key;
}

Future<void> captureScriptLayout(
  WidgetTester tester,
  GlobalKey key,
  String name,
) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  final directory = Platform.environment['FLS_UI_ARTIFACT_DIR'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImage();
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

Future<void> revealScriptControl(
  WidgetTester tester,
  Finder target, {
  double delta = 100,
}) async {
  if (target.evaluate().isEmpty) {
    final scrollable = find
        .byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        )
        .hitTestable()
        .first;
    await tester.scrollUntilVisible(target, delta, scrollable: scrollable);
  }
  await tester.ensureVisible(target);
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> tapScriptControl(WidgetTester tester, Finder target) async {
  await revealScriptControl(tester, target);
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pump();
}

Future<void> revealScriptDialogTextEnd(
  WidgetTester tester,
  String suffix,
) async {
  final dialog = find.byType(AlertDialog);
  final view = find.descendant(
    of: dialog,
    matching: find.byType(SingleChildScrollView),
  );
  expect(view, findsOneWidget);
  final scrollable = find.descendant(
    of: view,
    matching: find.byType(Scrollable),
  );
  final position = tester.state<ScrollableState>(scrollable).position;
  for (var attempt = 0; position.extentAfter > 1 && attempt < 40; attempt++) {
    await tester.drag(view, const Offset(0, -160));
    await tester.pump(const Duration(milliseconds: 50));
    for (
      var frame = 0;
      position.isScrollingNotifier.value && frame < 40;
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(position.isScrollingNotifier.value, isFalse);
  }
  expect(position.extentAfter, lessThanOrEqualTo(1));
  final content = find.descendant(
    of: view,
    matching: find.textContaining(suffix),
  );
  expect(content, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: content, matching: find.byType(RichText)),
  );
  final text = paragraph.text.toPlainText();
  expect(text.endsWith(suffix), isTrue);
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(
      baseOffset: text.length - suffix.length,
      extentOffset: text.length,
    ),
  );
  expect(boxes, isNotEmpty);
  final viewport = tester.getRect(view).inflate(1);
  for (final box in boxes) {
    final visibleText = box
        .toRect()
        .intersect(Offset.zero & paragraph.size)
        .shift(paragraph.localToGlobal(Offset.zero));
    expect(viewport.contains(visibleText.topLeft), isTrue);
    expect(viewport.contains(visibleText.bottomRight), isTrue);
  }
}

void expectScriptDialogActionsReachable(
  WidgetTester tester,
  List<String> labels,
) {
  for (final label in labels) {
    final action = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(label),
    );
    expect(action.hitTestable(), findsOneWidget);
  }
}

Future<void> focusScriptField(WidgetTester tester, Finder field) async {
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(editable);
  await tester.pump(const Duration(milliseconds: 350));
  final keyboardTop =
      tester.view.physicalSize.height - tester.view.viewInsets.bottom;
  var visible = tester
      .getRect(editable)
      .intersect(
        Rect.fromLTWH(0, 0, tester.view.physicalSize.width, keyboardTop),
      );
  final geometry = <String>[
    'editable=${tester.getRect(editable)}',
    'keyboardTop=$keyboardTop',
  ];
  for (final element
      in find
          .ancestor(of: editable, matching: find.byType(Scrollable))
          .evaluate()) {
    final object = element.findRenderObject();
    if (object is RenderBox) {
      final position = (element as StatefulElement).state as ScrollableState;
      geometry.add(
        'scroll=${object.localToGlobal(Offset.zero) & object.size}, '
        'offset=${position.position.pixels}, '
        'extent=${position.position.maxScrollExtent}',
      );
      visible = visible.intersect(
        object.localToGlobal(Offset.zero) & object.size,
      );
    }
  }
  expect(visible.width, greaterThanOrEqualTo(32), reason: geometry.join('; '));
  expect(visible.height, greaterThanOrEqualTo(32), reason: geometry.join('; '));
  expect(
    tester.hitTestOnBinding(visible.center).path.map((entry) => entry.target),
    contains(tester.renderObject(editable)),
  );
  await tester.tapAt(visible.center);
  await tester.pump(const Duration(milliseconds: 350));
  expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
}

void expectScriptFieldTextVisible(
  WidgetTester tester,
  Finder field,
  String text,
) {
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  final widget = tester.widget<EditableText>(editable);
  final render = tester.state<EditableTextState>(editable).renderEditable;
  expect(widget.controller.text, text);
  final bounds = Offset.zero & render.size;
  final boxes = render.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: text.length),
  );
  expect(boxes, isNotEmpty);
  expect(
    boxes.any((box) => bounds.overlaps(box.toRect())),
    isTrue,
    reason:
        'Text must paint inside $bounds; boxes=$boxes; '
        'scroll=${render.offset.pixels}',
  );
  final caret = render.getLocalRectForCaret(widget.controller.selection.extent);
  expect(
    bounds.inflate(1).contains(caret.center),
    isTrue,
    reason: 'Caret $caret must remain inside $bounds',
  );
}

void expectScriptSingleLineLabel(WidgetTester tester, Finder label) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: label, matching: find.byType(RichText)).first,
  );
  final natural = TextPainter(
    text: paragraph.text,
    textDirection: paragraph.textDirection,
    textScaler: paragraph.textScaler,
  )..layout();
  expect(
    paragraph.size.width + 1,
    greaterThanOrEqualTo(natural.width),
    reason: 'Option must fit without breaking: ${paragraph.text.toPlainText()}',
  );
  natural.dispose();
}

void expectScriptTextUnclipped(WidgetTester tester, Finder text) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText)).first,
  );
  final natural = TextPainter(
    text: paragraph.text,
    textDirection: paragraph.textDirection,
    textAlign: paragraph.textAlign,
    textScaler: paragraph.textScaler,
    strutStyle: paragraph.strutStyle,
    textHeightBehavior: paragraph.textHeightBehavior,
  )..layout(maxWidth: paragraph.size.width);
  expect(
    paragraph.size.height + 1,
    greaterThanOrEqualTo(natural.height),
    reason: 'Full text must remain readable: ${paragraph.text.toPlainText()}',
  );
  natural.dispose();
}

Future<void> expectScriptCjkGlyphs(WidgetTester tester, Finder field) async {
  if (Platform.environment['FLS_UI_FONT'] == null) return;
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  final style = tester
      .widget<EditableText>(editable)
      .style
      .copyWith(fontSize: 24, height: 1, color: Colors.black);
  final glyphs = await tester.runAsync(() async {
    Future<List<int>> render(String character) async {
      final recorder = ui.PictureRecorder();
      final painter = TextPainter(
        text: TextSpan(text: character, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(Canvas(recorder), Offset.zero);
      final picture = recorder.endRecording();
      final image = await picture.toImage(48, 48);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        return data!.buffer.asUint8List().toList();
      } finally {
        image.dispose();
        picture.dispose();
        painter.dispose();
      }
    }

    return (await render('草'), await render('稿'));
  });
  expect(glyphs, isNotNull);
  expect(glyphs!.$1.any((value) => value != 0), isTrue);
  expect(glyphs.$2.any((value) => value != 0), isTrue);
  expect(
    listEquals(glyphs.$1, glyphs.$2),
    isFalse,
    reason:
        'Distinct CJK characters must not render as identical missing glyphs',
  );
}
