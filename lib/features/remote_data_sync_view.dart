import 'dart:io';

import 'package:flutter/material.dart';

import '../models/panel_server.dart';
import '../services/local_install_manager.dart';
import '../services/local_panel_host.dart';
import '../services/operation_cancellation.dart';
import '../services/native_data_sync.dart';
import '../services/panel_action_store.dart';
import '../services/panel_api_client.dart';
import '../services/panel_backup_manager.dart';
import '../services/panel_credential_store.dart';
import '../services/remote_data_sync_manager.dart';
import 'remote_web_view.dart';
import 'panel_tasks_view.dart';

class RemoteDataSyncView extends StatefulWidget {
  const RemoteDataSyncView({
    super.key,
    required this.server,
    this.trustHttp = false,
    this.localManager,
    this.nativeSync,
  });

  final PanelServer server;
  final bool trustHttp;
  final LocalInstallManager? localManager;
  final NativeDataSync? nativeSync;

  @override
  State<RemoteDataSyncView> createState() => _RemoteDataSyncViewState();
}

class _RemoteDataSyncViewState extends State<RemoteDataSyncView>
    with WidgetsBindingObserver {
  late final _localManager = widget.localManager ?? LocalInstallManager();
  late final _native = widget.nativeSync ?? NativeDataSync();
  PanelApiClient? _api;
  bool _legacy = false;
  bool _unsupported = false;
  OperationCancellation? _cancellation;
  bool _busy = false;
  bool _finishing = false;
  bool get _canCancel =>
      _busy && !_finishing && _cancellation?.isCancelled == false;
  bool _complete = false;
  bool _cancelled = false;
  bool _requiresLogin = false;
  bool _wasRunning = false;
  String _stage = '准备同步';
  String? _error;
  double? _progress;
  int _receivedBytes = 0;
  int _totalBytes = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _runSync();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_canCancel) _cancellation?.cancel();
    _api?.close();
    super.dispose();
  }

  Future<void> _runSync() async {
    if (_busy) return;
    final cancellation = OperationCancellation();
    _cancellation = cancellation;
    setState(() {
      _busy = true;
      _finishing = false;
      _complete = false;
      _cancelled = false;
      _requiresLogin = false;
      _unsupported = false;
      _error = null;
      _stage = '检查本机容器';
      _progress = null;
      _receivedBytes = 0;
      _totalBytes = 0;
    });

    RemoteDataSyncManager? legacy;
    File? archive;
    var localServiceStopped = false;
    var dataApplied = false;
    String? restartError;
    try {
      if (!await _localManager.hasRuntime() ||
          !await _localManager.hasProject()) {
        throw StateError('请先安装本机 FLS 容器和面板程序，再同步服务器数据');
      }
      cancellation.throwIfCancelled();

      void statusChanged(String status) {
        if (mounted) setState(() => _stage = status);
      }

      void progressChanged(int received, int total) {
        if (!mounted) return;
        setState(() {
          _receivedBytes = received;
          _totalBytes = total;
          _progress = total > 0 ? received / total : null;
        });
      }

      final root = await _localManager.root;
      if (_legacy) {
        legacy = RemoteDataSyncManager();
        archive = await legacy.downloadDataArchive(
          server: widget.server,
          destination: root,
          cancellation: cancellation,
          onStatus: statusChanged,
          onProgress: progressChanged,
        );
      } else {
        final credentials = await const SecurePanelCredentialStore().read(
          widget.server.url,
        );
        cancellation.throwIfCancelled();
        if (credentials == null) {
          throw const RemoteDataSyncException('请先登录原生面板', requiresLogin: true);
        }
        final api = _api = PanelApiClient(
          baseUrl: widget.server.url,
          credentials: credentials,
          allowInsecureHttp: widget.trustHttp,
          actionStore: const SharedPanelActionStore(),
        );
        archive = await _native.download(
          manager: PanelBackupManager(api),
          destination: root,
          cancellation: cancellation,
          onStatus: statusChanged,
          onProgress: progressChanged,
        );
      }
      cancellation.throwIfCancelled();
      final status = await LocalPanelHost.status();
      cancellation.throwIfCancelled();
      _wasRunning = const {
        LocalPanelState.running,
        LocalPanelState.starting,
        LocalPanelState.retrying,
      }.contains(status.state);
      if (_wasRunning) {
        setState(() => _stage = '暂停本机 FLS 以替换 data');
        await LocalPanelHost.stop();
        localServiceStopped = true;
      } else if (status.state != LocalPanelState.stopped ||
          await LocalPanelHost.isRunning()) {
        throw StateError('请确认本机面板已停止后再同步数据');
      }
      cancellation.throwIfCancelled();

      setState(() {
        _stage = '解包并保留本机备份';
        _progress = null;
        _receivedBytes = 0;
        _totalBytes = 0;
      });
      await _localManager.importServerDataArchive(
        archive,
        cancellation: cancellation,
        onReplacing: () {
          if (!mounted) return;
          setState(() {
            _finishing = true;
            _stage = '正在替换本机 data';
          });
        },
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      dataApplied = true;
    } on OperationCancelled {
      _cancelled = true;
    } on NativeDataSyncUnsupported catch (error) {
      _unsupported = true;
      _error = error.toString();
    } on PanelApiException catch (error) {
      _requiresLogin = error.statusCode == 401;
      _error = error.message;
    } on RemoteDataSyncException catch (error) {
      _requiresLogin = error.requiresLogin;
      _error = error.message;
    } catch (error) {
      _error = error.toString();
    } finally {
      _finishing = true;
      if (localServiceStopped && _wasRunning) {
        if (mounted) setState(() => _stage = '恢复本机 FLS');
        try {
          await _localManager.startPanel(cancellation: OperationCancellation());
        } catch (error) {
          restartError = error.toString();
        }
      }
      legacy?.close();
      _api?.close();
      _api = null;
      if (archive != null) {
        try {
          if (await archive.exists()) await archive.delete();
        } on FileSystemException {
          _error = [?_error, '本机临时归档清理失败'].join('。');
        }
      }
      if (mounted) {
        setState(() {
          _busy = false;
          _complete = dataApplied;
          _stage = dataApplied
              ? '服务器 data 已同步到本机'
              : _cancelled
              ? '同步已取消'
              : '同步未完成';
          if (restartError != null) {
            _error = dataApplied
                ? '数据已同步，但本机 FLS 重启失败：$restartError'
                : '本机 FLS 重启失败：$restartError';
          }
          _cancellation = null;
        });
      }
    }
  }

  void _cancel() {
    if (!_canCancel) return;
    _cancellation!.cancel();
    setState(() => _stage = '正在取消同步');
  }

  Future<void> _openLogin() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _legacy
            ? RemoteWebView(server: widget.server)
            : PanelTasksView(
                server: widget.server,
                allowInsecureHttp: widget.trustHttp,
              ),
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _busy) _cancel();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            '同步数据 · ${widget.server.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          leading: IconButton(
            tooltip: _canCancel ? '取消同步' : '返回',
            onPressed: _busy
                ? (_canCancel ? _cancel : null)
                : () => Navigator.pop(context),
            icon: Icon(_canCancel ? Icons.close : Icons.arrow_back),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          _complete
                              ? Icons.check_circle_outline
                              : _error != null
                              ? Icons.error_outline
                              : Icons.sync,
                          color: _error != null
                              ? colorScheme.error
                              : colorScheme.primary,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _stage,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${Uri.parse(widget.server.url).host} → 本机 data',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (_busy) ...[
                      const SizedBox(height: 16),
                      LinearProgressIndicator(value: _progress),
                      if (_totalBytes > 0 || _receivedBytes > 0) ...[
                        const SizedBox(height: 8),
                        Text(
                          _totalBytes > 0
                              ? '${_formatBytes(_receivedBytes)} / ${_formatBytes(_totalBytes)}  ${(100 * _receivedBytes / _totalBytes).round()}%'
                              : '${_formatBytes(_receivedBytes)} / 总量未知',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!, style: TextStyle(color: colorScheme.error)),
                    ],
                    if (_requiresLogin && !_busy) ...[
                      const SizedBox(height: 12),
                      FilledButton.tonalIcon(
                        onPressed: _openLogin,
                        icon: const Icon(Icons.login),
                        label: const Text('登录远程面板'),
                      ),
                    ],
                    if (!_legacy &&
                        !_busy &&
                        !_native.submitted &&
                        (_unsupported || _requiresLogin))
                      TextButton(
                        onPressed: () async {
                          setState(() {
                            _legacy = true;
                            _requiresLogin = true;
                            _error = null;
                            _stage = '旧版 Web 兼容同步';
                          });
                          await _openLogin();
                        },
                        child: const Text('使用旧版 Web 登录'),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (_canCancel)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _cancel,
                  icon: const Icon(Icons.close),
                  label: const Text('取消同步'),
                ),
              )
            else if (!_busy && !_complete && !_cancelled)
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: _runSync,
                  icon: const Icon(Icons.refresh),
                  label: Text(_native.submitted && !_legacy ? '继续原同步' : '重新同步'),
                ),
              )
            else if (!_busy)
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.check),
                  label: const Text('完成'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
