import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/html_document.dart';
import 'native_markdown_view.dart';

class NativeHtmlView extends StatefulWidget {
  const NativeHtmlView({
    super.key,
    required this.data,
    this.sourceUrl = '',
    this.onOpenExternalLink,
  });

  final String data;
  final String sourceUrl;
  final Future<void> Function(Uri uri)? onOpenExternalLink;

  @override
  State<NativeHtmlView> createState() => _NativeHtmlViewState();
}

class _NativeHtmlViewState extends State<NativeHtmlView> {
  late Future<NativeHtmlDocument> _document;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant NativeHtmlView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data ||
        oldWidget.sourceUrl != widget.sourceUrl) {
      _load();
    }
  }

  void _load() {
    _document = compute(_convertDocument, (widget.data, widget.sourceUrl));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<NativeHtmlDocument>(
    future: _document,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator(minHeight: 2);
      }
      if (snapshot.hasError) {
        return Text(
          '文档无法渲染，请重新加载文档',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        );
      }
      final document = snapshot.requireData;
      if (document.markdown.isEmpty) return const Text('暂无文档内容');
      return NativeMarkdownView(
        data: document.markdown,
        headingIds: document.headingIds,
        onOpenExternalLink: widget.onOpenExternalLink,
      );
    },
  );
}

NativeHtmlDocument _convertDocument((String, String) input) =>
    NativeHtmlDocument.parse(input.$1, sourceUrl: input.$2);
