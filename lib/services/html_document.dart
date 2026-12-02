import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:html2md/html2md.dart' as html2md;

class NativeHtmlDocument {
  const NativeHtmlDocument(this.markdown, this.headingIds);

  final String markdown;
  final List<String?> headingIds;

  factory NativeHtmlDocument.parse(String source, {String sourceUrl = ''}) {
    if (source.length > 1024 * 1024 ||
        utf8.encode(source).length > 1024 * 1024) {
      throw const FormatException('文档超过 1 MiB 限制');
    }
    final body = html.parse(source).body!;
    final pending = <(dom.Node, int)>[(body, 0)];
    final headingIds = <String?>[];
    var count = 0;
    while (pending.isNotEmpty) {
      final (node, depth) = pending.removeLast();
      if (++count > 10000 || depth > 64) {
        throw const FormatException('文档结构过于复杂');
      }
      if (node is dom.Element) {
        final tag = node.localName;
        final style = node.attributes['style'] ?? '';
        if (_excludedTags.contains(tag) ||
            node.attributes.containsKey('hidden') ||
            node.attributes['aria-hidden'] == 'true' ||
            _hiddenStyle.hasMatch(style)) {
          node.remove();
          continue;
        }
        if (tag == 'a') {
          final href = _documentLink(node.attributes['href'], sourceUrl);
          if (href == null) {
            node.attributes.remove('href');
          } else {
            node.attributes['href'] = href;
          }
          node.attributes.remove('title');
        }
        if (tag == 'img') {
          node.replaceWith(dom.Text(node.attributes['alt'] ?? ''));
          continue;
        }
        if (_headingTag.hasMatch(tag ?? '')) {
          headingIds.add(node.attributes['id']);
        }
      }
      for (final child in node.nodes.reversed) {
        pending.add((child, depth + 1));
      }
    }
    // Register once: html2md retains custom rules for the lifetime of an isolate.
    if (!_converterConfigured) {
      html2md.Rule.addRules([
        html2md.Rule(
          'native-document-pre',
          filters: ['pre'],
          replacement: (_, node) {
            final code = node.textContent;
            var length = 3;
            for (final match in RegExp(r'`+').allMatches(code)) {
              if (match.group(0)!.length >= length) {
                length = match.group(0)!.length + 1;
              }
            }
            final fence = '`' * length;
            return '\n\n$fence\n$code\n$fence\n\n';
          },
        ),
      ]);
      _converterConfigured = true;
    }
    final markdown = html2md.convert(
      body,
      styleOptions: {
        'headingStyle': 'atx',
        'codeBlockStyle': 'indented',
        'linkStyle': 'inlined',
      },
    );
    return NativeHtmlDocument(markdown, List.unmodifiable(headingIds));
  }
}

bool _converterConfigured = false;
final _headingTag = RegExp(r'^h[1-6]$');
final _hiddenStyle = RegExp(
  r'(?:^|;)\s*(?:display\s*:\s*none|visibility\s*:\s*hidden)\s*(?:!important\s*)?(?:;|$)',
  caseSensitive: false,
);
const _excludedTags = {
  'script',
  'style',
  'head',
  'iframe',
  'frame',
  'frameset',
  'object',
  'embed',
  'applet',
  'canvas',
  'svg',
  'math',
  'template',
  'noscript',
  'link',
  'meta',
  'base',
  'form',
  'input',
  'button',
  'select',
  'textarea',
};

String? _documentLink(String? href, String sourceUrl) {
  if (href == null || href.trim().isEmpty) return null;
  final value = href.trim();
  if (value.startsWith('#')) return value;
  try {
    final uri = Uri.parse(sourceUrl).resolve(value);
    if (uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri.toString();
  } on FormatException {
    return null;
  }
}
