import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/panel_script_file.dart';
import '../services/local_file_bridge.dart';
import '../services/panel_api_client.dart';
import '../services/panel_script_files_manager.dart';

class PanelScriptDownloadView extends StatefulWidget {
  const PanelScriptDownloadView({
    super.key,
    required this.manager,
    required this.file,
    required this.onUnauthorized,
    this.isCurrent,
  });

  final PanelScriptFilesManager manager;
  final PanelScriptFileItem file;
  final Future<void> Function(Object error) onUnauthorized;
  final bool Function()? isCurrent;

  @override
  State<PanelScriptDownloadView> createState() =>
      _PanelScriptDownloadViewState();
}

enum _Phase { downloading, cancelling, cancelled, ready, saving, saved, error }

class _PanelScriptDownloadViewState extends State<PanelScriptDownloadView>
    with WidgetsBindingObserver {
  _Phase _phase = _Phase.downloading;
  bool _foreground = true;
  bool _busy = false;
  bool _cancelled = false;
  int _generation = 0;
  int _received = 0;
  int? _total;
  String? _error;
  Directory? _readyDirectory;

  bool get _canInteract =>
      mounted && _foreground && (widget.isCurrent?.call() ?? true);

  bool _current(int generation, PanelScriptFilesManager manager) =>
      _canInteract &&
      generation == _generation &&
      identical(manager, widget.manager);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_download());
  }

  @override
  void didUpdateWidget(covariant PanelScriptDownloadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manager, widget.manager) ||
        oldWidget.file.path != widget.file.path) {
      _generation++;
      _cancelled = true;
      _busy = false;
      _phase = _Phase.cancelled;
      _received = 0;
      _total = null;
      unawaited(_clearReady());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _foreground = state == AppLifecycleState.resumed);
    if (!_foreground && _phase == _Phase.downloading) {
      _cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    _cancelled = true;
    unawaited(_clearReady());
    super.dispose();
  }

  Future<void> _remove(Directory? directory) async {
    if (directory == null) return;
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // The OS may already have removed an app cache directory.
    }
  }

  Future<void> _clearReady() async {
    final directory = _readyDirectory;
    _readyDirectory = null;
    await _remove(directory);
  }

  void _cancel() {
    if (_phase != _Phase.downloading) return;
    setState(() {
      _cancelled = true;
      _phase = _busy ? _Phase.cancelling : _Phase.cancelled;
    });
  }

  Future<void> _download() async {
    if (_busy || !_canInteract || widget.file.isDirectory) return;
    final generation = ++_generation;
    final manager = widget.manager;
    final path = widget.file.path;
    setState(() {
      _busy = true;
      _cancelled = false;
      _phase = _Phase.downloading;
      _received = 0;
      _total = null;
      _error = null;
    });
    Directory? temporary;
    var keep = false;
    try {
      await _clearReady();
      final root = await getTemporaryDirectory();
      if (!_current(generation, manager) || _cancelled) {
        throw const _DownloadCancelled();
      }
      temporary = await Directory(
        p.join(root.path, 'fls-script-download-'),
      ).createTemp();
      if (!_current(generation, manager) || _cancelled) {
        throw const _DownloadCancelled();
      }
      await manager.downloadFile(
        path: path,
        destinationPath: p.join(temporary.path, 'download'),
        onProgress: (received, total) {
          if (!_current(generation, manager) || _cancelled) {
            throw const _DownloadCancelled();
          }
          setState(() {
            _received = received;
            _total = total;
          });
        },
      );
      if (!_current(generation, manager) || _cancelled) {
        throw const _DownloadCancelled();
      }
      _readyDirectory = temporary;
      keep = true;
      setState(() => _phase = _Phase.ready);
    } catch (error) {
      if (!mounted ||
          generation != _generation ||
          !identical(manager, widget.manager)) {
        return;
      }
      if (error is _DownloadCancelled || _cancelled || !_canInteract) {
        setState(() => _phase = _Phase.cancelled);
      } else if (error is PanelApiException && error.statusCode == 401) {
        setState(() {
          _phase = _Phase.error;
          _error = '登录已过期，请重新登录';
        });
        await widget.onUnauthorized(error);
      } else {
        setState(() {
          _phase = _Phase.error;
          _error = error is PanelApiException && error.statusCode == 404
              ? '文件不存在，或面板暂不支持原生下载，请刷新目录或升级 FLS'
              : error is PanelApiException
              ? error.toString()
              : '文件下载失败，请检查网络和可用空间';
        });
      }
    } finally {
      if (!keep) await _remove(temporary);
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _save() async {
    final directory = _readyDirectory;
    if (!_canInteract || directory == null || _phase != _Phase.ready) return;
    final generation = _generation;
    final manager = widget.manager;
    setState(() {
      _phase = _Phase.saving;
      _error = null;
    });
    try {
      final saved = await LocalFileBridge.saveFile(
        path: p.join(directory.path, 'download'),
        filename: widget.file.name,
      );
      if (!mounted ||
          generation != _generation ||
          !identical(manager, widget.manager)) {
        return;
      }
      setState(() => _phase = saved ? _Phase.saved : _Phase.ready);
      if (saved) await _clearReady();
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _phase = _Phase.ready;
        _error = '文件保存失败，请重新选择保存位置';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _total;
    final progress = total != null && total > 0
        ? (_received / total).clamp(0.0, 1.0)
        : null;
    final active = _phase == _Phase.downloading || _phase == _Phase.cancelling;
    final label = switch (_phase) {
      _Phase.downloading => '正在下载',
      _Phase.cancelling => '正在取消',
      _Phase.cancelled => '下载已取消',
      _Phase.ready => '下载完成',
      _Phase.saving => '正在保存',
      _Phase.saved => '文件已保存',
      _Phase.error => '下载失败',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('下载文件')),
      body: !_foreground && _phase != _Phase.saving
          ? const SizedBox.shrink()
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.file.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 16),
                  Text(label),
                  const SizedBox(height: 8),
                  if (active) LinearProgressIndicator(value: progress),
                  if (_phase == _Phase.saving) const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  Text(
                    total == null
                        ? '${_bytes(_received)} 已接收'
                        : '${_bytes(_received)} / ${_bytes(total)}${progress == null ? '' : ' · ${(progress * 100).floor()}%'}',
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (_phase == _Phase.downloading)
                    OutlinedButton.icon(
                      onPressed: _cancel,
                      icon: const Icon(Icons.close),
                      label: const Text('取消下载'),
                    ),
                  if (_phase == _Phase.ready)
                    FilledButton.icon(
                      onPressed: _canInteract ? _save : null,
                      icon: const Icon(Icons.save_alt),
                      label: const Text('保存到设备'),
                    ),
                  if ((_phase == _Phase.cancelled || _phase == _Phase.error) &&
                      !_busy)
                    OutlinedButton.icon(
                      onPressed: _canInteract ? _download : null,
                      icon: const Icon(Icons.refresh),
                      label: const Text('重新下载'),
                    ),
                ],
              ),
            ),
    );
  }
}

class _DownloadCancelled implements Exception {
  const _DownloadCancelled();
}

String _bytes(int value) => value < 1024
    ? '$value B'
    : value < 1024 * 1024
    ? '${(value / 1024).toStringAsFixed(1)} KB'
    : '${(value / (1024 * 1024)).toStringAsFixed(1)} MB';
