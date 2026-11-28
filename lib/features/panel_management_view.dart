import 'package:flutter/material.dart';

import '../theme/app_appearance.dart';

enum PanelManagementAction {
  environment,
  config,
  runtime,
  proxies,
  notifications,
  backup,
  maintenance,
  recovery,
  web,
}

class PanelManagementView extends StatelessWidget {
  const PanelManagementView({super.key, required this.onSelected});

  final ValueChanged<PanelManagementAction> onSelected;

  @override
  Widget build(BuildContext context) => ListView(
    key: const ValueKey('panel-management-list'),
    padding: const EdgeInsets.symmetric(vertical: 12),
    children: [
      _heading(context, '配置与运行'),
      _entry('全局变量', Icons.data_object, PanelManagementAction.environment),
      _entry('应用配置', Icons.settings_outlined, PanelManagementAction.config),
      _entry('依赖与运行器', Icons.extension_outlined, PanelManagementAction.runtime),
      _entry('代理管理', Icons.route_outlined, PanelManagementAction.proxies),
      _entry(
        '通知渠道',
        Icons.notifications_outlined,
        PanelManagementAction.notifications,
      ),
      const Divider(indent: 16, endIndent: 16),
      _heading(context, '数据与维护'),
      _entry('备份恢复', Icons.inventory_2_outlined, PanelManagementAction.backup),
      _entry('服务端维护', Icons.build_outlined, PanelManagementAction.maintenance),
      _entry('原操作记录', Icons.restore, PanelManagementAction.recovery),
      const Divider(indent: 16, endIndent: 16),
      if (AppAppearanceScope.maybeOf(context) case final appearance?)
        ListTile(
          leading: const Icon(Icons.palette_outlined),
          title: const Text('APP 外观'),
          subtitle: DropdownButton<ThemeMode>(
            isExpanded: true,
            value: appearance.mode,
            underline: const SizedBox.shrink(),
            onChanged: (value) async {
              if (value == null) return;
              try {
                await appearance.select(value);
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('无法保存外观设置，请重试')));
                }
              }
            },
            items: const [
              DropdownMenuItem(value: ThemeMode.system, child: Text('跟随系统')),
              DropdownMenuItem(value: ThemeMode.light, child: Text('浅色')),
              DropdownMenuItem(value: ThemeMode.dark, child: Text('深色')),
            ],
          ),
        ),
      _entry('打开 Web 面板', Icons.open_in_browser, PanelManagementAction.web),
    ],
  );

  Widget _heading(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _entry(String label, IconData icon, PanelManagementAction action) =>
      ListTile(
        leading: Icon(icon),
        title: Text(label),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => onSelected(action),
      );
}
