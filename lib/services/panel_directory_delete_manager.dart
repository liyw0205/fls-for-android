import '../models/panel_directory_delete.dart';
import 'panel_action_store.dart';
import 'panel_api_client.dart';

class PanelDirectoryDeleteManager {
  PanelDirectoryDeleteManager(this.api);
  final PanelApiClient api;
  static const route = '/api/scripts/directory-delete';

  Future<String> installation() async {
    if (api.actionStore == null) {
      throw const PanelApiException('无法保存操作记录，未提交删除');
    }
    final id = await api.fetchInstallationIdentity();
    if (id == null) throw const PanelApiException('当前面板不支持目录删除，请升级 FLS');
    return id;
  }

  Future<void> _supported(String installationId) async {
    Object? payload;
    try {
      payload = await api.getJson(
        '$route/capabilities',
        expectedInstallation: installationId,
      );
    } on PanelApiException catch (error) {
      if (error.statusCode == 404) {
        throw const PanelApiException('当前面板不支持目录删除，请升级 FLS');
      }
      rethrow;
    }
    if (payload is! Map<String, dynamic> ||
        payload['ok'] != true ||
        payload['directory_delete'] is! int ||
        payload['directory_delete'] != 1) {
      throw const PanelApiException('目录删除能力响应无效，未提交操作');
    }
  }

  Future<PanelDirectoryDeletePreview> preview(
    String path,
    String installationId, {
    String? jobId,
  }) async {
    await _supported(installationId);
    final uri = jobId == null
        ? Uri(
            path: '$route/preview',
            queryParameters: {'path': path},
          ).toString()
        : '$route/jobs/${_id(jobId)}/remaining-preview';
    final payload = await api.getJson(
      uri,
      expectedInstallation: installationId,
    );
    try {
      final result = PanelDirectoryDeletePreview.fromJson(
        _payload(payload, 'preview'),
        jobId: jobId,
      );
      if (result.path != path) throw const FormatException('预览与目标目录不匹配');
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }

  Future<PanelDirectoryDeleteReceipt> submit(
    PanelDirectoryDeletePreview preview, {
    required String requestId,
    required String installationId,
    required bool confirmReferences,
    void Function()? beforeDispatch,
  }) async {
    final guard = api.captureMutationDispatch();
    void check() {
      guard();
      beforeDispatch?.call();
    }

    check();
    _id(requestId);
    if (api.actionStore == null) {
      throw const PanelApiException('无法保存操作记录，未提交删除');
    }
    if (preview.references.isNotEmpty && !confirmReferences) {
      throw const PanelApiException('请先确认关联任务影响');
    }
    if (preview.jobId == requestId) {
      throw const PanelApiException('继续删除需要新的操作标识');
    }
    await _supported(installationId);
    check();
    final payload = await api.postJson(
      preview.jobId == null ? route : '$route/jobs/${preview.jobId}/continue',
      {
        'request_id': requestId,
        if (preview.jobId == null) 'path': preview.path,
        'revision': preview.revision,
        'confirm_references': confirmReferences,
      },
      expectedInstallation: installationId,
      beforeSend: check,
    );
    try {
      final result = PanelDirectoryDeleteReceipt.fromJson(
        _payload(payload, 'receipt'),
        requestId,
      );
      if (result.jobId != (preview.jobId ?? requestId) ||
          result.action != (preview.jobId == null ? 'delete' : 'continue') ||
          result.total != preview.total) {
        throw const FormatException('删除响应与原请求不匹配');
      }
      return result;
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }

  Future<PanelActionRecord> record(String requestId) async {
    _id(requestId);
    final store = api.actionStore;
    if (store == null) throw const PanelApiException('手机操作记录不可用');
    final records = (await store.load(api.panelId))
        .where(
          (row) =>
              row.kind == 'script_directory_delete' &&
              row.requestId == requestId,
        )
        .toList();
    if (records.length != 1) {
      throw const PanelApiException('原删除记录缺失或身份不明确，结果仍未知');
    }
    return records.single;
  }

  Future<PanelDirectoryDeleteReceipt> original(
    String requestId,
    String installationId,
  ) async {
    final saved = await record(requestId);
    if (saved.installationId != installationId ||
        await installation() != installationId) {
      throw const PanelApiException('面板安装身份已变化，原删除结果仍未知');
    }
    final payload = await api.getJson(
      '$route/requests/$requestId',
      expectedInstallation: installationId,
    );
    try {
      return PanelDirectoryDeleteReceipt.fromJson(
        _payload(payload, 'receipt'),
        requestId,
      );
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }

  Future<PanelDirectoryDeleteJob> current(
    String jobId,
    String installationId,
  ) async {
    final payload = await api.getJson(
      '$route/jobs/${_id(jobId)}',
      expectedInstallation: installationId,
    );
    try {
      return PanelDirectoryDeleteJob.fromJson(_payload(payload, 'job'), jobId);
    } on FormatException catch (error) {
      throw PanelApiException(error.message);
    }
  }

  static String _id(String value) {
    if (!PanelActionRecord.validId(value)) {
      throw const PanelApiException('目录删除操作标识无效');
    }
    return value;
  }

  static Object? _payload(Object? value, String key) {
    if (value is! Map<String, dynamic> || value['ok'] != true) {
      throw const FormatException('目录删除响应无效');
    }
    return value[key];
  }
}
