/// OTA (yazılım güncelleme) durumu servisi — salt okunur.
library;

import '../core/app_config.dart';
import 'api_client.dart';
import 'models.dart';

class OtaService {
  OtaService(this._api);

  final ApiClient _api;

  /// GET güncelleme durumu → [OtaStatus] (VIN/plaka/renk atılır).
  /// Yanıt boşsa [OtaStatus.empty].
  Future<OtaStatus> fetch() async {
    final payload = await _api.getJson(ApiHosts.vehicle, ApiPaths.otaUpdate);
    if (payload == null) return OtaStatus.empty;
    return OtaStatus.fromJson(payload);
  }
}
