import 'package:flutter/material.dart';

import '../models/panel_script_debug_receipt.dart';

class PanelScriptDebugOriginal extends StatelessWidget {
  const PanelScriptDebugOriginal({
    super.key,
    required this.receipt,
    this.onOpenCurrent,
  });
  final PanelScriptDebugReceipt receipt;
  final VoidCallback? onOpenCurrent;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(receipt.actionLabel, style: Theme.of(context).textTheme.titleSmall),
      Text(receipt.resultLabel),
      Text(receipt.explanation),
      SelectableText(
        '调试作业：${receipt.debugId}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      TextButton.icon(
        onPressed: onOpenCurrent,
        icon: const Icon(Icons.open_in_new),
        label: const Text('打开当前调试作业'),
      ),
    ],
  );
}
