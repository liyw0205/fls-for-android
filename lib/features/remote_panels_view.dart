import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_server.dart';
import '../services/panel_credential_store.dart';
import '../services/panel_store.dart';
import 'panel_tasks_view.dart';
import 'remote_data_sync_view.dart';
import 'remote_web_view.dart';

class RemotePanelsView extends StatefulWidget {
  const RemotePanelsView({super.key});

  @override
  State<RemotePanelsView> createState() => _RemotePanelsViewState();
}

class _RemotePanelsViewState extends State<RemotePanelsView> {
  final _store = PanelStore();
  final _credentialStore = const SecurePanelCredentialStore();
  List<PanelServer> _servers = const [];
  bool _loading = true;
  String _query = '';
  bool _favoritesOnly = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final servers = await _store.load();
    if (!mounted) return;
    setState(() {
      _servers = servers;
      _loading = false;
    });
  }

  Future<void> _editServer([PanelServer? existing]) async {
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    nameController.text = existing?.name ?? '';
    urlController.text = existing?.url ?? '';
    final formKey = GlobalKey<FormState>();
    final server = await showDialog<PanelServer>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(existing == null ? '添加面板' : '编辑面板'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameController,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: '名称',
                  hintText: '家用服务器',
                ),
                validator: (value) =>
                    value == null || value.trim().isEmpty ? '请输入名称' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: urlController,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: '面板地址',
                  hintText: 'https://fls.example.com 或 192.168.1.2:5700',
                ),
                validator: (value) => normalizePanelUrl(value ?? '') == null
                    ? '请输入有效的 HTTP 或 HTTPS 地址'
                    : null,
                onFieldSubmitted: (_) {
                  if (formKey.currentState?.validate() == true) {
                    Navigator.pop(
                      dialogContext,
                      PanelServer(
                        name: nameController.text.trim(),
                        url: normalizePanelUrl(urlController.text)!,
                        isFavorite: existing?.isFavorite ?? false,
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() != true) return;
              Navigator.pop(
                dialogContext,
                PanelServer(
                  name: nameController.text.trim(),
                  url: normalizePanelUrl(urlController.text)!,
                  isFavorite: existing?.isFavorite ?? false,
                ),
              );
            },
            child: Text(existing == null ? '连接' : '保存'),
          ),
        ],
      ),
    );
    nameController.dispose();
    urlController.dispose();
    if (server == null || !mounted) return;
    final next = existing == null
        ? [server, ..._servers.where((item) => item.url != server.url)]
        : [
            ..._servers.where(
              (item) => item.url != existing.url && item.url != server.url,
            ),
          ];
    if (existing != null) {
      final oldIndex = _servers.indexWhere((item) => item.url == existing.url);
      next.insert(oldIndex.clamp(0, next.length), server);
    }
    setState(() => _servers = next);
    await _store.save(next);
    if (existing != null && existing.url != server.url) {
      await _credentialStore.delete(existing.url);
    }
    if (existing == null) _openNativePanel(server);
  }

  Future<void> _addServer() => _editServer();

  Future<void> _toggleFavorite(PanelServer server) async {
    final next = _servers
        .map(
          (item) => item.url == server.url
              ? PanelServer(
                  name: item.name,
                  url: item.url,
                  isFavorite: !item.isFavorite,
                )
              : item,
        )
        .toList();
    setState(() => _servers = next);
    await _store.save(next);
  }

  Future<void> _removeServer(PanelServer server) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('移除面板'),
        content: Text('从此设备移除“${server.name}”？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (remove != true) return;
    final next = _servers.where((item) => item.url != server.url).toList();
    setState(() => _servers = next);
    await _store.save(next);
    await _credentialStore.delete(server.url);
  }

  void _openNativePanel(PanelServer server) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => PanelTasksView(server: server)),
    );
  }

  void _openWebPanel(PanelServer server) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => RemoteWebView(server: server)),
    );
  }

  Future<void> _syncPanel(PanelServer server) async {
    final http = Uri.parse(server.url).scheme == 'http';
    var trustHttp = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('同步服务器数据到本机？'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '将在“${server.name}”创建 data 备份，并完整替换本机 data。任务、账号、配置和变量等本机数据会被覆盖。本机 scripts、日志和 data/backups 会保留。',
              ),
              if (http)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: trustHttp,
                  title: Text(
                    '信任 ${Uri.parse(server.url).authority} 的 HTTP 连接',
                  ),
                  onChanged: (value) => update(() => trustHttp = value == true),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton.tonal(
              onPressed: http && !trustHttp
                  ? null
                  : () => Navigator.pop(dialogContext, true),
              child: const Text('同步并覆盖本机 data'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            RemoteDataSyncView(server: server, trustHttp: trustHttp),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        SliverAppBar(
          pinned: true,
          title: const Text('FLS 面板'),
          actions: [
            IconButton(
              tooltip: '添加面板',
              onPressed: _addServer,
              icon: const Icon(Icons.add),
            ),
            const SizedBox(width: 4),
          ],
        ),
        if (_loading)
          const SliverFillRemaining(
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_servers.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _EmptyPanels(onAdd: _addServer),
          )
        else ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: '搜索名称或地址',
                        isDense: true,
                      ),
                      onChanged: (value) =>
                          setState(() => _query = value.trim().toLowerCase()),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('收藏'),
                    selected: _favoritesOnly,
                    onSelected: (selected) =>
                        setState(() => _favoritesOnly = selected),
                    avatar: const Icon(Icons.star_outline, size: 18),
                  ),
                ],
              ),
            ),
          ),
          if (_filteredServers.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text('没有匹配的面板'),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverList.separated(
                itemCount: _filteredServers.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final server = _filteredServers[index];
                  final uri = Uri.parse(server.url);
                  return Card(
                    child: ListTile(
                      minVerticalPadding: 12,
                      leading: Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.dns_outlined,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      title: Row(
                        children: [
                          Expanded(
                            child: Text(
                              server.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (server.isFavorite)
                            const Icon(
                              Icons.star,
                              size: 16,
                              color: Color(0xFFF59E0B),
                            ),
                        ],
                      ),
                      subtitle: Text(
                        '${uri.host}${uri.hasPort ? ':${uri.port}' : ''}${uri.path}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: PopupMenuButton<String>(
                        tooltip: '面板操作',
                        onSelected: (value) {
                          if (value == 'favorite') _toggleFavorite(server);
                          if (value == 'edit') _editServer(server);
                          if (value == 'native') _openNativePanel(server);
                          if (value == 'web') _openWebPanel(server);
                          if (value == 'sync') unawaited(_syncPanel(server));
                          if (value == 'remove') _removeServer(server);
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'native',
                            child: Text('原生面板'),
                          ),
                          const PopupMenuItem(
                            value: 'web',
                            child: Text('Web 面板'),
                          ),
                          PopupMenuItem(
                            value: 'favorite',
                            child: Text(server.isFavorite ? '取消收藏' : '收藏'),
                          ),
                          const PopupMenuItem(value: 'edit', child: Text('编辑')),
                          const PopupMenuItem(
                            value: 'sync',
                            child: Text('同步服务器数据到本机'),
                          ),
                          const PopupMenuItem(
                            value: 'remove',
                            child: Text('移除'),
                          ),
                        ],
                      ),
                      onTap: () => _openNativePanel(server),
                    ),
                  );
                },
              ),
            ),
        ],
      ],
    );
  }

  List<PanelServer> get _filteredServers {
    final query = _query;
    return _servers.where((server) {
      if (_favoritesOnly && !server.isFavorite) return false;
      if (query.isEmpty) return true;
      return server.name.toLowerCase().contains(query) ||
          server.url.toLowerCase().contains(query);
    }).toList();
  }
}

class _EmptyPanels extends StatelessWidget {
  const _EmptyPanels({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              Icons.dns_outlined,
              size: 34,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            '没有已保存的面板',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: const Text('添加面板'),
          ),
        ],
      ),
    );
  }
}
