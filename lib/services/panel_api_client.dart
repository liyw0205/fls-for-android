import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/panel_online_task_receipt.dart';
import '../models/panel_online_install_receipt.dart';
import 'panel_credential_store.dart';
import 'panel_action_store.dart';

class PanelApiException implements Exception {
  const PanelApiException(
    this.message, {
    this.statusCode,
    this.path,
    this.data,
  });

  final String message;
  final int? statusCode;
  final String? path;
  final Map<String, dynamic>? data;

  @override
  String toString() => message;
}

class PanelAuthenticationResult {
  const PanelAuthenticationResult({
    required this.authenticated,
    required this.requiresVerification,
    required this.verificationType,
  });

  final bool authenticated;
  final bool requiresVerification;
  final String? verificationType;
}

enum PanelSetupStatus { available, configured, unsupported }

class PanelApiClient {
  PanelApiClient({
    required String baseUrl,
    PanelSessionCredentials? credentials,
    bool allowInsecureHttp = false,
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 20),
    this.maxResponseBytes = 8 * 1024 * 1024,
    this.actionStore,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _baseUri = _parseBaseUrl(baseUrl),
       _sessionCookie = credentials?.cookie,
       _csrfToken = credentials?.csrfToken {
    if (_baseUri.scheme == 'http' && !allowInsecureHttp) {
      throw ArgumentError.value(
        baseUrl,
        'baseUrl',
        '通过 HTTP 发送面板会话前需要明确确认网络可信',
      );
    }
  }

  final Uri _baseUri;
  final http.Client _client;
  final bool _ownsClient;
  final Duration requestTimeout;
  final int maxResponseBytes;
  final PanelActionStore? actionStore;
  Future<String?>? _installationRequest;
  bool _closed = false;
  bool _mutationDispatchEnabled = true;
  int _mutationGeneration = 0;
  int _sessionGeneration = 0;
  String? _sessionCookie;
  String? _csrfToken;
  String? _setupCookie;
  String? _setupCsrfToken;
  bool _setupDispatched = false;

  bool get hasSession => _sessionCookie != null && _csrfToken != null;

  String get panelId => _baseUri.toString();

  PanelSessionCredentials get sessionCredentials {
    final cookie = _sessionCookie;
    final csrf = _csrfToken;
    if (cookie == null || csrf == null) {
      throw StateError('面板会话尚未完成认证');
    }
    return PanelSessionCredentials(cookie: cookie, csrfToken: csrf);
  }

  Future<PanelSetupStatus> fetchSetupStatus() async {
    _setupCsrfToken = null;
    try {
      final payload = await _sendJson('GET', '/api/auth/setup', setup: true);
      if (payload is! Map<String, dynamic> || payload['ok'] != true) {
        throw const PanelApiException('面板初始化状态格式无效');
      }
      if (payload['configured'] == true &&
          payload['setup_available'] == false) {
        _setupCookie = null;
        _setupCsrfToken = null;
        return PanelSetupStatus.configured;
      }
      if (payload['configured'] == false &&
          payload['setup_available'] == true &&
          _setupCookie != null &&
          _setupCsrfToken != null) {
        return PanelSetupStatus.available;
      }
      throw const PanelApiException('面板未提供有效的初始化会话');
    } on PanelApiException catch (error) {
      if (error.statusCode == 404) {
        _setupCookie = null;
        return PanelSetupStatus.unsupported;
      }
      rethrow;
    }
  }

  Future<void> initializePanel(String token, String confirmation) async {
    final value = token.trim();
    final confirm = confirmation.trim();
    if (value.length < 6 || value.length > 4096 || value != confirm) {
      throw const PanelApiException('Token 长度应为 6 到 4096 位且两次输入一致');
    }
    if (_setupCookie == null || _setupCsrfToken == null) {
      throw const PanelApiException('请先读取面板初始化状态');
    }
    if (_setupDispatched) {
      throw const PanelApiException('初始化已提交，请先使用原 Token 登录核对');
    }
    _setupDispatched = true;
    Object? payload;
    try {
      payload = await _sendJson(
        'POST',
        '/api/auth/setup',
        setup: true,
        body: {'token': value, 'confirm_token': confirm},
        redactValues: [value, confirm],
      );
    } on PanelApiException catch (error) {
      if (error.statusCode == 400 || error.statusCode == 413) {
        _setupDispatched = false;
      }
      rethrow;
    }
    if (payload is! Map<String, dynamic> ||
        payload['ok'] != true ||
        payload['configured'] != true ||
        payload['setup_available'] != false) {
      throw const PanelApiException('初始化结果未确认，请使用原 Token 登录核对');
    }
    _setupCookie = null;
    _setupCsrfToken = null;
  }

  Future<PanelAuthenticationResult> authenticate(
    String token, {
    bool remember = true,
  }) async {
    final inputToken = token.trim();
    if (inputToken.isEmpty || inputToken.length > 4096) {
      throw const PanelApiException('Token 无效');
    }
    _sessionGeneration++;
    _sessionCookie = null;
    _csrfToken = null;

    final payload = await _sendJson(
      'POST',
      '/api/auth/session',
      body: {'token': inputToken, 'remember': remember},
      sendCsrf: false,
      redactValues: [inputToken],
    );
    if (payload is! Map<String, dynamic> || payload['ok'] != true) {
      throw const PanelApiException('面板登录响应格式无效');
    }
    if (!hasSession) {
      throw const PanelApiException('面板未建立安全会话，请更新 FLS 面板后重试');
    }

    final requiresVerification = payload['requires_verification'] == true;
    final authenticated = payload['authenticated'] == true;
    if (!requiresVerification && !authenticated) {
      throw const PanelApiException('面板登录未完成');
    }
    return PanelAuthenticationResult(
      authenticated: authenticated,
      requiresVerification: requiresVerification,
      verificationType: payload['verification_type']?.toString(),
    );
  }

  Future<void> verifySecondFactor(String code) async {
    final payload = await postJson('/api/auth/verify', {'code': code.trim()});
    if (payload is! Map<String, dynamic> ||
        payload['ok'] != true ||
        payload['authenticated'] != true) {
      throw const PanelApiException('面板安全验证未完成');
    }
  }

  Future<void> resendVerificationCode() async {
    final payload = await postJson('/api/auth/resend-code', const {});
    if (payload is! Map<String, dynamic> || payload['ok'] != true) {
      throw const PanelApiException('验证码重发失败');
    }
  }

  Future<void> logout() async {
    final generation = ++_sessionGeneration;
    try {
      if (hasSession) await postJson('/api/auth/logout', const {});
    } finally {
      if (generation == _sessionGeneration) {
        _sessionCookie = null;
        _csrfToken = null;
      }
    }
  }

  Future<Object?> getJson(
    String path, {
    String? expectedInstallation,
    String? recoveryRestoreId,
    void Function()? beforeAcceptResponse,
  }) => _sendJson(
    'GET',
    path,
    expectedInstallation: expectedInstallation,
    recoveryRestoreId: recoveryRestoreId,
    beforeAcceptResponse: beforeAcceptResponse,
  );

  Future<String?> fetchInstallationIdentity({
    String? recoveryRestoreId,
    void Function()? beforeAcceptResponse,
  }) {
    if (recoveryRestoreId != null || beforeAcceptResponse != null) {
      return _fetchInstallationIdentity(
        recoveryRestoreId: recoveryRestoreId,
        beforeAcceptResponse: beforeAcceptResponse,
      );
    }
    return _installationRequest ??= _fetchInstallationIdentity();
  }

  Future<String?> _fetchInstallationIdentity({
    String? recoveryRestoreId,
    void Function()? beforeAcceptResponse,
  }) async {
    try {
      final payload = await getJson(
        '/api/about/native/installation',
        recoveryRestoreId: recoveryRestoreId,
        beforeAcceptResponse: beforeAcceptResponse,
      );
      if (payload is Map<String, dynamic> && payload['ok'] == true) {
        final installation = payload['installation'];
        if (installation is Map<String, dynamic> &&
            installation['status'] == 'ready' &&
            installation['installation_id'] is String &&
            PanelActionRecord.validId(
              installation['installation_id'] as String,
            )) {
          return installation['installation_id'] as String;
        }
      }
      throw const PanelApiException('无法核对面板安装身份，未提交操作');
    } on PanelApiException catch (error) {
      if (error.statusCode == 404) return null;
      if (recoveryRestoreId == null) _installationRequest = null;
      rethrow;
    }
  }

  void setMutationDispatchEnabled(bool enabled) {
    _mutationGeneration++;
    _mutationDispatchEnabled = enabled;
  }

  void Function() captureMutationDispatch() {
    final generation = _mutationGeneration;
    final sessionGeneration = _sessionGeneration;
    void check() {
      if (_closed ||
          !_mutationDispatchEnabled ||
          sessionGeneration != _sessionGeneration ||
          generation != _mutationGeneration) {
        throw const PanelApiException('页面状态已变化，未提交操作');
      }
    }

    check();
    return check;
  }

  String? _actionKind(String method, String path, Object? body) {
    final route = Uri.parse(path).path;
    if (body is Map &&
        body['record_result'] == true &&
        (method == 'PUT' && route == '/api/online-scripts/source' ||
            method == 'POST' &&
                (route == '/api/online-scripts/refresh' ||
                    RegExp(
                      r'^/api/online-scripts/refresh-(?:retry|confirm|recover)/[a-f0-9]{32}$',
                    ).hasMatch(route)))) {
      return 'online_script_source';
    }
    if ({'POST', 'PUT', 'DELETE'}.contains(method) &&
        route == '/api/scripts/file' &&
        body is Map &&
        body['record_result'] == true) {
      return 'script_file';
    }
    if (body is Map &&
        body['record_result'] == true &&
        (method == 'POST' && route == '/api/tasks' ||
            method == 'PUT' && RegExp(r'^/api/tasks/[^/]+$').hasMatch(route))) {
      return 'task_save';
    }
    if (method != 'POST') return null;
    if (body is Map &&
        body['record_result'] == true &&
        RegExp(
          r'^/api/online-scripts/(?:install/[^/]+|install-(?:stop|retry|start-retry|task-confirm|task-retry|reload)/[a-f0-9]{32})$',
        ).hasMatch(route)) {
      return 'online_script_install';
    }
    if (body is Map &&
        body['record_result'] == true &&
        RegExp(
          r'^/api/online-scripts/(?:import-tasks(?:-(?:confirm|reload|archive))?/[^/]+|task-link(?:-(?:confirm|archive))?/[^/]+|refresh-task-link/[a-f0-9]{32}/task-link/[^/]+)$',
        ).hasMatch(route)) {
      return 'online_script_task';
    }
    if (body is Map &&
        body['record_result'] == true &&
        (route == '/api/scripts/debug-runs' ||
            RegExp(
              r'^/api/scripts/debug-runs/[a-f0-9]{32}/stop$',
            ).hasMatch(route))) {
      return 'script_debug';
    }
    if (route == '/api/about/native/source-jobs') return 'source_job';
    if (route == '/api/about/native/control-requests') return 'panel_control';
    if (route == '/api/about/native/time-requests') return 'panel_time';
    if (body is Map &&
        body['record_result'] == true &&
        RegExp(
          r'^/api/backup/native/(?:directory-maintenance/[a-f0-9]{32}/(?:recover|finalize)|dependency-maintenance/[a-f0-9]{32}/[a-f0-9]{32}/cleanup|restore-maintenance/[a-f0-9]{32}/ack)$',
        ).hasMatch(route)) {
      return 'backup_maintenance';
    }
    if (body is Map &&
        body['record_result'] == true &&
        RegExp(
          r'^/api/backup/native/restores/[a-f0-9]{32}/(?:scheduler-reload|dependencies(?:/cleanup)?)$',
        ).hasMatch(route)) {
      return 'backup_followup';
    }
    if (body is Map &&
        body['record_result'] == true &&
        (route == '/api/backup/native/restores' ||
            RegExp(
              r'^/api/backup/native/restores/[a-f0-9]{32}/(?:resolve|recover-directories)$',
            ).hasMatch(route))) {
      return 'backup_restore';
    }
    if (body is Map &&
        body['record_result'] == true &&
        (route == '/api/backup/native/preflights' ||
            RegExp(
              r'^/api/backup/native/preflights/[a-f0-9]{32}/cancel$',
            ).hasMatch(route))) {
      return 'backup_preflight';
    }
    if (body is Map &&
        body['record_result'] == true &&
        (route == '/api/backup/native/jobs' ||
            route == '/api/backup/native/files/delete' ||
            RegExp(
              r'^/api/backup/native/jobs/[A-Za-z0-9_-]{1,128}/cancel$',
            ).hasMatch(route))) {
      return 'backup';
    }
    if (body is Map &&
        body['record_result'] == true &&
        (route == '/api/logs/cleanup' ||
            RegExp(
              r'^/api/logs/cleanup/requests/[a-f0-9]{32}/reconcile$',
            ).hasMatch(route))) {
      return 'log_cleanup';
    }
    if (body is Map &&
        body['record_result'] == true &&
        (route == '/api/deps/install' ||
            route == '/api/deps/uninstall' ||
            RegExp(
              r'^/api/install/runtime/[a-z][a-z0-9_-]{0,31}$',
            ).hasMatch(route) ||
            RegExp(
              r'^/api/deps/install-(?:cancel|retry|recovery-confirm)/[a-f0-9]{32}$',
            ).hasMatch(route))) {
      return 'environment';
    }
    if (body is Map &&
        body['record_result'] == true &&
        (route == '/api/scripts/pull' ||
            route == '/api/scripts/repo-pull' ||
            route == '/api/scripts/import' ||
            RegExp(
              r'^/api/scripts/(?:pull|repo-pull|import)/[a-f0-9]{32}/cancel$',
            ).hasMatch(route))) {
      return 'script_transfer';
    }
    if (route == '/api/scripts/directory-delete' ||
        RegExp(
          r'^/api/scripts/directory-delete/jobs/[a-f0-9]{32}/continue$',
        ).hasMatch(route)) {
      return 'script_directory_delete';
    }
    if (body is Map &&
        body['record_result'] == true &&
        (route == '/api/scripts/rename' ||
            RegExp(
              r'^/api/scripts/rename/[a-f0-9]{32}/recovery$',
            ).hasMatch(route))) {
      return 'script_rename';
    }
    if (route == '/api/env/mutate') return 'global_env';
    if (route == '/api/config/settings') return 'config_save';
    if (route == '/api/config/apply') return 'config_apply';
    if (route == '/api/proxy/settings') return 'proxy_config';
    if (route == '/api/notify/settings') return 'notify_config';
    if (route == '/api/notify/deliveries/test' ||
        RegExp(r'^/api/notify/deliveries/[^/]+/retry$').hasMatch(route)) {
      return 'notify_delivery';
    }
    if (route == '/api/proxy/checks' ||
        RegExp(r'^/api/proxy/checks/[^/]+/retry$').hasMatch(route)) {
      return 'proxy_check';
    }
    if (route == '/api/task/bulk-action' ||
        route.startsWith('/api/task/action/') ||
        route.startsWith('/api/collection/add-task/')) {
      return 'task';
    }
    if (route == '/api/collection/save') return 'collection_save';
    if (route.startsWith('/api/collection/delete/')) return 'collection_delete';
    if (RegExp(r'^/api/tasks/[^/]+/config-file$').hasMatch(route)) {
      return 'task_config';
    }
    return null;
  }

  Future<String?> _recordAction(
    String kind,
    Object? body, {
    String? expectedInstallation,
    String? recoveryRestoreId,
    void Function()? beforePersist,
  }) async {
    if (body is! Map ||
        body['request_id'] is! String ||
        !PanelActionRecord.validId(body['request_id'] as String)) {
      throw const PanelApiException('操作标识无效，未提交操作');
    }
    final installation = await fetchInstallationIdentity(
      recoveryRestoreId: recoveryRestoreId,
      beforeAcceptResponse:
          const {
            'script_debug',
            'online_script_source',
            'online_script_task',
            'online_script_install',
            'config_save',
            'config_apply',
          }.contains(kind)
          ? beforePersist
          : null,
    );
    beforePersist?.call();
    if (installation == null) {
      if ({
        'task_save',
        'script_file',
        'script_rename',
        'script_directory_delete',
        'script_transfer',
        'environment',
        'log_cleanup',
        'backup',
        'backup_preflight',
        'backup_restore',
        'backup_followup',
        'backup_maintenance',
        'source_job',
        'panel_control',
        'panel_time',
        'script_debug',
        'online_script_source',
        'online_script_task',
        'online_script_install',
      }.contains(kind)) {
        throw const PanelApiException('无法记录操作的面板身份，未提交操作');
      }
      return null;
    }
    if (expectedInstallation != null && installation != expectedInstallation) {
      throw const PanelApiException('此地址的面板已更换，未提交操作');
    }
    bool added;
    try {
      added = await actionStore!.add(
        PanelActionRecord(
          panelId: panelId,
          installationId: installation,
          kind: kind,
          requestId: body['request_id'] as String,
          createdAt: DateTime.now().toUtc(),
        ),
      );
    } catch (_) {
      throw const PanelApiException('手机操作记录保存失败，未提交操作');
    }
    if (!added) {
      throw const PanelApiException('该操作已记录，请查询原请求结果');
    }
    return installation;
  }

  Future<List<int>> getBytes(String path, {int? maxBytes}) async {
    final uri = _apiUri(path);
    final limit = maxBytes == null || maxBytes > maxResponseBytes
        ? maxResponseBytes
        : maxBytes;
    if (limit < 1) throw ArgumentError.value(maxBytes, 'maxBytes');
    final request = http.Request('GET', uri)
      ..headers.addAll({
        'Accept': 'text/csv, application/octet-stream, application/json',
        'X-Requested-With': 'FLS-APP',
      });
    final cookie = _sessionCookie;
    if (cookie != null) request.headers['Cookie'] = cookie;

    try {
      final response = await _client.send(request).timeout(requestTimeout);
      final newCookie = _sessionCookieFromHeader(
        response.headers['set-cookie'],
      );
      if (newCookie != null) _sessionCookie = newCookie;
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(requestTimeout)) {
        if (bytes.length + chunk.length > limit) {
          throw PanelApiException(
            '面板文件超过 ${limit ~/ (1024 * 1024)} MB 限制',
            statusCode: response.statusCode,
            path: uri.path,
          );
        }
        bytes.addAll(chunk);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final text = utf8.decode(bytes, allowMalformed: true).trim();
        final decoded = text.isEmpty
            ? null
            : _decodeJson(text, response.statusCode, uri.path);
        final redactValues = [if (cookie != null) cookie.split('=').last];
        throw PanelApiException(
          _errorMessage(
            decoded,
            response.statusCode,
            redactValues,
            redactPanelPaths: false,
          ),
          statusCode: response.statusCode,
          path: uri.path,
          data: _errorMetadata(
            decoded,
            redactValues,
            includeTaskActionDetails: false,
            includeOnlineScriptDetails: false,
            includeScriptFileDetails: false,
            includeDependencyDetails: false,
          ),
        );
      }
      return List<int>.unmodifiable(bytes);
    } on TimeoutException {
      throw PanelApiException('连接面板超时', path: uri.path);
    } on SocketException {
      throw PanelApiException('无法连接到面板，请检查地址和网络', path: uri.path);
    } on http.ClientException {
      throw PanelApiException('面板连接失败，请检查地址和网络', path: uri.path);
    }
  }

  Future<int> downloadFile(
    String path, {
    required String destinationPath,
    required void Function(int receivedBytes, int? totalBytes) onProgress,
    String? expectedInstallation,
  }) async {
    final uri = _apiUri(path);
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'application/octet-stream, application/json',
        'X-Requested-With': 'FLS-APP',
      });
    if (expectedInstallation != null) {
      if (!PanelActionRecord.validId(expectedInstallation)) {
        throw const PanelApiException('下载记录的面板身份无效');
      }
      request.headers['X-FLS-Installation'] = expectedInstallation;
    }
    final cookie = _sessionCookie;
    if (cookie != null) request.headers['Cookie'] = cookie;

    try {
      final response = await _client.send(request).timeout(requestTimeout);
      final newCookie = _sessionCookieFromHeader(
        response.headers['set-cookie'],
      );
      if (newCookie != null) _sessionCookie = newCookie;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final bytes = <int>[];
        await for (final chunk in response.stream.timeout(requestTimeout)) {
          if (bytes.length + chunk.length > maxResponseBytes) {
            throw PanelApiException(
              '面板错误响应超过 ${maxResponseBytes ~/ (1024 * 1024)} MB 限制',
              statusCode: response.statusCode,
              path: uri.path,
            );
          }
          bytes.addAll(chunk);
        }
        final text = utf8.decode(bytes, allowMalformed: true).trim();
        final decoded = text.isEmpty
            ? null
            : _decodeJson(text, response.statusCode, uri.path);
        final redactValues = [if (cookie != null) cookie.split('=').last];
        throw PanelApiException(
          _errorMessage(
            decoded,
            response.statusCode,
            redactValues,
            redactPanelPaths: false,
          ),
          statusCode: response.statusCode,
          path: uri.path,
          data: _errorMetadata(
            decoded,
            redactValues,
            includeTaskActionDetails: false,
            includeOnlineScriptDetails: false,
            includeScriptFileDetails: false,
            includeDependencyDetails: false,
          ),
        );
      }

      final totalBytes = response.contentLength;
      final file = File(destinationPath);
      await file.parent.create(recursive: true);
      final sink = file.openWrite();
      var receivedBytes = 0;
      try {
        onProgress(receivedBytes, totalBytes);
        await for (final chunk in response.stream.timeout(requestTimeout)) {
          receivedBytes += chunk.length;
          sink.add(chunk);
          onProgress(receivedBytes, totalBytes);
        }
        await sink.flush();
        await sink.close();
      } catch (_) {
        try {
          await sink.close();
        } catch (_) {}
        await file.delete().catchError((_) => file);
        rethrow;
      }
      if (totalBytes != null && receivedBytes != totalBytes) {
        await file.delete().catchError((_) => file);
        throw PanelApiException('下载长度与面板声明不一致', path: uri.path);
      }
      return receivedBytes;
    } on TimeoutException {
      throw PanelApiException('连接面板超时', path: uri.path);
    } on SocketException {
      throw PanelApiException('无法连接到面板，请检查地址和网络', path: uri.path);
    } on http.ClientException {
      throw PanelApiException('面板连接失败，请检查地址和网络', path: uri.path);
    }
  }

  Future<Object?> postJson(
    String path,
    Object? body, {
    void Function()? beforeSend,
    String? expectedInstallation,
    String? recoveryRestoreId,
    void Function()? beforeAcceptResponse,
    void Function()? onDispatch,
  }) => _sendJson(
    'POST',
    path,
    body: body,
    beforeSend: beforeSend,
    expectedInstallation: expectedInstallation,
    recoveryRestoreId: recoveryRestoreId,
    beforeAcceptResponse: beforeAcceptResponse,
    onDispatch: onDispatch,
  );

  Future<Object?> putJson(
    String path,
    Object? body, {
    void Function()? beforeSend,
    void Function()? beforeAcceptResponse,
    void Function()? onDispatch,
    String? expectedInstallation,
  }) => _sendJson(
    'PUT',
    path,
    body: body,
    beforeSend: beforeSend,
    beforeAcceptResponse: beforeAcceptResponse,
    onDispatch: onDispatch,
    expectedInstallation: expectedInstallation,
  );

  Future<Object?> deleteJson(
    String path,
    Object? body, {
    void Function()? beforeSend,
  }) => _sendJson('DELETE', path, body: body, beforeSend: beforeSend);

  Future<Object?> postMultipartFile(
    String path, {
    required String filePath,
    required String filename,
    required Map<String, String> fields,
    required void Function(int sentBytes, int totalBytes) onProgress,
    Duration? timeout,
    void Function()? beforeSend,
    void Function()? beforeAcceptResponse,
    void Function()? onDispatch,
    String? expectedInstallation,
  }) async {
    final uri = _apiUri(path);
    final guard = captureMutationDispatch();
    final sessionGeneration = _sessionGeneration;
    final cookie = _sessionCookie;
    final csrf = _csrfToken;
    final multipart = http.MultipartRequest('POST', uri)
      ..fields.addAll(fields)
      ..files.add(
        await http.MultipartFile.fromPath('file', filePath, filename: filename),
      );
    guard();
    beforeSend?.call();
    final recordBody = <String, Object?>{
      ...fields,
      if (fields['record_result'] == 'true') 'record_result': true,
    };
    final kind = _actionKind('POST', path, recordBody);
    if (kind == 'script_transfer' || kind == 'backup_preflight') {
      if (actionStore == null) throw const PanelApiException('无法保存操作记录，未上传文件');
      if (kind == 'backup_preflight') {
        recordBody['request_id'] = fields['preflight_id'];
      }
      expectedInstallation = await _recordAction(
        kind!,
        recordBody,
        expectedInstallation: expectedInstallation,
        beforePersist: () {
          guard();
          beforeSend?.call();
        },
      );
      guard();
      beforeSend?.call();
    }
    if (expectedInstallation != null &&
        !PanelActionRecord.validId(expectedInstallation)) {
      throw const PanelApiException('操作记录安装身份无效');
    }
    final headers = <String, String>{
      'Accept': 'application/json',
      'X-Requested-With': 'FLS-APP',
    };
    if (cookie != null) headers['Cookie'] = cookie;
    if (csrf != null) headers['X-CSRF-Token'] = csrf;
    if (expectedInstallation != null) {
      headers['X-FLS-Installation'] = expectedInstallation;
    }
    multipart.headers.addAll(headers);
    final body = multipart.finalize();
    final totalBytes = multipart.contentLength;
    final request = http.StreamedRequest('POST', uri)
      ..contentLength = totalBytes
      ..headers.addAll(multipart.headers);
    if (expectedInstallation != null) request.followRedirects = false;
    var sentBytes = 0;
    Future<void> upload() async {
      try {
        await for (final chunk in body) {
          guard();
          beforeAcceptResponse?.call();
          request.sink.add(chunk);
          sentBytes += chunk.length;
          onProgress(sentBytes, totalBytes);
        }
      } finally {
        unawaited(request.sink.close());
      }
    }

    try {
      // Observe both futures immediately, including early network failures.
      guard();
      beforeSend?.call();
      onDispatch?.call();
      final results = await Future.wait<Object?>([
        _client.send(request).timeout(timeout ?? requestTimeout * 60),
        upload(),
      ], eagerError: true);
      final response = results.first as http.StreamedResponse;
      void checkResponse() {
        _checkSessionResponse(sessionGeneration);
        guard();
        beforeAcceptResponse?.call();
      }

      checkResponse();
      final newCookie = _sessionCookieFromHeader(
        response.headers['set-cookie'],
      );
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(requestTimeout)) {
        if (bytes.length + chunk.length > maxResponseBytes) {
          throw PanelApiException(
            '面板响应超过 ${maxResponseBytes ~/ (1024 * 1024)} MB 限制',
            statusCode: response.statusCode,
            path: uri.path,
          );
        }
        bytes.addAll(chunk);
      }
      checkResponse();
      final text = utf8.decode(bytes, allowMalformed: true).trim();
      final decoded = text.isEmpty
          ? null
          : _decodeJson(text, response.statusCode, uri.path);
      if (newCookie != null) _sessionCookie = newCookie;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final redactValues = [if (cookie != null) cookie.split('=').last];
        throw PanelApiException(
          _errorMessage(
            decoded,
            response.statusCode,
            redactValues,
            redactPanelPaths: true,
          ),
          statusCode: response.statusCode,
          path: uri.path,
          data: _errorMetadata(
            decoded,
            redactValues,
            includeTaskActionDetails: false,
            includeOnlineScriptDetails: false,
            includeScriptFileDetails: true,
            includeDependencyDetails: false,
          ),
        );
      }
      if (text.isEmpty) {
        throw PanelApiException(
          '面板返回空响应',
          statusCode: response.statusCode,
          path: uri.path,
        );
      }
      return decoded;
    } on TimeoutException {
      throw PanelApiException('连接面板超时', path: uri.path);
    } on SocketException {
      throw PanelApiException('无法连接到面板，请检查地址和网络', path: uri.path);
    } on http.ClientException {
      throw PanelApiException('面板连接失败，请检查地址和网络', path: uri.path);
    }
  }

  Future<Object?> _sendJson(
    String method,
    String path, {
    Object? body,
    bool sendCsrf = true,
    List<String> redactValues = const [],
    bool setup = false,
    String? expectedInstallation,
    String? recoveryRestoreId,
    void Function()? beforeSend,
    void Function()? beforeAcceptResponse,
    void Function()? onDispatch,
  }) async {
    final uri = _apiUri(path);
    if (recoveryRestoreId != null) {
      _checkRecoveryRequest(method, path, recoveryRestoreId, body);
    }
    final generation = _mutationGeneration;
    final sessionGeneration = _sessionGeneration;
    final guardedResponse =
        recoveryRestoreId != null ||
        RegExp(
          r'^/api/about/native/(?:source-jobs|control-requests|time-requests)(?:/|$)',
        ).hasMatch(Uri.parse(path).path) ||
        RegExp(
          r'^/api/scripts/(?:pull(?:/|$)|repo-pull(?:/|$)|import(?:/|$)|transfer-action-|debug-runs(?:/|$)|debug-requests/|debug-action-)',
        ).hasMatch(Uri.parse(path).path) ||
        RegExp(
          r'^/api/online-scripts/(?:source(?:$|/)|source-action-|refresh(?:$|[/-])|task-action-|import-tasks(?:/|[/-])|task-link(?:/|[/-])|install(?:$|[/-])|log/|install-history(?:$|/))',
        ).hasMatch(Uri.parse(path).path) ||
        RegExp(
          r'^/api/(?:deps/|runtime/status$|install/runtime/)',
        ).hasMatch(Uri.parse(path).path) ||
        RegExp(r'^/api/logs/cleanup(?:/|$)').hasMatch(Uri.parse(path).path) ||
        Uri.parse(path).path.startsWith('/api/config/') ||
        RegExp(
          r'^/api/backup/native/(?:action-|preflight-action-|restore-action-|followup-action-|maintenance-action-|directory-maintenance(?:/|$)|dependency-maintenance(?:/|$)|restore-maintenance(?:/|$)|preflights(?:/|$)|restores(?:/|$)|jobs(?:/|$)|files/delete$)',
        ).hasMatch(Uri.parse(path).path);
    void checkResponse() {
      _checkSessionResponse(sessionGeneration);
      if (guardedResponse &&
          (generation != _mutationGeneration || !_mutationDispatchEnabled)) {
        throw const PanelApiException('页面状态已变化，已忽略迟到响应');
      }
      beforeAcceptResponse?.call();
    }

    if (recoveryRestoreId != null) checkResponse();
    beforeSend?.call();
    final requestedKind = _actionKind(method, path, body);
    if (const {
          'script_transfer',
          'environment',
          'log_cleanup',
          'backup',
          'backup_preflight',
          'backup_restore',
          'backup_followup',
          'backup_maintenance',
          'source_job',
          'panel_control',
          'panel_time',
          'script_debug',
          'online_script_source',
          'online_script_task',
          'online_script_install',
        }.contains(requestedKind) &&
        actionStore == null) {
      throw const PanelApiException('无法保存操作记录，未提交操作');
    }
    final kind = actionStore == null ? null : requestedKind;
    if (kind != null) {
      if (_closed || !_mutationDispatchEnabled) {
        throw const PanelApiException('页面已离开前台，未提交操作');
      }
      expectedInstallation = await _recordAction(
        kind,
        body,
        expectedInstallation: expectedInstallation,
        recoveryRestoreId: recoveryRestoreId,
        beforePersist:
            const {
              'config_save',
              'config_apply',
              'script_transfer',
              'environment',
              'log_cleanup',
              'backup',
              'backup_preflight',
              'backup_restore',
              'backup_followup',
              'backup_maintenance',
              'source_job',
              'panel_control',
              'panel_time',
              'script_debug',
              'online_script_source',
              'online_script_task',
              'online_script_install',
            }.contains(kind)
            ? () {
                _checkSessionResponse(sessionGeneration);
                if (generation != _mutationGeneration ||
                    !_mutationDispatchEnabled) {
                  throw const PanelApiException('页面状态已变化，未提交操作');
                }
                beforeSend?.call();
              }
            : null,
      );
      if (_closed ||
          !_mutationDispatchEnabled ||
          generation != _mutationGeneration) {
        throw const PanelApiException('页面状态已变化，操作记录已保留，未提交操作');
      }
    }
    beforeSend?.call();
    _checkSessionResponse(sessionGeneration);
    final request = http.Request(method, uri)
      ..headers.addAll({
        'Accept': 'application/json',
        'X-Requested-With': 'FLS-APP',
      });
    if (setup) request.followRedirects = false;
    if (recoveryRestoreId != null) {
      request.headers['X-FLS-Recovery-Restore'] = recoveryRestoreId;
      request.followRedirects = false;
    }
    if (expectedInstallation != null) {
      if (!PanelActionRecord.validId(expectedInstallation)) {
        throw const PanelApiException('操作记录安装身份无效');
      }
      request.headers['X-FLS-Installation'] = expectedInstallation;
      request.followRedirects = false;
    }
    final cookie = setup ? _setupCookie : _sessionCookie;
    final csrf = setup ? _setupCsrfToken : _csrfToken;
    if (cookie != null) request.headers['Cookie'] = cookie;
    if (method != 'GET' && sendCsrf && csrf != null) {
      request.headers['X-CSRF-Token'] = csrf;
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(body);
    }

    try {
      onDispatch?.call();
      final response = await _client.send(request).timeout(requestTimeout);
      checkResponse();
      final newCookie = _sessionCookieFromHeader(
        response.headers['set-cookie'],
      );

      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(requestTimeout)) {
        if (bytes.length + chunk.length > maxResponseBytes) {
          throw PanelApiException(
            '面板响应超过 ${maxResponseBytes ~/ (1024 * 1024)} MB 限制',
            statusCode: response.statusCode,
            path: uri.path,
          );
        }
        bytes.addAll(chunk);
      }
      checkResponse();
      final text = utf8.decode(bytes, allowMalformed: true).trim();
      final decoded = text.isEmpty
          ? null
          : _decodeJson(text, response.statusCode, uri.path);
      if (newCookie != null) {
        if (setup) {
          _setupCookie = newCookie;
        } else {
          _sessionCookie = newCookie;
        }
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final errorRedactValues = [
          ...redactValues,
          if (Uri.parse(path).path.startsWith('/api/config/') && body is Map)
            ..._configRedactValues(body),
          if (Uri.parse(path).path.startsWith('/api/proxy/') && body is Map)
            ..._proxyRedactValues(body),
          if (Uri.parse(path).path.startsWith('/api/notify/') &&
              body is Map &&
              body['credentials'] is Map)
            for (final intent in (body['credentials'] as Map).values)
              if (intent is Map && intent['value'] is String)
                intent['value'] as String,
          if (uri.path.startsWith('/api/env/') && body is Map)
            for (final key in ['value', 'env_text'])
              if (body[key] is String) body[key] as String,
          if (_isTaskConfigPath(Uri.parse(path).path) &&
              body is Map &&
              body['content'] is String)
            body['content'] as String,
          if (cookie != null) cookie.split('=').last,
        ];
        throw PanelApiException(
          _errorMessage(
            decoded,
            response.statusCode,
            errorRedactValues,
            redactPanelPaths: _isSensitivePanelPath(Uri.parse(path).path),
          ),
          statusCode: response.statusCode,
          path: uri.path,
          data: _errorMetadata(
            decoded,
            errorRedactValues,
            onlineTaskRequestId:
                requestedKind == 'online_script_task' &&
                    !const {401, 403}.contains(response.statusCode)
                ? (body as Map)['request_id'] as String
                : null,
            onlineInstallRequestId:
                requestedKind == 'online_script_install' &&
                    !const {401, 403}.contains(response.statusCode)
                ? (body as Map)['request_id'] as String
                : null,
            includeTaskActionDetails: _isTaskActionPath(Uri.parse(path).path),
            includeOnlineScriptDetails: _isOnlineScriptPath(
              Uri.parse(path).path,
            ),
            includeScriptFileDetails: _isScriptFilePath(Uri.parse(path).path),
            includeDependencyDetails: _isDependencyPath(Uri.parse(path).path),
            includeEnvironmentDetails: uri.path.startsWith('/api/env/'),
            includeConfigDetails: Uri.parse(
              path,
            ).path.startsWith('/api/config/'),
            includeProxyDetails: Uri.parse(path).path.startsWith('/api/proxy/'),
            includeNotifyDetails: Uri.parse(
              path,
            ).path.startsWith('/api/notify/'),
            includeTaskConfigDetails: _isTaskConfigPath(Uri.parse(path).path),
          ),
        );
      }
      if (text.isEmpty && response.statusCode != 204) {
        throw PanelApiException(
          '面板返回空响应',
          statusCode: response.statusCode,
          path: uri.path,
        );
      }
      if (decoded is Map<String, dynamic> &&
          decoded['csrf_token'] is String &&
          (decoded['csrf_token'] as String).isNotEmpty) {
        if (setup) {
          _setupCsrfToken = decoded['csrf_token'] as String;
        } else {
          _csrfToken = decoded['csrf_token'] as String;
        }
      }
      return decoded;
    } on TimeoutException {
      throw PanelApiException('连接面板超时', path: uri.path);
    } on SocketException {
      throw PanelApiException('无法连接到面板，请检查地址和网络', path: uri.path);
    } on http.ClientException {
      throw PanelApiException('面板连接失败，请检查地址和网络', path: uri.path);
    }
  }

  void _checkSessionResponse(int generation) {
    if (_closed || generation != _sessionGeneration) {
      throw const PanelApiException('面板会话已变化，已忽略迟到响应');
    }
  }

  void _checkRecoveryRequest(
    String method,
    String path,
    String restoreId,
    Object? body,
  ) {
    final uri = Uri.parse(path);
    final route = uri.path;
    final readable =
        const {
          '/api/about/native/installation',
          '/api/backup/native/capabilities',
          '/api/backup/native/restore-action-capabilities',
          '/api/backup/native/maintenance-action-capabilities',
          '/api/backup/native/restores',
          '/api/backup/native/directory-maintenance',
        }.contains(route) ||
        route == '/api/backup/native/restores/$restoreId' ||
        route == '/api/backup/native/directory-maintenance/$restoreId' ||
        RegExp(
          r'^/api/backup/native/(?:restore|maintenance)-action-requests/[a-f0-9]{32}$',
        ).hasMatch(route);
    final writable =
        route == '/api/backup/native/restores/$restoreId/recover-directories' ||
        route ==
            '/api/backup/native/directory-maintenance/$restoreId/recover' ||
        route == '/api/backup/native/directory-maintenance/$restoreId/finalize';
    if (!PanelActionRecord.validId(restoreId) ||
        uri.queryParameters.containsKey('token') ||
        !(method == 'GET' && readable ||
            method == 'POST' &&
                writable &&
                body is Map &&
                body['record_result'] == true &&
                body['confirm'] == true &&
                body['request_id'] is String &&
                PanelActionRecord.validId(body['request_id'] as String) &&
                body['request_id'] != restoreId)) {
      throw const PanelApiException('恢复请求范围无效，未发送请求');
    }
  }

  String? _sessionCookieFromHeader(String? header) {
    if (header == null || header.isEmpty) return null;
    final pair = header.split(';').first.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]+=[^;\r\n]+$').hasMatch(pair)) return null;
    return pair;
  }

  List<String> _proxyRedactValues(Map body) {
    final credentials = body['credentials'];
    final settings = body['settings'];
    return [
      if (body['draft'] is Map) ..._proxyRedactValues(body['draft'] as Map),
      if (credentials is Map)
        for (final key in const ['username', 'password'])
          if (credentials[key] is String) credentials[key] as String,
      if (settings is Map && settings['url'] is String)
        settings['url'] as String,
    ];
  }

  List<String> _configRedactValues(Map body) {
    final values = <String>[];
    final credentials = body['credentials'];
    if (credentials is Map) {
      for (final key in const ['admin_token', 'totp_secret', 'totp_code']) {
        final value = credentials[key];
        if (value is String && value.isNotEmpty) values.add(value);
      }
    }
    final settings = body['settings'];
    if (settings is Map) {
      final source = settings['online_script_source'];
      if (source is String && source.isNotEmpty) values.add(source);
    }
    return values;
  }

  Object? _decodeJson(String text, int statusCode, String path) {
    try {
      return jsonDecode(text);
    } on FormatException {
      if (statusCode < 200 || statusCode >= 300) return null;
      throw PanelApiException(
        '面板返回了无效 JSON',
        statusCode: statusCode,
        path: path,
      );
    }
  }

  String _errorMessage(
    Object? payload,
    int statusCode,
    List<String> redactValues, {
    required bool redactPanelPaths,
  }) {
    if (payload is Map<String, dynamic>) {
      final identityError = switch (payload['error_code']) {
        'installation_changed' => '此地址的面板安装身份已变化，请重新连接并核对原操作',
        'installation_unavailable' => '面板安装身份无法核对，请先检查面板状态',
        'invalid_installation' => '面板安装身份无效',
        'action_receipt_unavailable' => '原回执无法读取，操作结果仍未知',
        _ => null,
      };
      if (identityError != null) return identityError;
      final rawMessage =
          (payload['msg'] ?? payload['error'] ?? payload['message'])
              ?.toString()
              .trim();
      if (rawMessage != null && rawMessage.isNotEmpty) {
        var message = _redactText(rawMessage, redactValues);
        if (redactPanelPaths) message = _redactPanelPaths(message);
        return message;
      }
    }
    return switch (statusCode) {
      401 => '面板会话已过期或需要安全验证',
      403 => '面板拒绝了此请求，请检查账号权限',
      _ => '面板请求失败：HTTP $statusCode',
    };
  }

  Map<String, dynamic>? _errorMetadata(
    Object? payload,
    List<String> redactValues, {
    required bool includeTaskActionDetails,
    required bool includeOnlineScriptDetails,
    required bool includeScriptFileDetails,
    required bool includeDependencyDetails,
    bool includeEnvironmentDetails = false,
    bool includeConfigDetails = false,
    bool includeProxyDetails = false,
    bool includeNotifyDetails = false,
    bool includeTaskConfigDetails = false,
    String? onlineTaskRequestId,
    String? onlineInstallRequestId,
  }) {
    if (payload is! Map<String, dynamic>) return null;
    Map<String, dynamic>? taskReceipt;
    if (onlineTaskRequestId != null) {
      try {
        PanelOnlineTaskReceipt.fromJson(
          payload['receipt'],
          onlineTaskRequestId,
        );
        taskReceipt = Map<String, dynamic>.unmodifiable(
          payload['receipt'] as Map,
        );
      } on FormatException {
        // Error metadata must not retain unverified server fields.
      }
    }
    if (onlineInstallRequestId != null) {
      try {
        PanelOnlineInstallReceipt.fromJson(
          payload['receipt'],
          onlineInstallRequestId,
        );
        taskReceipt = Map<String, dynamic>.unmodifiable(
          payload['receipt'] as Map,
        );
      } on FormatException {
        // Error metadata must not retain unverified server fields.
      }
    }
    if (payload['code'] == 'panel_storage_busy') {
      return {'code': 'panel_storage_busy', 'receipt': ?taskReceipt};
    }
    if (includeTaskConfigDetails) {
      return {
        if (payload['saved'] is bool) 'saved': payload['saved'],
        if (const {
          'revision_conflict',
          'task_not_found',
          'config_path_missing',
          'rename_pending',
          'invalid_config_path',
          'file_too_large',
          'invalid_request',
          'not_utf8_text',
          'save_failed',
          'request_unknown',
          'request_unavailable',
          'request_mismatch',
          'storage_unavailable',
        }.contains(payload['code']))
          'code': payload['code'],
      };
    }
    if (includeProxyDetails || includeNotifyDetails) {
      final result = <String, dynamic>{
        for (final key in const [
          'resolved',
          'conflict',
          'confirm_required',
          'accepted',
        ])
          if (payload[key] is bool) key: payload[key],
        if (payload.containsKey('saved') &&
            (payload['saved'] == null || payload['saved'] is bool))
          'saved': payload['saved'],
        if (payload['request_id'] is String &&
            RegExp(r'^[a-f0-9]{32}$').hasMatch(payload['request_id'] as String))
          'request_id': payload['request_id'],
        if (payload['reference_count'] is int &&
            (payload['reference_count'] as int) >= 0)
          'reference_count': payload['reference_count'],
      };
      final references = payload['references'];
      if (references is List) {
        result['references'] = [
          for (final item in references.take(50))
            if (item is Map &&
                item['id'] is String &&
                (item['id'] as String).length <= 200 &&
                item['name'] is String &&
                (item['name'] as String).length <= 200)
              {
                'id': item['id'],
                'name': _redactText(item['name'] as String, redactValues),
              },
        ];
      }
      return result;
    }
    final metadata = <String, dynamic>{'receipt': ?taskReceipt};
    final keys = <String>['saved', 'reload_required'];
    if (includeConfigDetails) {
      keys.addAll(const [
        'request_id',
        'conflict',
        'reauth_required',
        'apply_status',
        'state',
        'revision',
      ]);
    }
    if (includeEnvironmentDetails) {
      keys.addAll(const [
        'resolved',
        'request_id',
        'action',
        'conflict',
        'confirm_required',
        'changed_count',
        'skipped_count',
      ]);
    }
    if (includeTaskActionDetails) {
      keys.addAll(const [
        'action',
        'request_id',
        'msg',
        'count',
        'updated_count',
        'deleted_count',
        'submitted_count',
        'stopped_count',
        'failed_count',
        'skipped_count',
        'copied_count',
        'target_collection',
      ]);
    }
    if (includeOnlineScriptDetails) {
      keys.addAll(const [
        'confirm_required',
        'target_exists',
        'request_id',
        'install_id',
        'running',
        'accepted',
        'retry_allowed',
        'active',
        'receipt_missing',
        'receipt_confirmation_required',
        'scheduler_reload_required',
        'confirmation_stale',
        'cache_published',
        'replayed',
        'code',
        'state',
        'status',
        'phase',
        'msg',
      ]);
    }
    if (includeScriptFileDetails) {
      keys.addAll(const ['code', 'msg', 'replayed']);
    }
    if (includeDependencyDetails) {
      keys.addAll(const [
        'ok',
        'request_id',
        'install_id',
        'original_id',
        'kind',
        'operation',
        'package',
        'retry_of',
        'retried_by',
        'status',
        'status_label',
        'running',
        'returncode',
        'error',
        'msg',
        'receipt_pending',
        'retry_confirmation_required',
        'retry_available',
        'recovery_available',
        'confirmation_required',
        'cancel_status',
        'cancel_status_label',
        'cancel_request_id',
        'cancel_error',
      ]);
    }
    for (final key in keys) {
      final value = payload[key];
      if (value is bool || value is String || value is num) {
        if (includeOnlineScriptDetails &&
            value is String &&
            const {'request_id', 'install_id'}.contains(key) &&
            !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(value)) {
          continue;
        }
        if (includeOnlineScriptDetails &&
            value is String &&
            key == 'state' &&
            !const {
              'prepared',
              'running',
              'failed',
              'unknown',
              'completed',
              'scheduler_pending',
            }.contains(value)) {
          continue;
        }
        if (includeOnlineScriptDetails &&
            value is String &&
            key == 'code' &&
            !const {
              'revision_conflict',
              'snapshot_changed',
              'offset_out_of_range',
            }.contains(value)) {
          continue;
        }
        if (includeScriptFileDetails &&
            value is String &&
            key == 'code' &&
            !const {
              'revision_conflict',
              'references_ack_required',
              'script_busy_or_recovery_required',
              'delete_result_unknown',
              'too_many_references',
              'not_file',
              'rename_revision_conflict',
              'rename_recovery_required',
              'rename_conflict',
              'rename_result_unknown',
              'operation_conflict',
              'rename_failed',
              'invalid_url',
              'invalid_request_id',
              'invalid_file_count',
              'invalid_fields',
              'missing_file',
              'upload_staging_failed',
              'worker_start_failed',
              'invalid_path',
              'invalid_parent',
              'invalid_proxy',
              'target_exists',
              'request_id_conflict',
              'too_many_active_jobs',
              'history_unavailable',
              'job_persistence_failed',
              'invalid_job_id',
              'not_found',
              'invalid_limit',
              'too_large',
              'path_changed',
              'download_failed',
              'worker_interrupted',
              'state_unknown',
              'not_cancellable',
            }.contains(value)) {
          continue;
        }
        if (includeDependencyDetails && value is String) {
          if (const {
                'request_id',
                'install_id',
                'original_id',
                'retry_of',
                'retried_by',
                'cancel_request_id',
              }.contains(key) &&
              !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(value)) {
            continue;
          }
          if (key == 'kind' &&
              !const {'dependency', 'runtime'}.contains(value)) {
            continue;
          }
          if (key == 'operation' &&
              !const {'install', 'uninstall'}.contains(value)) {
            continue;
          }
          if (key == 'status' &&
              !const {
                'prepared',
                'running',
                'succeeded',
                'failed',
                'unknown',
                'cancelled',
                'missing',
                'start_failed',
                'unreadable',
                'original_running',
                'not_started',
              }.contains(value)) {
            continue;
          }
          if (key == 'cancel_status' &&
              !const {
                '',
                'requested',
                'cancelled',
                'completed',
                'failed',
                'unknown',
              }.contains(value)) {
            continue;
          }
        }
        var safeValue = value;
        if (value is String &&
            const {
              'msg',
              'status',
              'phase',
              'error',
              'status_label',
              'cancel_status_label',
              'cancel_error',
              'package',
            }.contains(key)) {
          safeValue = _redactText(value, redactValues);
          if (includeOnlineScriptDetails && key == 'msg') {
            safeValue = _redactPanelPaths(safeValue as String);
          }
          if (includeDependencyDetails &&
              const {'msg', 'error', 'cancel_error'}.contains(key)) {
            safeValue = _redactPanelPaths(safeValue as String);
          }
        }
        metadata[key] = safeValue;
      }
    }
    final expectedCollections = payload['expected_collections'];
    if (includeTaskActionDetails &&
        expectedCollections is Map &&
        expectedCollections.keys.every((key) => key is String) &&
        expectedCollections.values.every((value) => value is String)) {
      metadata['expected_collections'] = Map<String, String>.unmodifiable(
        expectedCollections.cast<String, String>(),
      );
    }
    final currentFile = payload['current'];
    if (includeScriptFileDetails &&
        currentFile is Map<String, dynamic> &&
        currentFile['path'] is String &&
        currentFile['name'] is String &&
        currentFile['content'] is String &&
        currentFile['revision'] is String &&
        utf8.encode(currentFile['content'] as String).length <=
            2 * 1024 * 1024 &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(currentFile['revision'] as String)) {
      final relativePath = currentFile['path'] as String;
      if (relativePath.isNotEmpty &&
          !relativePath.startsWith('/') &&
          !relativePath.contains('\\') &&
          !relativePath.contains('\u0000') &&
          relativePath.split('/').last == currentFile['name'] &&
          !relativePath
              .split('/')
              .any((part) => part == '.' || part == '..' || part.isEmpty)) {
        metadata['current'] = Map<String, dynamic>.unmodifiable({
          'path': relativePath,
          if (currentFile['name'] is String) 'name': currentFile['name'],
          'content': currentFile['content'],
          'revision': currentFile['revision'],
          if (currentFile['size_bytes'] is num)
            'size_bytes': currentFile['size_bytes'],
          if (currentFile['modified_at'] is String)
            'modified_at': currentFile['modified_at'],
        });
      }
    }
    if (includeScriptFileDetails) {
      final preview = payload['preview'];
      if (preview is Map<String, dynamic> &&
          _safeRenamePath(preview['source']) &&
          _safeRenamePath(preview['destination']) &&
          preview['revision'] is String &&
          RegExp(r'^[0-9a-f]{64}$').hasMatch(preview['revision'] as String)) {
        final references = preview['references'];
        if (references is List && references.length <= 200) {
          final safeReferences = <Map<String, dynamic>>[];
          var valid = true;
          for (final reference in references) {
            if (reference is! Map<String, dynamic> ||
                reference['id'] is! String ||
                reference['name'] is! String ||
                reference['manual'] is! bool ||
                !_safeRenameValues(reference['before']) ||
                !_safeRenameValues(reference['after'])) {
              valid = false;
              break;
            }
            safeReferences.add({
              'id': reference['id'],
              'name': _redactText(reference['name'] as String, redactValues),
              'manual': reference['manual'],
              'before': _safeRenameValueMap(
                reference['before'] as Map<String, dynamic>,
                redactValues,
              ),
              'after': _safeRenameValueMap(
                reference['after'] as Map<String, dynamic>,
                redactValues,
              ),
            });
          }
          if (valid) {
            metadata['preview'] = {
              'source': preview['source'],
              'destination': preview['destination'],
              'revision': preview['revision'],
              'references': List.unmodifiable(safeReferences),
            };
          }
        }
      }
      if (preview is Map<String, dynamic> &&
          _safeRenamePath(preview['path']) &&
          preview['kind'] == 'file' &&
          preview['revision'] is String &&
          RegExp(r'^[0-9a-f]{64}$').hasMatch(preview['revision'] as String) &&
          preview['size_bytes'] is num &&
          (preview['size_bytes'] as num) >= 0 &&
          preview['modified_at'] is String &&
          preview['references'] is List &&
          (preview['references'] as List).length <= 200) {
        final references = <Map<String, dynamic>>[];
        var valid = true;
        for (final reference in preview['references'] as List) {
          if (reference is! Map<String, dynamic> ||
              reference['task_id'] is! String ||
              (reference['task_id'] as String).length > 128 ||
              reference['task_name'] is! String ||
              (reference['task_name'] as String).length > 160 ||
              reference['fields'] is! List) {
            valid = false;
            break;
          }
          final fields = (reference['fields'] as List).cast<Object?>();
          if (fields.isEmpty ||
              fields.any(
                (field) =>
                    field is! String ||
                    !const {'command', 'config_path'}.contains(field),
              )) {
            valid = false;
            break;
          }
          references.add({
            'task_id': reference['task_id'],
            'task_name': _redactText(
              reference['task_name'] as String,
              redactValues,
            ),
            'fields': List<String>.unmodifiable(fields.cast<String>()),
          });
        }
        if (valid) {
          metadata['preview'] = {
            'path': preview['path'],
            'kind': 'file',
            'revision': preview['revision'],
            'size_bytes': preview['size_bytes'],
            'modified_at': preview['modified_at'],
            'references': List.unmodifiable(references),
          };
        }
      }
      final operation = payload['operation'];
      if (operation is Map<String, dynamic> &&
          operation['id'] is String &&
          RegExp(r'^[0-9a-f]{32}$').hasMatch(operation['id'] as String) &&
          _safeRenamePath(operation['source']) &&
          _safeRenamePath(operation['destination']) &&
          operation['status'] is String &&
          operation['finished'] is bool) {
        final actual = operation['actual'];
        if (actual is Map<String, dynamic> &&
            actual['source_exists'] is bool &&
            actual['destination_exists'] is bool &&
            actual['tasks'] is List &&
            (actual['tasks'] as List).length <= 200) {
          final safeTasks = <Map<String, String>>[];
          var valid = true;
          for (final task in actual['tasks'] as List) {
            if (task is! Map<String, dynamic> ||
                task['task_id'] is! String ||
                task['state'] is! String ||
                !const {
                  'missing',
                  'updated',
                  'unchanged',
                  'conflict',
                }.contains(task['state'])) {
              valid = false;
              break;
            }
            safeTasks.add({
              'task_id': task['task_id'] as String,
              'state': task['state'] as String,
            });
          }
          if (valid) {
            metadata['operation'] = {
              'id': operation['id'],
              'source': operation['source'],
              'destination': operation['destination'],
              'status': operation['status'],
              'finished': operation['finished'],
              'actual': {
                'source_exists': actual['source_exists'],
                'destination_exists': actual['destination_exists'],
                'tasks': List.unmodifiable(safeTasks),
              },
            };
          }
        }
      }
    }
    for (final key
        in includeTaskActionDetails
            ? const [
                'completed_ids',
                'retry_ids',
                'unknown_ids',
                'created_ids',
                'stopped_ids',
                'missing_ids',
              ]
            : const <String>[]) {
      final value = payload[key];
      if (value is List && value.every((item) => item is String)) {
        metadata[key] = List<String>.unmodifiable(value.cast<String>());
      }
    }
    final results = payload['results'];
    if (includeTaskActionDetails &&
        results is List &&
        results.every((item) => item is Map)) {
      metadata['results'] = results
          .whereType<Map>()
          .map((item) {
            final row = Map<String, dynamic>.from(item);
            return Map<String, dynamic>.fromEntries(
              row.entries
                  .where(
                    (entry) =>
                        const {'task_id', 'status', 'msg'}.contains(entry.key),
                  )
                  .map(
                    (entry) => MapEntry(
                      entry.key,
                      entry.key == 'msg' && entry.value is String
                          ? _redactText(entry.value as String, redactValues)
                          : entry.value,
                    ),
                  ),
            );
          })
          .toList(growable: false);
    }
    return metadata.isEmpty ? null : metadata;
  }

  bool _isTaskActionPath(String path) =>
      path == '/api/task/bulk-action' ||
      path.startsWith('/api/task/action/') ||
      path.startsWith('/api/collection/add-task/');

  bool _isOnlineScriptPath(String path) =>
      path.startsWith('/api/online-scripts/');

  bool _isDependencyPath(String path) =>
      path.startsWith('/api/deps/') ||
      path.startsWith('/api/runtime/') ||
      path.startsWith('/api/install/runtime/');

  bool _isSensitivePanelPath(String path) =>
      _isOnlineScriptPath(path) ||
      _isScriptFilePath(path) ||
      _isDependencyPath(path) ||
      _isTaskConfigPath(path) ||
      path.startsWith('/api/notify/');

  bool _isTaskConfigPath(String path) => RegExp(
    r'^/api/tasks/[^/]+/config-file(?:/requests/[^/]+)?$',
  ).hasMatch(path);

  bool _isScriptFilePath(String path) =>
      path == '/api/scripts/file' ||
      path.startsWith('/api/scripts/pull') ||
      path.startsWith('/api/scripts/import') ||
      path.startsWith('/api/scripts/repo-pull') ||
      path.startsWith('/api/scripts/debug') ||
      path.startsWith('/api/scripts/rename') ||
      path.startsWith('/api/scripts/delete/');

  bool _safeRenamePath(Object? value) =>
      value is String &&
      value.isNotEmpty &&
      !value.startsWith('/') &&
      !value.contains('\\') &&
      !value.contains('\u0000') &&
      value
          .split('/')
          .every((part) => part.isNotEmpty && part != '.' && part != '..');

  bool _safeRenameValues(Object? value) =>
      value is Map<String, dynamic> &&
      value.length == 2 &&
      value['command'] is String &&
      value['config_path'] is String &&
      (value['command'] as String).length <= 64 * 1024 &&
      (value['config_path'] as String).length <= 4096;

  Map<String, String> _safeRenameValueMap(
    Map<String, dynamic> value,
    List<String> redactValues,
  ) => {
    'command': _redactPanelPaths(
      _redactText(value['command'] as String, redactValues),
    ),
    'config_path': _redactPanelPaths(
      _redactText(value['config_path'] as String, redactValues),
    ),
  };

  String _redactText(String text, List<String> values) {
    var result = text;
    for (final value in values.where((value) => value.isNotEmpty)) {
      result = result.replaceAll(value, '[已隐藏]');
    }
    result = result
        .replaceAllMapped(
          RegExp(r'(https?://)[^/\s:@]+(?::[^/\s@]*)?@', caseSensitive: false),
          (match) => '${match[1]}[已隐藏]@',
        )
        .replaceAllMapped(
          RegExp(
            r'''(["']?(?:access[_-]?token|refresh[_-]?token|token|api[_-]?key|key|secret|password|passwd|pwd|cookie)["']\s*:\s*["']?)([^"'\s,}]+)(["']?)''',
            caseSensitive: false,
          ),
          (match) => '${match[1]}[已隐藏]${match[3]}',
        )
        .replaceAllMapped(
          RegExp(
            r'''([?&](?:access[_-]?token|refresh[_-]?token|token|api[_-]?key|key|secret|password|passwd|pwd|authorization|cookie)=)[^&#\s<>"']+''',
            caseSensitive: false,
          ),
          (match) => '${match[1]}[已隐藏]',
        )
        .replaceAllMapped(
          RegExp(
            r'(authorization\s*:\s*bearer\s+)[A-Za-z0-9._~+/=-]+',
            caseSensitive: false,
          ),
          (match) => '${match[1]}[已隐藏]',
        )
        .replaceAllMapped(
          RegExp(
            r'''((?:access[_-]?token|refresh[_-]?token|token|api[_-]?key|key|secret|password|passwd|pwd|cookie)\s*[:=]\s*)[^\s,;&<>"']+''',
            caseSensitive: false,
          ),
          (match) => '${match[1]}[已隐藏]',
        );
    return result.length <= 500 ? result : '${result.substring(0, 500)}…';
  }

  String _redactPanelPaths(String text) => text
      .replaceAll(
        RegExp(r'/(?:data|home|srv|opt|var|tmp|root|storage|mnt)/[^\s,，。;；]+'),
        '[面板路径]',
      )
      .replaceAll(RegExp(r'[A-Za-z]:\\[^\s,，。;；]+'), '[面板路径]');

  Uri _apiUri(String path) {
    final relative = Uri.tryParse(path);
    if (relative == null ||
        relative.hasScheme ||
        relative.hasAuthority ||
        relative.hasFragment ||
        !relative.path.startsWith('/api/') ||
        relative.pathSegments.contains('..')) {
      throw ArgumentError.value(path, 'path', '只允许请求同一面板的 /api/ 接口');
    }
    final basePath = _baseUri.path.replaceFirst(RegExp(r'/+$'), '');
    return _baseUri.replace(
      path: '$basePath${relative.path}',
      query: relative.hasQuery ? relative.query : null,
      fragment: null,
    );
  }

  static Uri _parseBaseUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError.value(value, 'baseUrl', '面板地址无效');
    }
    return uri;
  }

  void close() {
    _closed = true;
    _mutationGeneration++;
    if (_ownsClient) _client.close();
  }
}
