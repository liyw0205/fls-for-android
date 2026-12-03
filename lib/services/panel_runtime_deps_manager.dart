import 'dart:math';

import '../models/panel_environment.dart';
import 'panel_api_client.dart';
import 'panel_environment_actions.dart';

class PanelRuntimeDepsManager {
  PanelRuntimeDepsManager(this._api) : actions = PanelEnvironmentActions(_api);

  final PanelApiClient _api;
  final PanelEnvironmentActions actions;

  static String newRequestId() {
    final random = Random.secure();
    return List<int>.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<PanelDependencyPage> fetchPackages({
    String query = '',
    int page = 1,
    int limit = 50,
  }) async {
    if (query.length > 200 || page < 1 || limit < 1 || limit > 100) {
      throw ArgumentError('依赖搜索或分页参数无效');
    }
    final params = Uri(
      queryParameters: {'q': query, 'page': '$page', 'limit': '$limit'},
    ).query;
    final path = '/api/deps/packages?$params';
    try {
      return PanelDependencyPage.fromJson(await _api.getJson(path));
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: '/api/deps/packages');
    }
  }

  Future<PanelDependencyChecks> refreshCoreDependencies() async {
    const path = '/api/deps/refresh';
    try {
      return PanelDependencyChecks.fromJson(
        await _api.postJson(path, const {}),
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<List<PanelRuntime>> fetchRuntimes() async {
    const path = '/api/runtime/status';
    final payload = await _api.getJson(path);
    if (payload is! Map<String, dynamic> ||
        payload['ok'] != true ||
        payload['items'] is! List ||
        (payload['items'] as List).length > 100) {
      throw const PanelApiException('运行时列表响应格式无效', path: path);
    }
    try {
      return (payload['items'] as List)
          .map(PanelRuntime.fromJson)
          .toList(growable: false);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelInstallJob> installDependency(
    String name, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _start('/api/deps/install', {
    'name': _validatePackage(name),
    'request_id': _validateId(requestId),
  }, beforeDispatch: beforeDispatch);

  Future<PanelInstallJob> uninstallDependency(
    String name, {
    required String requestId,
    void Function()? beforeDispatch,
  }) => _start('/api/deps/uninstall', {
    'name': _validatePackage(name),
    'request_id': _validateId(requestId),
  }, beforeDispatch: beforeDispatch);

  Future<PanelInstallJob> installRuntime(
    String runtime, {
    required String requestId,
    void Function()? beforeDispatch,
  }) {
    if (!RegExp(r'^[a-z][a-z0-9_-]{0,31}$').hasMatch(runtime)) {
      throw ArgumentError.value(runtime, 'runtime');
    }
    final path = '/api/install/runtime/${Uri.encodeComponent(runtime)}';
    return _start(path, {
      'request_id': _validateId(requestId),
    }, beforeDispatch: beforeDispatch);
  }

  Future<PanelInstallJob> fetchInstall(
    String installId, {
    int lines = 600,
    String? expectedInstallation,
    void Function()? beforeAcceptResponse,
  }) async {
    _validateId(installId);
    if (lines < 1 || lines > 1200) throw ArgumentError.value(lines, 'lines');
    final path = '/api/deps/install-log/${_segment(installId)}?lines=$lines';
    PanelInstallJob readJob(Object? payload) {
      if (payload is! Map<String, dynamic>) {
        throw const FormatException('安装作业响应格式无效');
      }
      for (final key in const ['install_id', 'id', 'request_id']) {
        if (payload[key] != null && payload[key] != installId) {
          throw const FormatException('当前安装作业标识不匹配');
        }
      }
      // The log API identifies its job by the validated URL, not its payload.
      return PanelInstallJob.fromJson({...payload, 'install_id': installId});
    }

    try {
      return readJob(
        await _api.getJson(
          path,
          expectedInstallation: expectedInstallation,
          beforeAcceptResponse: beforeAcceptResponse,
        ),
      );
    } on PanelApiException catch (error) {
      final payload = error.data;
      if (error.statusCode == 503 && payload != null) {
        try {
          return readJob(payload);
        } on FormatException catch (error) {
          throw PanelApiException(error.message, path: '/api/deps/install-log');
        }
      }
      rethrow;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: '/api/deps/install-log');
    }
  }

  Future<PanelInstallHistory> fetchHistory({
    int limit = 50,
    String kind = '',
  }) async {
    if (limit < 1 ||
        limit > 100 ||
        (kind.isNotEmpty && !const {'dependency', 'runtime'}.contains(kind))) {
      throw ArgumentError('安装历史筛选参数无效');
    }
    final params = Uri(
      queryParameters: {'limit': '$limit', 'kind': kind},
    ).query;
    const base = '/api/deps/install-history';
    try {
      return PanelInstallHistory.fromJson(await _api.getJson('$base?$params'));
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: base);
    }
  }

  Future<PanelInstallJob> cancel(
    String installId,
    String requestId, {
    void Function()? beforeDispatch,
    String? expectedInstallation,
  }) async {
    _independentRequest(installId, requestId);
    await _writeJob(
      '/api/deps/install-cancel/${_segment(installId)}',
      {'request_id': _validateId(requestId)},
      beforeDispatch: beforeDispatch,
      expectedInstallation: expectedInstallation,
    );
    beforeDispatch?.call();
    return fetchInstall(
      installId,
      expectedInstallation: expectedInstallation,
      beforeAcceptResponse: beforeDispatch,
    );
  }

  Future<PanelInstallJob> fetchCancelStatus(
    String installId,
    String requestId, {
    String? expectedInstallation,
    void Function()? beforeAcceptResponse,
  }) => _readJob(
    '/api/deps/install-cancel/${_segment(installId)}/${_segment(requestId)}',
    expectedInstallation: expectedInstallation,
    beforeAcceptResponse: beforeAcceptResponse,
  );

  Future<PanelInstallJob> retry(
    String installId,
    String requestId, {
    void Function()? beforeDispatch,
    String? expectedInstallation,
  }) {
    _independentRequest(installId, requestId);
    return _writeJob(
      '/api/deps/install-retry/${_segment(installId)}',
      {'request_id': _validateId(requestId)},
      beforeDispatch: beforeDispatch,
      expectedInstallation: expectedInstallation,
    );
  }

  Future<PanelInstallJob> fetchRetryStatus(
    String installId,
    String requestId, {
    String? expectedInstallation,
    void Function()? beforeAcceptResponse,
  }) async {
    final path =
        '/api/deps/install-retry/${_segment(installId)}/${_segment(requestId)}';
    Object? payload;
    try {
      payload = await _api.getJson(
        path,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      );
    } on PanelApiException catch (error) {
      payload = error.data;
      if (payload == null) rethrow;
    }
    if (payload is Map<String, dynamic> &&
        payload['install_id'] is! String &&
        payload['original_id'] == installId) {
      beforeAcceptResponse?.call();
      return fetchInstall(
        installId,
        expectedInstallation: expectedInstallation,
        beforeAcceptResponse: beforeAcceptResponse,
      );
    }
    try {
      return PanelInstallJob.fromJson(payload);
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelInstallJob> confirmRetrySafety(
    String installId, {
    String? requestId,
    void Function()? beforeDispatch,
    String? expectedInstallation,
  }) async {
    final id = _validateId(installId);
    final confirmationId = requestId ?? newRequestId();
    _independentRequest(id, confirmationId);
    await _writeJob(
      '/api/deps/install-recovery-confirm/${_segment(id)}',
      {'request_id': confirmationId, 'confirm_not_running': true},
      beforeDispatch: beforeDispatch,
      expectedInstallation: expectedInstallation,
    );
    beforeDispatch?.call();
    return fetchInstall(
      id,
      expectedInstallation: expectedInstallation,
      beforeAcceptResponse: beforeDispatch,
    );
  }

  Future<PanelInstallJob> _start(
    String path,
    Map<String, Object?> body, {
    void Function()? beforeDispatch,
  }) => _writeJob(path, body, beforeDispatch: beforeDispatch);

  Future<PanelInstallJob> _writeJob(
    String path,
    Map<String, Object?> body, {
    void Function()? beforeDispatch,
    String? expectedInstallation,
  }) async {
    final guard = _api.captureMutationDispatch();
    void check() {
      guard();
      beforeDispatch?.call();
    }

    final recorded = await actions.prepare(
      body['request_id'] as String,
      beforeDispatch: check,
      expectedInstallation: expectedInstallation,
    );
    check();
    final legacyConfirmation =
        !recorded && path.startsWith('/api/deps/install-recovery-confirm/');
    try {
      return PanelInstallJob.fromJson(
        await _api.postJson(
          path,
          {
            ...body,
            if (recorded) 'record_result': true,
            if (legacyConfirmation) 'request_id': path.split('/').last,
          },
          expectedInstallation: expectedInstallation,
          beforeSend: check,
          beforeAcceptResponse: check,
          onDispatch: () =>
              actions.markDispatchAttempt(body['request_id'] as String),
        ),
      );
    } on PanelApiException catch (error) {
      if (recorded) rethrow;
      final payload = error.data;
      if (payload != null &&
          (payload['install_id'] is String || payload['status'] is String)) {
        return PanelInstallJob.fromJson(payload);
      }
      rethrow;
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelInstallJob> _readJob(
    String path, {
    String? expectedInstallation,
    void Function()? beforeAcceptResponse,
  }) async {
    try {
      return PanelInstallJob.fromJson(
        await _api.getJson(
          path,
          expectedInstallation: expectedInstallation,
          beforeAcceptResponse: beforeAcceptResponse,
        ),
      );
    } on FormatException catch (error) {
      throw PanelApiException(
        error.message,
        path: path.split('/').take(4).join('/'),
      );
    }
  }

  static String _validatePackage(String value) {
    final name = value.trim();
    if (name.isEmpty ||
        name.length > 200 ||
        name.startsWith('-') ||
        name.codeUnits.any((unit) => unit < 32 || unit == 127)) {
      throw ArgumentError.value(value, 'name', '依赖包名无效');
    }
    return name;
  }

  static String _validateId(String value) {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(value)) {
      throw ArgumentError.value(value, 'requestId');
    }
    return value;
  }

  static void _independentRequest(String installId, String requestId) {
    _validateId(installId);
    final validRequestId = RegExp(r'^[a-f0-9]{32}$').hasMatch(requestId);
    if (!validRequestId || requestId == installId) {
      throw ArgumentError.value(requestId, 'requestId', '操作需要独立标识');
    }
  }

  static String _segment(String value) =>
      Uri.encodeComponent(_validateId(value));
}
