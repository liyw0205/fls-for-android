import 'dart:math';

import '../models/panel_config.dart';
import 'panel_action_recovery.dart';
import 'panel_api_client.dart';

class PanelConfigManager {
  const PanelConfigManager(this._api);
  final PanelApiClient _api;

  static String newRequestId() => List.generate(
    16,
    (_) => Random.secure().nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

  Future<PanelConfigSettings> fetch({
    bool revealSource = false,
    void Function()? beforeAcceptResponse,
  }) async {
    final path = revealSource
        ? '/api/config/settings?reveal_source=1'
        : '/api/config/settings';
    try {
      return PanelConfigSettings.fromJson(
        await _api.getJson(path, beforeAcceptResponse: beforeAcceptResponse),
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelConfigResult> save({
    required String requestId,
    required String revision,
    required Map<String, Object?> settings,
    required Map<String, Object?> credentials,
    void Function()? beforeSend,
    void Function()? beforeAcceptResponse,
    void Function()? onDispatch,
  }) => _write(
    '/api/config/settings',
    {
      'request_id': requestId,
      'expected_revision': revision,
      'settings': settings,
      'credentials': credentials,
    },
    requestId,
    beforeSend: beforeSend,
    beforeAcceptResponse: beforeAcceptResponse,
    onDispatch: onDispatch,
  );

  Future<PanelConfigResult> apply({
    required String requestId,
    required String revision,
    void Function()? beforeSend,
    void Function()? beforeAcceptResponse,
    void Function()? onDispatch,
  }) => _write(
    '/api/config/apply',
    {'request_id': requestId, 'expected_revision': revision},
    requestId,
    beforeSend: beforeSend,
    beforeAcceptResponse: beforeAcceptResponse,
    onDispatch: onDispatch,
  );

  Future<PanelConfigResult> _write(
    String path,
    Map<String, Object?> body,
    String requestId, {
    void Function()? beforeSend,
    void Function()? beforeAcceptResponse,
    void Function()? onDispatch,
  }) async {
    _validateId(requestId);
    if (!RegExp(
      r'^[a-f0-9]{64}$',
    ).hasMatch(body['expected_revision'] as String)) {
      throw ArgumentError('配置版本无效');
    }
    try {
      return PanelConfigResult.fromJson(
        await _api.postJson(
          path,
          body,
          beforeSend: beforeSend,
          beforeAcceptResponse: beforeAcceptResponse,
          onDispatch: onDispatch,
        ),
        expectedId: requestId,
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<PanelConfigResult> status(
    String requestId, {
    void Function()? beforeAcceptResponse,
  }) async {
    beforeAcceptResponse?.call();
    _validateId(requestId);
    final store = _api.actionStore;
    if (store != null) {
      final records = await (() async {
        try {
          return await store.load(_api.panelId);
        } catch (_) {
          throw const PanelApiException('手机操作记录无法读取，未推断配置结果');
        }
      })();
      beforeAcceptResponse?.call();
      final matches = records
          .where(
            (record) =>
                {'config_save', 'config_apply'}.contains(record.kind) &&
                record.requestId == requestId,
          )
          .toList();
      if (matches.length > 1) {
        throw const PanelApiException('配置操作身份不唯一，请从原操作记录核对');
      }
      if (matches.isNotEmpty) {
        final receipt = await PanelActionRecoveryManager(
          _api,
          store,
        ).query(matches.single, beforeAcceptResponse: beforeAcceptResponse);
        return PanelConfigResult(
          requestId: requestId,
          saved: receipt.saved,
          applyStatus: receipt.applyStatus,
          state: receipt.state == 'recorded' ? 'completed' : 'unknown',
          revision: '',
          reauthRequired: receipt.reauthRequired,
        );
      }
    }
    final path = '/api/config/requests/$requestId';
    try {
      return PanelConfigResult.fromJson(
        await _api.getJson(path, beforeAcceptResponse: beforeAcceptResponse),
        expectedId: requestId,
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }

  Future<String> enrollTotp({
    void Function()? beforeSend,
    void Function()? beforeAcceptResponse,
  }) async {
    const path = '/api/config/totp/enrollment';
    final guard = _api.captureMutationDispatch();
    final payload = await _api.postJson(
      path,
      const {},
      beforeSend: () {
        guard();
        beforeSend?.call();
      },
      beforeAcceptResponse: beforeAcceptResponse,
    );
    if (payload is! Map<String, dynamic> ||
        payload['ok'] != true ||
        payload['secret'] is! String ||
        (payload['secret'] as String).isEmpty) {
      throw const PanelApiException('TOTP 设置响应格式无效', path: path);
    }
    return payload['secret'] as String;
  }

  static void _validateId(String requestId) {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(requestId)) {
      throw ArgumentError('配置提交标识无效');
    }
  }
}
