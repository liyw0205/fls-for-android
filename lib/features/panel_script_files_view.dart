import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/panel_script_file.dart';
import '../models/panel_script_file_receipt.dart';
import '../services/panel_api_client.dart';
import '../services/panel_script_files_manager.dart';
import '../services/panel_script_import_manager.dart';
import '../services/panel_script_pull_manager.dart';
import '../services/panel_script_debug_manager.dart';
import 'panel_script_debug_view.dart';
import 'panel_script_download_view.dart';
import 'panel_script_import_view.dart';
import 'panel_script_pull_view.dart';
import 'panel_script_rename_recovery_view.dart';
import 'panel_directory_delete_view.dart';

class PanelScriptFilesView extends StatefulWidget {
  const PanelScriptFilesView({
    super.key,
    required this.manager,
    this.pullManager,
    this.importManager,
    this.debugManager,
    this.embedded = false,
    required this.onUnauthorized,
  });

  final PanelScriptFilesManager manager;
  final PanelScriptPullManager? pullManager;
  final PanelScriptImportManager? importManager;
  final PanelScriptDebugManager? debugManager;
  final bool embedded;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<PanelScriptFilesView> createState() => PanelScriptFilesViewState();
}

class PanelScriptFilesViewState extends State<PanelScriptFilesView>
    with WidgetsBindingObserver {
  final _searchController = TextEditingController();
  PanelScriptFilePage? _data;
  String _path = '';
  String _query = '';
  String? _error;
  bool _loading = true;
  int _request = 0;
  int _epoch = 0;
  bool _foreground = true;
  bool _fileBusy = false;
  ({String requestId, String action})? _filePending;
  PanelScriptFileReceipt? _fileReceipt;
  String? _fileError;
  ({String requestId, bool legacy})? _renamePending;

  bool get _canWrite =>
      _foreground &&
      !_fileBusy &&
      _filePending == null &&
      _renamePending == null;
  bool _current(int epoch, PanelScriptFilesManager manager) =>
      mounted &&
      _foreground &&
      epoch == _epoch &&
      identical(widget.manager, manager);

  Future<void> refresh() => _load(page: _data?.page ?? 1);

  Future<void> _deleteDirectory(PanelScriptFileItem item) async {
    if (!_canWrite) return;
    final manager = widget.manager;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PanelDirectoryDeleteView(
          manager: manager.directoryDeletion,
          path: item.path,
          isCurrent: () =>
              mounted && _foreground && identical(widget.manager, manager),
          onUnauthorized: widget.onUnauthorized,
        ),
      ),
    );
    if (mounted && _foreground && identical(widget.manager, manager)) {
      await refresh();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant PanelScriptFilesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manager, widget.manager)) {
      _epoch++;
      _request++;
      _filePending = null;
      _renamePending = null;
      _fileReceipt = null;
      _fileError = null;
      _fileBusy = false;
      _data = null;
      _path = '';
      _query = '';
      _searchController.clear();
      if (_foreground) unawaited(_load());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _epoch++;
    _request++;
    setState(() {
      _foreground = state == AppLifecycleState.resumed;
      _fileBusy = false;
    });
    if (_foreground && _loading) unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _epoch++;
    _request++;
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load({int page = 1}) async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.manager.fetchTree(
        path: _path,
        query: _query,
        page: page,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error, routesToClose: 1);
        return;
      }
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _openFile(PanelScriptFileItem item) async {
    if (item.isDirectory) {
      setState(() {
        _path = item.path;
        _query = '';
        _searchController.clear();
      });
      await _load();
      return;
    }
    final manager = widget.manager;
    final epoch = _epoch;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => _PanelScriptFileEditorView(
          path: item.path,
          manager: manager,
          parentCurrent: () =>
              mounted && _foreground && identical(widget.manager, manager),
          debugManager: widget.debugManager,
          closeFileListOnUnauthorized: !widget.embedded,
          onUnauthorized: widget.onUnauthorized,
        ),
      ),
    );
    if (saved == true && _current(epoch, manager)) {
      await _load(page: _data?.page ?? 1);
    }
  }

  Future<void> _openPull() async {
    final manager = widget.pullManager;
    if (manager == null) return;
    final completed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PanelScriptPullView(
          manager: manager,
          currentPath: _path,
          onUnauthorized: widget.onUnauthorized,
        ),
      ),
    );
    if (completed == true && mounted) await _load(page: _data?.page ?? 1);
  }

  Future<void> _downloadFile(PanelScriptFileItem item) async {
    if (!_canWrite || item.isDirectory) return;
    final manager = widget.manager;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PanelScriptDownloadView(
          manager: manager,
          file: item,
          isCurrent: () =>
              mounted && _foreground && identical(widget.manager, manager),
          onUnauthorized: (error) =>
              _handleUnauthorized(error, routesToClose: 2),
        ),
      ),
    );
  }

  Future<void> _openImport() async {
    final manager = widget.importManager;
    if (manager == null) return;
    final imported = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PanelScriptImportView(
          manager: manager,
          currentPath: _path,
          onUnauthorized: widget.onUnauthorized,
        ),
      ),
    );
    if (imported == true && mounted) await _load(page: _data?.page ?? 1);
  }

  Future<void> _openDebugHistory() async {
    final manager = widget.debugManager;
    if (manager == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelScriptDebugHistoryView(
          manager: manager,
          onUnauthorized: widget.onUnauthorized,
          routesToClose: widget.embedded ? 1 : 2,
        ),
      ),
    );
  }

  Future<void> _rename(PanelScriptFileItem item) async {
    if (!_canWrite) return;
    final epoch = ++_epoch;
    final manager = widget.manager;
    final newName = await showDialog<String>(
      context: context,
      builder: (_) => _ScriptRenameNameDialog(initialName: item.name),
    );
    if (newName == null || newName.isEmpty || !_current(epoch, manager)) return;

    try {
      final preview = await manager.previewRename(
        path: item.path,
        newName: newName,
      );
      if (!mounted || !_current(epoch, manager)) return;
      final updates = await showDialog<List<PanelScriptRenameReferenceUpdate>>(
        context: context,
        builder: (_) => _ScriptRenameReviewDialog(preview: preview),
      );
      if (updates == null || !_current(epoch, manager)) return;
      final operationId = _newOperationId();
      setState(() {
        _fileBusy = true;
        _renamePending = (
          requestId: operationId,
          legacy: !manager.hasRenameRecovery,
        );
      });
      try {
        final operation = await manager.renameFile(
          path: item.path,
          newName: newName,
          revision: preview.revision,
          operationId: operationId,
          references: updates,
          beforeDispatch: () {
            if (!_current(epoch, manager)) {
              throw const PanelApiException('改名确认已失效，未提交操作');
            }
          },
        );
        if (!mounted || !_current(epoch, manager)) return;
        if (operation.finished) {
          setState(() => _renamePending = null);
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('改名已完成')));
          await _load(page: 1);
          return;
        }
      } catch (error) {
        if (!_current(epoch, manager)) return;
        if (error is PanelApiException && error.statusCode == 401) {
          await _handleUnauthorized(error, routesToClose: 1);
          return;
        }
      }
      if (!_current(epoch, manager)) return;
      setState(() {
        _fileBusy = false;
        _renamePending = (
          requestId: operationId,
          legacy:
              !manager.hasRenameRecovery ||
              manager.usesRenameReceipts(operationId) == false,
        );
      });
      await _openRenameRecovery();
    } catch (error) {
      if (!mounted || !_current(epoch, manager)) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error, routesToClose: 1);
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (_current(epoch, manager)) setState(() => _fileBusy = false);
    }
  }

  Future<void> _openRenameRecovery() async {
    final pending = _renamePending;
    if (pending == null || !_foreground || _fileBusy) return;
    final manager = widget.manager;
    final completed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PanelScriptRenameRecoveryView(
          manager: manager,
          requestId: pending.requestId,
          operationId: pending.requestId,
          legacy:
              pending.legacy ||
              manager.usesRenameReceipts(pending.requestId) == false,
          isCurrent: () => mounted && identical(widget.manager, manager),
          onUnauthorized: (error) =>
              _handleUnauthorized(error, routesToClose: 2),
        ),
      ),
    );
    if (!mounted || !_foreground || !identical(widget.manager, manager)) return;
    if (completed == true) setState(() => _renamePending = null);
    await _load(page: 1);
  }

  Future<void> _delete(PanelScriptFileItem item) async {
    if (!_canWrite) return;
    final epoch = ++_epoch;
    final manager = widget.manager;
    try {
      final preview = await manager.previewDelete(item.path);
      if (!mounted || !_current(epoch, manager)) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('删除 ${item.name}'),
          scrollable: true,
          content: SizedBox(
            width: 480,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(preview.path),
                const SizedBox(height: 8),
                Text('大小：${_formatBytes(preview.sizeBytes)}'),
                if (preview.references.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('以下任务引用此文件。删除后这些任务可能无法运行。'),
                  for (final reference in preview.references)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(reference.taskName),
                      subtitle: Text(
                        [
                          if (reference.fields.contains('command')) '命令',
                          if (reference.fields.contains('config_path')) '配置路径',
                        ].join('、'),
                      ),
                    ),
                ] else ...[
                  const SizedBox(height: 12),
                  const Text('此操作会永久删除服务器上的文件。'),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除文件'),
            ),
          ],
        ),
      );
      if (confirmed != true || !_current(epoch, manager)) return;
      final requestId = _newOperationId();
      setState(() {
        _fileBusy = true;
        _fileError = null;
        _fileReceipt = null;
        _filePending = manager.hasFileRecovery
            ? (requestId: requestId, action: 'delete')
            : null;
      });

      try {
        await manager.deleteFile(
          path: preview.path,
          revision: preview.revision,
          confirmReferences: preview.references.isNotEmpty,
          requestId: requestId,
          beforeDispatch: () {
            if (!_current(epoch, manager)) {
              throw const PanelApiException('文件页面已变化，未提交删除');
            }
          },
        );
      } catch (error) {
        if (!_current(epoch, manager)) return;
        if (manager.usesFileReceipts(requestId) == false) {
          setState(() => _filePending = null);
        }
        if (error is PanelApiException && error.statusCode == 401) {
          await _handleUnauthorized(error, routesToClose: 1);
          return;
        }
        if (_filePending != null) {
          setState(() => _fileError = error.toString());
          return;
        }
        if (error is PanelApiException && error.statusCode == 409) {
          await _load(page: 1);
          if (mounted && _current(epoch, manager)) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('文件或任务引用已变化，请重新检查后再删除')),
            );
          }
          return;
        }
        if (error is PanelApiException &&
            (error.statusCode == null || error.statusCode! >= 500)) {
          try {
            await manager.previewDelete(preview.path);
            if (!_current(epoch, manager)) return;
          } on PanelApiException catch (statusError) {
            if (!_current(epoch, manager)) return;
            if (statusError.statusCode == 404) {
              if (mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('已删除 ${preview.path}')));
                await _load(page: 1);
              }
              return;
            }
            if (statusError.statusCode == 401) {
              await _handleUnauthorized(statusError, routesToClose: 1);
              return;
            }
          }
          if (mounted && _current(epoch, manager)) {
            await _load(page: 1);
            if (mounted && _current(epoch, manager)) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('删除结果未知，已刷新目录确认状态')));
            }
          }
          return;
        }
        rethrow;
      }

      if (!mounted || !_current(epoch, manager)) return;
      setState(() => _filePending = null);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已删除 ${preview.path}')));
      await _load(page: 1);
    } catch (error) {
      if (!mounted || !_current(epoch, manager)) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error, routesToClose: 1);
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (_current(epoch, manager)) setState(() => _fileBusy = false);
    }
  }

  Future<void> _create() async {
    if (!_canWrite) return;
    final epoch = ++_epoch;
    final manager = widget.manager;
    final parent = _path;
    final created = await showDialog<_CreateScriptEntry>(
      context: context,
      builder: (_) => const _CreateScriptEntryDialog(),
    );
    if (created == null || !_current(epoch, manager) || parent != _path) return;
    final path = parent.isEmpty ? created.name : '$parent/${created.name}';
    final requestId = _newOperationId();
    setState(() {
      _fileBusy = true;
      _fileReceipt = null;
      _fileError = null;
      _filePending = manager.hasFileRecovery
          ? (requestId: requestId, action: 'create_${created.kind}')
          : null;
    });
    try {
      await manager.createFile(
        path: path,
        kind: created.kind,
        requestId: requestId,
        beforeDispatch: () {
          if (!_current(epoch, manager)) {
            throw const PanelApiException('文件页面已变化，未提交新建');
          }
        },
      );
      if (!_current(epoch, manager)) return;
      setState(() => _filePending = null);
      await _load(page: 1);
      if (created.kind == 'file' && _current(epoch, manager)) {
        await _openFile(
          PanelScriptFileItem(
            name: created.name,
            path: path,
            kind: 'file',
            sizeBytes: 0,
            modifiedAt: '',
          ),
        );
      }
    } catch (error) {
      if (!mounted || !_current(epoch, manager)) return;
      if (manager.usesFileReceipts(requestId) == false) {
        setState(() => _filePending = null);
      }
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error, routesToClose: 1);
        return;
      }
      if (_filePending != null) {
        setState(() => _fileError = error.toString());
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (_current(epoch, manager)) setState(() => _fileBusy = false);
    }
  }

  Future<void> _queryFileAction() async {
    final pending = _filePending;
    if (pending == null || !_foreground || _fileBusy) return;
    final epoch = ++_epoch;
    final manager = widget.manager;
    setState(() {
      _fileBusy = true;
      _fileError = null;
    });
    try {
      final receipt = await manager.queryFileAction(pending.requestId);
      if (!_current(epoch, manager)) return;
      if (receipt.action != pending.action) {
        throw const PanelApiException('原回执与当前文件请求不匹配');
      }
      setState(() => _fileReceipt = receipt);
    } catch (error) {
      if (!_current(epoch, manager)) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error, routesToClose: 1);
        return;
      }
      setState(() => _fileError = error.toString());
    } finally {
      if (_current(epoch, manager)) setState(() => _fileBusy = false);
    }
  }

  Future<void> _finishFileAction() async {
    if (!_foreground || _fileBusy || _fileReceipt?.state != 'recorded') return;
    setState(() {
      _filePending = null;
      _fileReceipt = null;
      _fileError = null;
    });
    await _load(page: 1);
  }

  void _search(String value) {
    setState(() => _query = value.trim());
    unawaited(_load());
  }

  Future<void> _handleUnauthorized(
    Object error, {
    required int routesToClose,
  }) async {
    final navigator = Navigator.of(context);
    final manager = widget.manager;
    final epoch = _epoch;
    await widget.onUnauthorized(error);
    if (!_current(epoch, manager)) return;
    final count = widget.embedded ? routesToClose - 1 : routesToClose;
    for (var index = 0; index < count && navigator.canPop(); index++) {
      navigator.pop();
    }
  }

  Future<void> _goTo(String path) async {
    setState(() {
      _path = path;
      _query = '';
      _searchController.clear();
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final actions = <Widget>[
      IconButton(
        tooltip: '新建文件或目录',
        onPressed: _canWrite ? _create : null,
        icon: const Icon(Icons.add),
      ),
      if (widget.importManager != null)
        IconButton(
          tooltip: '上传与导入',
          onPressed: _openImport,
          icon: const Icon(Icons.file_upload_outlined),
        ),
      if (widget.pullManager != null)
        IconButton(
          tooltip: '从 URL 拉取',
          onPressed: _openPull,
          icon: const Icon(Icons.download_outlined),
        ),
      if (widget.debugManager != null)
        IconButton(
          tooltip: '调试记录',
          onPressed: _openDebugHistory,
          icon: const Icon(Icons.history),
        ),
      IconButton(
        tooltip: '刷新目录',
        onPressed: _loading ? null : refresh,
        icon: const Icon(Icons.refresh),
      ),
    ];
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: const Text('面板文件')),
      body: RefreshIndicator(
        onRefresh: () => _load(page: data?.page ?? 1),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                children: [
                  if (_renamePending != null && _foreground)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _fileBusy ? null : _openRenameRecovery,
                          icon: const Icon(Icons.drive_file_rename_outline),
                          label: const Text('核对改名与恢复'),
                        ),
                      ),
                    ),
                  if (_filePending case final pending?)
                    _FileActionRecovery(
                      requestId: pending.requestId,
                      receipt: _fileReceipt,
                      error: _fileError,
                      busy: _fileBusy,
                      onQuery: _queryFileAction,
                      onFinish: _finishFileAction,
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(children: actions),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _breadcrumbs(),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _searchController,
                          textInputAction: TextInputAction.search,
                          onSubmitted: _search,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search),
                            hintText: '搜索当前目录',
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清除搜索',
                                    onPressed: () {
                                      _searchController.clear();
                                      _search('');
                                    },
                                    icon: const Icon(Icons.close),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_loading) const LinearProgressIndicator(minHeight: 2),
                  if (_error != null)
                    MaterialBanner(
                      content: Text(_error!),
                      actions: [
                        TextButton(onPressed: _load, child: const Text('重试')),
                      ],
                    ),
                ],
              ),
            ),
            if (data == null || data.items.isEmpty)
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    const SizedBox(height: 72),
                    Icon(
                      data == null || data.total == 0
                          ? Icons.folder_open_outlined
                          : Icons.search_off,
                      size: 36,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 12),
                    Center(
                      child: Text(
                        data == null || data.total == 0 ? '目录为空' : '没有匹配的文件',
                      ),
                    ),
                  ],
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                sliver: SliverList.builder(
                  itemCount: data.items.length * 2 - 1,
                  itemBuilder: (context, index) {
                    if (index.isOdd) return const Divider(height: 1);
                    final item = data.items[index ~/ 2];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        item.isDirectory
                            ? Icons.folder_outlined
                            : Icons.description_outlined,
                      ),
                      title: Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        item.isDirectory
                            ? '文件夹'
                            : '${_formatBytes(item.sizeBytes ?? 0)} · ${item.modifiedAt}',
                      ),
                      onTap: _canWrite ? () => _openFile(item) : null,
                      trailing: PopupMenuButton<String>(
                        enabled: _canWrite,
                        tooltip: '文件操作',
                        onSelected: (action) {
                          if (action == 'download') _downloadFile(item);
                          if (action == 'rename') _rename(item);
                          if (action == 'delete') _delete(item);
                          if (action == 'delete_directory') {
                            _deleteDirectory(item);
                          }
                        },
                        itemBuilder: (_) => [
                          if (!item.isDirectory)
                            const PopupMenuItem(
                              value: 'download',
                              child: ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(Icons.file_download_outlined),
                                title: Text('下载文件'),
                              ),
                            ),
                          const PopupMenuItem(
                            value: 'rename',
                            child: Text('重命名'),
                          ),
                          if (!item.isDirectory)
                            const PopupMenuItem(
                              value: 'delete',
                              child: Text('删除文件'),
                            ),
                          if (item.isDirectory)
                            const PopupMenuItem(
                              value: 'delete_directory',
                              child: Text('删除目录'),
                            ),
                        ],
                        icon: const Icon(Icons.more_vert),
                      ),
                    );
                  },
                ),
              ),
            if (data != null && data.pages > 1)
              SliverToBoxAdapter(
                child: SafeArea(
                  top: false,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: '上一页',
                        onPressed: data.page > 1
                            ? () => _load(page: data.page - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Flexible(
                        child: Text(
                          '${data.page} / ${data.pages} · ${data.total} 项',
                          textAlign: TextAlign.center,
                        ),
                      ),
                      IconButton(
                        tooltip: '下一页',
                        onPressed: data.page < data.pages
                            ? () => _load(page: data.page + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }

  Widget _breadcrumbs() {
    final segments = _path.isEmpty ? const <String>[] : _path.split('/');
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          TextButton.icon(
            onPressed: _path.isEmpty ? null : () => _goTo(''),
            icon: const Icon(Icons.folder_open, size: 18),
            label: const Text('scripts'),
          ),
          for (var index = 0; index < segments.length; index++) ...[
            const Icon(Icons.chevron_right, size: 18),
            TextButton(
              onPressed: index == segments.length - 1
                  ? null
                  : () => _goTo(segments.take(index + 1).join('/')),
              child: Text(segments[index]),
            ),
          ],
        ],
      ),
    );
  }
}

String _newOperationId() {
  final random = math.Random.secure();
  return List<int>.generate(
    16,
    (_) => random.nextInt(256),
  ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
}

class _ScriptRenameNameDialog extends StatefulWidget {
  const _ScriptRenameNameDialog({required this.initialName});

  final String initialName;

  @override
  State<_ScriptRenameNameDialog> createState() =>
      _ScriptRenameNameDialogState();
}

class _ScriptRenameNameDialogState extends State<_ScriptRenameNameDialog>
    with WidgetsBindingObserver {
  late final TextEditingController _controller;
  bool _valid = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) setState(() => _valid = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !_valid
      ? AlertDialog(
          title: const Text('改名确认已失效'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        )
      : AlertDialog(
          title: const Text('重命名'),
          scrollable: true,
          content: TextField(
            controller: _controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: '新名称'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, _controller.text.trim()),
              child: const Text('检查引用'),
            ),
          ],
        );
}

class _ScriptRenameReviewDialog extends StatefulWidget {
  const _ScriptRenameReviewDialog({required this.preview});

  final PanelScriptRenamePreview preview;

  @override
  State<_ScriptRenameReviewDialog> createState() =>
      _ScriptRenameReviewDialogState();
}

class _ScriptRenameReviewDialogState extends State<_ScriptRenameReviewDialog>
    with WidgetsBindingObserver {
  late final List<TextEditingController> _commands;
  late final List<TextEditingController> _configs;
  bool _valid = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _commands = widget.preview.references
        .map((reference) => TextEditingController(text: reference.afterCommand))
        .toList(growable: false);
    _configs = widget.preview.references
        .map(
          (reference) => TextEditingController(text: reference.afterConfigPath),
        )
        .toList(growable: false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) setState(() => _valid = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final controller in [..._commands, ..._configs]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !_valid
      ? AlertDialog(
          title: const Text('改名确认已失效'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        )
      : AlertDialog(
          semanticLabel: '检查任务引用',
          content: SizedBox(
            width: 560,
            height: 440,
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '检查任务引用',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '${widget.preview.source}  →  ${widget.preview.destination}',
                      ),
                      const SizedBox(height: 8),
                      if (widget.preview.references.isEmpty)
                        const Text('没有检测到关联任务'),
                    ],
                  ),
                ),
                SliverList.builder(
                  itemCount: widget.preview.references.length,
                  itemBuilder: (context, index) {
                    final reference = widget.preview.references[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(reference.name),
                          if (reference.manual)
                            const Text('命令包含手动路径，请确认并修改为新路径。'),
                          const SizedBox(height: 4),
                          const Text('当前命令'),
                          SelectableText(reference.beforeCommand, maxLines: 3),
                          TextField(
                            controller: _commands[index],
                            minLines: 1,
                            maxLines: 4,
                            decoration: const InputDecoration(
                              labelText: '改名后的命令',
                            ),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: _configs[index],
                            decoration: const InputDecoration(
                              labelText: '改名后的配置路径',
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                List<PanelScriptRenameReferenceUpdate>.generate(
                  widget.preview.references.length,
                  (index) => PanelScriptRenameReferenceUpdate(
                    taskId: widget.preview.references[index].id,
                    command: _commands[index].text,
                    configPath: _configs[index].text,
                  ),
                  growable: false,
                ),
              ),
              child: const Text('确认改名'),
            ),
          ],
        );
}

class _CreateScriptEntry {
  const _CreateScriptEntry(this.name, this.kind);

  final String name;
  final String kind;
}

class _CreateScriptEntryDialog extends StatefulWidget {
  const _CreateScriptEntryDialog();

  @override
  State<_CreateScriptEntryDialog> createState() =>
      _CreateScriptEntryDialogState();
}

class _CreateScriptEntryDialogState extends State<_CreateScriptEntryDialog> {
  final _controller = TextEditingController();
  String _kind = 'file';
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('新建脚本项目'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _kind,
          decoration: const InputDecoration(labelText: '类型'),
          items: const [
            DropdownMenuItem(value: 'file', child: Text('文件')),
            DropdownMenuItem(value: 'directory', child: Text('文件夹')),
          ],
          onChanged: (value) => setState(() => _kind = value ?? 'file'),
        ),
        TextField(
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(labelText: '名称', errorText: _error),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          final name = _controller.text.trim();
          if (name.isEmpty ||
              name == '.' ||
              name == '..' ||
              name.contains('/') ||
              name.contains('\\') ||
              name.contains('\u0000') ||
              name.startsWith('/')) {
            setState(() => _error = '请输入有效名称');
            return;
          }
          Navigator.pop(context, _CreateScriptEntry(name, _kind));
        },
        child: const Text('创建'),
      ),
    ],
  );
}

class _FileActionRecovery extends StatelessWidget {
  const _FileActionRecovery({
    required this.requestId,
    required this.receipt,
    required this.error,
    required this.busy,
    required this.onQuery,
    required this.onFinish,
  });

  final String requestId;
  final PanelScriptFileReceipt? receipt;
  final String? error;
  final bool busy;
  final VoidCallback onQuery;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          receipt?.actionLabel ?? '文件操作待核对',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        Text(receipt?.resultLabel ?? '提交结果尚未确认'),
        SelectableText(requestId),
        if (receipt != null) const Text('原回执不代表当前文件状态'),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (busy) const LinearProgressIndicator(minHeight: 2),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: busy ? null : onQuery,
              icon: const Icon(Icons.sync),
              label: const Text('查询原请求'),
            ),
            if (receipt?.state == 'recorded')
              TextButton(
                onPressed: busy ? null : onFinish,
                child: Text(receipt?.saved == true ? '返回目录' : '重新读取'),
              ),
          ],
        ),
      ],
    ),
  );
}

class _PanelScriptFileEditorView extends StatefulWidget {
  const _PanelScriptFileEditorView({
    required this.path,
    required this.manager,
    required this.parentCurrent,
    this.debugManager,
    this.closeFileListOnUnauthorized = true,
    required this.onUnauthorized,
  });

  final String path;
  final PanelScriptFilesManager manager;
  final bool Function() parentCurrent;
  final PanelScriptDebugManager? debugManager;
  final bool closeFileListOnUnauthorized;
  final Future<void> Function(Object error) onUnauthorized;

  @override
  State<_PanelScriptFileEditorView> createState() =>
      _PanelScriptFileEditorViewState();
}

class _PanelScriptFileEditorViewState extends State<_PanelScriptFileEditorView>
    with WidgetsBindingObserver {
  final _controller = TextEditingController();
  PanelScriptFileSnapshot? _snapshot;
  PanelScriptFileSnapshot? _conflict;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  int _request = 0;
  int _epoch = 0;
  bool _foreground = true;
  bool _pendingSave = false;
  String _requestId = _newOperationId();
  PanelScriptFileReceipt? _saveReceipt;

  bool _current(int epoch, PanelScriptFilesManager manager) =>
      mounted &&
      _foreground &&
      epoch == _epoch &&
      identical(widget.manager, manager) &&
      widget.parentCurrent();

  Future<void> _debug() async {
    final manager = widget.debugManager;
    if (manager == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PanelScriptDebugView(
          manager: manager,
          initialPath: widget.path,
          onUnauthorized: widget.onUnauthorized,
          routesToClose: widget.closeFileListOnUnauthorized ? 3 : 2,
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _epoch++;
    _request++;
    setState(() {
      _foreground = state == AppLifecycleState.resumed;
      _saving = false;
    });
    if (_foreground && _loading && widget.parentCurrent()) unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _epoch++;
    _request++;
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_foreground || _pendingSave || !widget.parentCurrent()) return;
    final request = ++_request;
    final epoch = _epoch;
    final manager = widget.manager;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final snapshot = await manager.fetchFile(widget.path);
      if (!_current(epoch, manager) || request != _request) return;
      _controller.text = snapshot.content;
      setState(() {
        _snapshot = snapshot;
        _conflict = null;
        _loading = false;
      });
    } catch (error) {
      if (!_current(epoch, manager) || request != _request) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error, routesToClose: 2);
        return;
      }
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    final snapshot = _snapshot;
    if (snapshot == null ||
        _saving ||
        _pendingSave ||
        !_foreground ||
        !widget.parentCurrent()) {
      return;
    }
    final epoch = ++_epoch;
    final manager = widget.manager;
    final content = _controller.text;
    setState(() {
      _saving = true;
      _error = null;
      _pendingSave = manager.hasFileRecovery;
    });
    try {
      final saved = await manager.saveFile(
        path: widget.path,
        content: content,
        revision: snapshot.revision,
        requestId: _requestId,
        beforeDispatch: () {
          if (!_current(epoch, manager) ||
              ModalRoute.of(context)?.isCurrent != true) {
            throw const PanelApiException('文件页面已变化，未提交保存');
          }
        },
      );
      if (!mounted || !_current(epoch, manager)) return;
      setState(() {
        _snapshot = saved;
        _conflict = null;
        _saving = false;
      });
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!_current(epoch, manager)) return;
      if (manager.usesFileReceipts(_requestId) == false) {
        setState(() => _pendingSave = false);
      }
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error, routesToClose: 2);
        return;
      }
      if (_pendingSave) {
        setState(() {
          _error = error.toString();
          _saving = false;
        });
        return;
      }
      if (error is PanelApiException &&
          (error.statusCode == null || error.statusCode! >= 500)) {
        try {
          final current = await manager.fetchFile(widget.path);
          if (!mounted || !_current(epoch, manager)) return;
          if (current.content == _controller.text) {
            setState(() {
              _snapshot = current;
              _conflict = null;
              _saving = false;
            });
            Navigator.of(context).pop(true);
            return;
          }
          if (current.revision != snapshot.revision) {
            await _showConflict(current);
            return;
          }
        } catch (verifyError) {
          if (!_current(epoch, manager)) return;
          if (verifyError is PanelApiException &&
              verifyError.statusCode == 401) {
            await _handleUnauthorized(verifyError, routesToClose: 2);
            return;
          }
          setState(() {
            _error = '保存结果暂时无法确认。草稿仍保留，请重新读取核实后再保存。';
            _saving = false;
          });
          return;
        }
      }
      Object? current;
      if (error is PanelApiException) current = error.data?['current'];
      if (error is PanelApiException &&
          error.statusCode == 409 &&
          error.data?['code'] == 'revision_conflict' &&
          current is Map<String, dynamic>) {
        try {
          final conflict = PanelScriptFileSnapshot.fromJson(current);
          await _showConflict(conflict);
          return;
        } on FormatException {
          // Fall through to the generic recoverable error state.
        }
      }
      setState(() {
        _error = error.toString();
        _saving = false;
      });
    }
  }

  Future<void> _querySave() async {
    if (!_foreground || _saving || !_pendingSave || !widget.parentCurrent()) {
      return;
    }
    final epoch = ++_epoch;
    final manager = widget.manager;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final receipt = await manager.queryFileAction(_requestId);
      if (!_current(epoch, manager)) return;
      if (receipt.action != 'edit') {
        throw const PanelApiException('原回执与当前保存请求不匹配');
      }
      setState(() => _saveReceipt = receipt);
    } catch (error) {
      if (!_current(epoch, manager)) return;
      if (error is PanelApiException && error.statusCode == 401) {
        await _handleUnauthorized(error, routesToClose: 2);
        return;
      }
      setState(() => _error = error.toString());
    } finally {
      if (_current(epoch, manager)) setState(() => _saving = false);
    }
  }

  Future<void> _finishSave() async {
    if (!_foreground ||
        _saving ||
        _saveReceipt?.state != 'recorded' ||
        !widget.parentCurrent()) {
      return;
    }
    if (_saveReceipt?.saved == true) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _pendingSave = false;
      _saveReceipt = null;
      _error = null;
      _requestId = _newOperationId();
      _snapshot = null;
    });
    await _load();
  }

  Future<void> _showConflict(PanelScriptFileSnapshot current) async {
    if (!mounted) return;
    setState(() {
      _conflict = current;
      _saving = false;
    });
    await _resolveConflict(current);
  }

  Future<void> _resolveConflict(PanelScriptFileSnapshot current) async {
    final epoch = _epoch;
    final manager = widget.manager;
    final choice = await showDialog<_ConflictChoice>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ScriptConflictDialog(
        draft: _controller.text,
        current: current.content,
      ),
    );
    if (!mounted || !_current(epoch, manager) || choice == null) return;
    setState(() {
      _snapshot = current;
      _conflict = null;
      if (choice == _ConflictChoice.adoptServer) {
        _controller.text = current.content;
      }
    });
    if (choice == _ConflictChoice.keepDraft) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('草稿已保留；再次保存将基于当前服务器版本校验')));
    }
  }

  Future<void> _handleUnauthorized(
    Object error, {
    required int routesToClose,
  }) async {
    final navigator = Navigator.of(context);
    final epoch = _epoch;
    final manager = widget.manager;
    await widget.onUnauthorized(error);
    if (!_current(epoch, manager)) return;
    final count = widget.closeFileListOnUnauthorized
        ? routesToClose
        : routesToClose - 1;
    for (var index = 0; index < count && navigator.canPop(); index++) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.path.split('/').last,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        if (widget.debugManager != null)
          IconButton(
            tooltip: '调试运行',
            onPressed:
                !_foreground ||
                    _loading ||
                    _saving ||
                    _pendingSave ||
                    _snapshot == null
                ? null
                : _debug,
            icon: const Icon(Icons.play_arrow),
          ),
        IconButton(
          tooltip: '重新读取',
          onPressed: !_foreground || _loading || _saving || _pendingSave
              ? null
              : _load,
          icon: const Icon(Icons.refresh),
        ),
        IconButton(
          tooltip: '保存文件',
          onPressed:
              !_foreground ||
                  _loading ||
                  _saving ||
                  _pendingSave ||
                  _snapshot == null
              ? null
              : _save,
          icon: _saving
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined),
        ),
      ],
    ),
    body: !_foreground
        ? const SizedBox.shrink()
        : _pendingSave
        ? ListView(
            children: [
              _FileActionRecovery(
                requestId: _requestId,
                receipt: _saveReceipt,
                error: _error,
                busy: _saving,
                onQuery: _querySave,
                onFinish: _finishSave,
              ),
            ],
          )
        : Column(
            children: [
              if (_loading) const LinearProgressIndicator(minHeight: 2),
              if (_error != null)
                MaterialBanner(
                  content: Text(_error!),
                  actions: [
                    TextButton(onPressed: _load, child: const Text('重试')),
                  ],
                ),
              if (_conflict != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber_outlined),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('文件已在其他位置修改，草稿仍保留。')),
                      TextButton(
                        onPressed: () => _resolveConflict(_conflict!),
                        child: const Text('对照版本'),
                      ),
                    ],
                  ),
                ),
              if (_snapshot != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${_formatBytes(_snapshot!.sizeBytes)} · ${_snapshot!.modifiedAt}',
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: TextField(
                    controller: _controller,
                    enabled: !_loading && _snapshot != null,
                    expands: true,
                    maxLines: null,
                    minLines: null,
                    textAlignVertical: TextAlignVertical.top,
                    keyboardType: TextInputType.multiline,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                  ),
                ),
              ),
            ],
          ),
  );
}

enum _ConflictChoice { keepDraft, adoptServer }

class _ScriptConflictDialog extends StatelessWidget {
  const _ScriptConflictDialog({required this.draft, required this.current});

  final String draft;
  final String current;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('文件版本冲突'),
    scrollable: true,
    content: SizedBox(
      width: 560,
      height: 360,
      child: Column(
        children: [
          const Align(alignment: Alignment.centerLeft, child: Text('你的草稿')),
          Expanded(child: _VersionPreview(draft)),
          const SizedBox(height: 10),
          const Align(alignment: Alignment.centerLeft, child: Text('服务器当前版本')),
          Expanded(child: _VersionPreview(current)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('继续编辑'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, _ConflictChoice.adoptServer),
        child: const Text('采用服务器内容'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _ConflictChoice.keepDraft),
        child: const Text('保留草稿'),
      ),
    ],
  );
}

class _VersionPreview extends StatelessWidget {
  const _VersionPreview(this.value);

  final String value;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 4),
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(4),
    ),
    child: SingleChildScrollView(
      child: SelectableText(
        value,
        style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
      ),
    ),
  );
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
}
