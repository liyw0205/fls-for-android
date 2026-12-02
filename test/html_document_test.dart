import 'package:fls_for_android/services/html_document.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;

void main() {
  test('preserves documentation structure and exact fenced code', () {
    const code = 'printf "a & b"\n```\n  indented <value>\n';
    final result = NativeHtmlDocument.parse('''
<h1 id="install">安装说明</h1><p>A <strong>formatted</strong> paragraph.</p>
<ul><li>First item</li><li>Second item</li></ul>
<blockquote>Keep local configuration.</blockquote>
<table><thead><tr><th>Name</th><th>Value</th></tr></thead>
<tbody><tr><td>Mode</td><td>Full</td></tr></tbody></table>
<pre><code>printf "a &amp; b"\n```\n  indented &lt;value&gt;\n</code></pre>
''');
    expect(result.headingIds, ['install']);
    final rendered = md.markdownToHtml(result.markdown);
    expect(rendered, contains('<h1>安装说明</h1>'));
    expect(rendered, contains('<strong>formatted</strong>'));
    expect(rendered, contains('<li>First item</li>'));
    expect(rendered, contains('<blockquote>'));
    expect(
      md.markdownToHtml(
        result.markdown,
        extensionSet: md.ExtensionSet.gitHubWeb,
      ),
      contains('<td>Full</td>'),
    );
    final nodes = md.Document(encodeHtml: false).parse(result.markdown);
    final pre = nodes.whereType<md.Element>().singleWhere(
      (n) => n.tag == 'pre',
    );
    expect(pre.textContent, '$code\n');
  });

  test('resolves safe links without honoring the untrusted base element', () {
    final result = NativeHtmlDocument.parse(
      '''<base href="https://wrong.example/"><h2 id="步骤">步骤</h2>
<a href="#%E6%AD%A5%E9%AA%A4">Jump</a>
<a href="../guide?q=1&amp;x=2">Relative</a>
<a href="//cdn.example/help">CDN</a>
<a href="javascript:alert(1)">Unsafe script</a>
<a href="http://insecure.example">Unsafe http</a>
<a href="https://user:secret@docs.example">Unsafe credentials</a>
<a href="file:///secret">Unsafe file</a>''',
      sourceUrl: 'https://docs.example/scripts/readme.html',
    );
    expect(result.headingIds, ['步骤']);
    expect(result.markdown, contains('](#%E6%AD%A5%E9%AA%A4)'));
    expect(result.markdown, contains('](https://docs.example/guide?q=1&x=2)'));
    expect(result.markdown, contains('](https://cdn.example/help)'));
    expect(result.markdown, contains('Unsafe script'));
    for (final forbidden in [
      'javascript:',
      'insecure.example',
      'secret',
      'wrong.example',
    ]) {
      expect(result.markdown, isNot(contains(forbidden)));
    }
  });

  test('keeps text while dropping executable, hidden and remote resources', () {
    final result = NativeHtmlDocument.parse('''
<html><head><title>Page chrome</title><style>SECRET STYLE</style></head><body>
<p onclick="alert(1)">Readable &amp; decoded</p><script>SECRET SCRIPT</script>
<iframe src="https://tracking.example">SECRET FRAME</iframe>
<form action="https://tracking.example"><p>SECRET FORM</p></form>
<div hidden>SECRET HIDDEN</div><div aria-hidden="true">SECRET ARIA</div>
<div style="display: none !important">SECRET CSS</div>
<img src="https://tracking.example/a.png" alt="Installation diagram">
<svg><text>SECRET SVG</text></svg></body></html>''');
    expect(result.markdown, contains('Readable & decoded'));
    expect(result.markdown, contains('Installation diagram'));
    for (final forbidden in [
      'SECRET',
      'Page chrome',
      'tracking.example',
      '<script',
      'onclick',
    ]) {
      expect(result.markdown, isNot(contains(forbidden)));
    }
    expect(NativeHtmlDocument.parse('<script>x()</script>').markdown, isEmpty);
    expect(NativeHtmlDocument.parse('').markdown, isEmpty);
    expect(NativeHtmlDocument.parse('<pre></pre>').markdown, isNotNull);
  });

  test('bounds input bytes, DOM node count and nesting', () {
    for (final source in [
      'a' * (1024 * 1024 + 1),
      '文' * (350 * 1024),
      '<p>x</p>' * 5001,
      '${'<div>' * 65}x${'</div>' * 65}',
    ]) {
      expect(() => NativeHtmlDocument.parse(source), throwsFormatException);
    }
  });

  test('separate conversions do not leak content or source URLs', () {
    final first = NativeHtmlDocument.parse(
      '<h2 id="first">First</h2><a href="a">link</a>',
      sourceUrl: 'https://first.example/',
    );
    final second = NativeHtmlDocument.parse(
      '<h2>Second</h2><a href="b">link</a>',
      sourceUrl: 'https://second.example/',
    );
    expect(first.markdown, contains('https://first.example/a'));
    expect(second.headingIds, [null]);
    expect(second.markdown, contains('https://second.example/b'));
    expect(second.markdown, isNot(contains('first.example')));
  });
}
