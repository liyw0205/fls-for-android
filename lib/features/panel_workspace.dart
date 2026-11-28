import 'package:flutter/material.dart';

enum PanelDestination {
  overview('概览', Icons.dashboard_outlined, Icons.dashboard),
  tasks('任务', Icons.checklist_outlined, Icons.checklist),
  scripts('脚本', Icons.terminal_outlined, Icons.terminal),
  records('记录', Icons.receipt_long_outlined, Icons.receipt_long),
  manage('管理', Icons.tune_outlined, Icons.tune);

  const PanelDestination(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class PanelWorkspace extends StatelessWidget {
  const PanelWorkspace({
    super.key,
    required this.panelName,
    required this.panelUrl,
    required this.connected,
    required this.destination,
    required this.onDestinationSelected,
    required this.actions,
    required this.body,
    this.floatingActionButton,
  });

  final String panelName;
  final String panelUrl;
  final bool connected;
  final PanelDestination destination;
  final ValueChanged<PanelDestination> onDestinationSelected;
  final List<Widget> actions;
  final Widget body;
  final Widget? floatingActionButton;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = connected && constraints.maxWidth >= 840;
      final scheme = Theme.of(context).colorScheme;
      final uri = Uri.tryParse(panelUrl);
      final host = uri == null || uri.host.isEmpty
          ? ''
          : '${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
      return Scaffold(
        appBar: AppBar(
          toolbarHeight:
              16 +
              MediaQuery.textScalerOf(context).scale(24) +
              MediaQuery.textScalerOf(context).scale(16),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(panelName, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (host.isNotEmpty)
                Text(
                  host,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          actions: actions,
        ),
        body: SafeArea(
          top: false,
          bottom: !connected || wide,
          child: Row(
            children: [
              if (wide) ...[
                SizedBox(
                  width: constraints.maxWidth >= 1200 ? 240 : 112,
                  child: Material(
                    color: scheme.surfaceContainerLow,
                    child: ListView(
                      padding: const EdgeInsets.all(12),
                      children: [
                        for (final item in PanelDestination.values)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              selected: item == destination,
                              selectedTileColor: scheme.primaryContainer,
                              selectedColor: scheme.primary,
                              title: constraints.maxWidth >= 1200
                                  ? Text(item.label)
                                  : Column(
                                      children: [
                                        Icon(
                                          item == destination
                                              ? item.selectedIcon
                                              : item.icon,
                                        ),
                                        const SizedBox(height: 4),
                                        Text(item.label),
                                      ],
                                    ),
                              leading: constraints.maxWidth >= 1200
                                  ? Icon(
                                      item == destination
                                          ? item.selectedIcon
                                          : item.icon,
                                    )
                                  : null,
                              onTap: () => onDestinationSelected(item),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                VerticalDivider(width: 1, color: scheme.outlineVariant),
              ],
              Expanded(child: body),
            ],
          ),
        ),
        floatingActionButton: floatingActionButton,
        bottomNavigationBar: connected && !wide
            ? NavigationBar(
                selectedIndex: destination.index,
                onDestinationSelected: (index) =>
                    onDestinationSelected(PanelDestination.values[index]),
                destinations: [
                  for (final item in PanelDestination.values)
                    NavigationDestination(
                      icon: Icon(item.icon),
                      selectedIcon: Icon(item.selectedIcon),
                      label: item.label,
                    ),
                ],
              )
            : null,
      );
    },
  );
}
