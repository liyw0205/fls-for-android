import '../models/panel_maintenance.dart';
import 'panel_api_client.dart';

class PanelMaintenanceManager {
  const PanelMaintenanceManager(this._api);

  final PanelApiClient _api;

  Future<PanelMaintenanceInfo> fetchInfo() async {
    const path = '/api/about/native/info';
    try {
      return PanelMaintenanceInfo.fromJson(await _api.getJson(path));
    } on FormatException catch (error) {
      throw PanelApiException(error.message, path: path);
    }
  }
}
