import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../models/panel_server.dart';
import '../services/panel_api_client.dart';

class PanelSetupLogin {
  const PanelSetupLogin({this.token, required this.allowInsecureHttp});

  final String? token;
  final bool allowInsecureHttp;
}

class PanelSetupView extends StatefulWidget {
  const PanelSetupView({
    super.key,
    required this.server,
    this.client,
    this.allowInsecureHttp = false,
  });

  final PanelServer server;
  final http.Client? client;
  final bool allowInsecureHttp;

  @override
  State<PanelSetupView> createState() => _PanelSetupViewState();
}

class _PanelSetupViewState extends State<PanelSetupView>
    with WidgetsBindingObserver {
  final _form = GlobalKey<FormState>();
  final _token = TextEditingController();
  final _confirmation = TextEditingController();
  PanelApiClient? _api;
  PanelSetupStatus? _status;
  String? _error;
  bool _busy = false;
  bool _submitted = false;
  bool _trustHttp = false;
  bool _foreground = true;

  bool get _requiresTrust =>
      Uri.parse(widget.server.url).scheme == 'http' &&
      !widget.allowInsecureHttp;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!_requiresTrust) unawaited(_readStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _token.dispose();
    _confirmation.dispose();
    _api?.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted) {
      setState(() => _foreground = state == AppLifecycleState.resumed);
    }
  }

  Future<void> _readStatus() async {
    if (_busy || _submitted || (_requiresTrust && !_trustHttp)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = _api ??= PanelApiClient(
        baseUrl: widget.server.url,
        client: widget.client,
        allowInsecureHttp: widget.allowInsecureHttp || _trustHttp,
      );
      final status = await api.fetchSetupStatus();
      if (mounted) setState(() => _status = status);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _initialize() async {
    if (_busy || _submitted || !(_form.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _busy = true;
      _submitted = true;
      _error = null;
    });
    try {
      await _api!.initializePanel(_token.text, _confirmation.text);
      if (mounted && _foreground) _continueLogin(useOriginalToken: true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        final rejected =
            error is PanelApiException &&
            (error.statusCode == 400 || error.statusCode == 413);
        _submitted = !rejected;
        _error = rejected ? error.toString() : '初始化结果待核对，请使用原 Token 登录';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _continueLogin({bool useOriginalToken = false}) {
    Navigator.pop(
      context,
      PanelSetupLogin(
        token: useOriginalToken ? _token.text.trim() : null,
        allowInsecureHttp: widget.allowInsecureHttp || _trustHttp,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('面板首次设置')),
      body: !_foreground
          ? const Center(child: Icon(Icons.lock_outline, size: 36))
          : SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          widget.server.name,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(widget.server.url),
                        const SizedBox(height: 24),
                        if (_status == null && _requiresTrust)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: const Text('我确认此地址位于可信网络'),
                            subtitle: const Text('HTTP 会以明文传输 Token'),
                            value: _trustHttp,
                            onChanged: _busy
                                ? null
                                : (value) => setState(
                                    () => _trustHttp = value ?? false,
                                  ),
                          ),
                        if (_status == PanelSetupStatus.available)
                          _buildForm()
                        else if (_status == PanelSetupStatus.configured) ...[
                          const Text('面板已完成初始化'),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _busy ? null : _continueLogin,
                            icon: const Icon(Icons.login),
                            label: const Text('返回登录'),
                          ),
                        ] else if (_status == PanelSetupStatus.unsupported) ...[
                          const Text('此版本面板暂不支持 APP 首次设置'),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _busy ? null : _continueLogin,
                            icon: const Icon(Icons.login),
                            label: const Text('返回登录'),
                          ),
                        ] else
                          FilledButton.icon(
                            onPressed: _busy || (_requiresTrust && !_trustHttp)
                                ? null
                                : _readStatus,
                            icon: const Icon(Icons.refresh),
                            label: const Text('读取面板状态'),
                          ),
                        if (_busy) ...[
                          const SizedBox(height: 16),
                          const LinearProgressIndicator(),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 16),
                          Text(
                            _error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
    ),
  );

  Widget _buildForm() => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          controller: _token,
          enabled: !_busy && !_submitted,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(labelText: '管理员 Token'),
          validator: (value) {
            final length = value?.trim().length ?? 0;
            return length < 6 || length > 4096 ? 'Token 长度应为 6 到 4096 位' : null;
          },
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _confirmation,
          enabled: !_busy && !_submitted,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(labelText: '确认 Token'),
          validator: (value) =>
              value?.trim() != _token.text.trim() ? '两次输入不一致' : null,
          onFieldSubmitted: (_) => _initialize(),
        ),
        const SizedBox(height: 24),
        if (_submitted)
          FilledButton.icon(
            onPressed: _busy
                ? null
                : () => _continueLogin(useOriginalToken: true),
            icon: const Icon(Icons.login),
            label: const Text('使用原 Token 登录核对'),
          )
        else
          FilledButton.icon(
            onPressed: _busy ? null : _initialize,
            icon: const Icon(Icons.check),
            label: const Text('保存并登录'),
          ),
      ],
    ),
  );
}
