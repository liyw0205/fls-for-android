import 'package:fls_for_android/widgets/native_html_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'panel_test_http.dart';

void main() {
  testWidgets('renders HTML as native content and copies exact code', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      _page(
        const NativeHtmlView(
          data: '''
<h1>Install guide</h1><p>A <strong>formatted</strong> paragraph.</p>
<ul><li>First item</li><li>Second item</li></ul>
<table><tr><th>Name</th><th>Mode</th></tr><tr><td>Runtime</td><td>Full</td></tr></table>
<pre><code>echo &lt;value&gt;\n```</code></pre>
<p><img src="https://tracking.example/image.png" alt="Diagram description"></p>
<script>SECRET SCRIPT</script><iframe>SECRET FRAME</iframe>
''',
        ),
      ),
    );
    await pumpUntilFound(tester, _text('Install guide'));
    expect(_text('A formatted paragraph.'), findsOneWidget);
    expect(_text('First item'), findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    expect(_text('Diagram description'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.textContaining('SECRET'), findsNothing);
    expect(find.textContaining('<h1>'), findsNothing);
    await tester.ensureVisible(find.byTooltip('复制代码'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('复制代码'));
    await tester.pump();
    expect(copied, 'echo <value>\n```');
    expect(find.text('代码已复制'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resolves relative links and scrolls to explicit Unicode IDs', (
    tester,
  ) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      _page(
        NativeHtmlView(
          data:
              '''
<h1>Start</h1><p><a href="../guide">Open guide</a></p>
<p><a href="javascript:alert(1)">Unsafe link</a></p>
<p><a href="#%E5%AE%89%E8%A3%85%E6%AD%A5%E9%AA%A4">Jump to details</a></p>
${'<p>A paragraph above the target section.</p>' * 30}
<h2 id="安装步骤">Details</h2><p>Target content.</p>
''',
          sourceUrl: 'https://docs.example/scripts/readme.html',
          onOpenExternalLink: (uri) async => opened.add(uri),
        ),
      ),
    );
    await pumpUntilFound(tester, _text('Open guide'));
    await tester.tap(_text('Open guide'));
    expect(opened, [Uri.parse('https://docs.example/guide')]);
    await tester.tap(_text('Unsafe link'));
    expect(opened, hasLength(1));
    final before = tester.getTopLeft(_text('Details')).dy;
    await tester.tap(_text('Jump to details'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_text('Details')).dy, lessThan(before));
    expect(find.text('未找到文档章节'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('replaces document content, anchors and relative link source', (
    tester,
  ) async {
    final opened = <Uri>[];
    Widget document(String name, String host) => _page(
      NativeHtmlView(
        data: '<h2 id="$name">$name</h2><p><a href="guide">Guide</a></p>',
        sourceUrl: 'https://$host/',
        onOpenExternalLink: (uri) async => opened.add(uri),
      ),
    );
    await tester.pumpWidget(document('First', 'first.example'));
    await pumpUntilFound(tester, _text('First'));
    await tester.tap(_text('Guide'));
    await tester.pumpWidget(document('Second', 'second.example'));
    await pumpUntilFound(tester, _text('Second'));
    expect(_text('First'), findsNothing);
    await tester.tap(_text('Guide'));
    expect(opened, [
      Uri.parse('https://first.example/guide'),
      Uri.parse('https://second.example/guide'),
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'shows empty and bounded conversion failure states then recovers',
    (tester) async {
      await tester.pumpWidget(
        _page(const NativeHtmlView(data: '<script>x()</script>')),
      );
      await pumpUntilFound(tester, find.text('暂无文档内容'));
      await tester.pumpWidget(
        _page(NativeHtmlView(data: 'x' * (1024 * 1024 + 1))),
      );
      await pumpUntilFound(tester, find.text('文档无法渲染，请重新加载文档'));
      await tester.pumpWidget(
        _page(const NativeHtmlView(data: '<p>Recovered document</p>')),
      );
      await pumpUntilFound(tester, _text('Recovered document'));
      expect(find.text('文档无法渲染，请重新加载文档'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

Widget _page(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

Finder _text(String value) => find.byWidgetPredicate(
  (widget) =>
      widget is SelectableText &&
      (widget.data ?? widget.textSpan?.toPlainText()) == value,
);
