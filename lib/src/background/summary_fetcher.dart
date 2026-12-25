/// Arka plan için salt okunur özet getirici (yalnızca GET).
///
/// Hangi aracın izleneceği `shared_preferences`'taki `vehicleKey`'den
/// (sha256(vin) ilk 12 hex; VIN DEĞİL) bulunur; yoksa ilk sahip olunan araç.
/// VIN yalnızca bellekte, servis çağrıları için tutulur.
library;

import 'package:http/http.dart' as http;

import '../cloud/api_client.dart';
import '../cloud/models.dart';
import '../cloud/ota_service.dart';
import '../cloud/vehicle_service.dart';
import '../cloud/vin_service.dart';

class FetchedData {
  const FetchedData(this.summary, {this.otaCount});

  final VehicleSummary summary;

  /// Bekleyen OTA güncelleme sayısı; istenmediyse/alınamadıysa null.
  final int? otaCount;
}

/// Token ile özet getirir. Hatalar [ApiException] (yetki: [ApiAuthException]).
typedef SummaryFetcher = Future<FetchedData> Function(
  String accessToken, {
  required String? vehicleKey,
  required bool wantOta,
});

/// Gerçek (HTTP) getirici.
Future<FetchedData> fetchSummaryOverHttp(
  String accessToken, {
  required String? vehicleKey,
  required bool wantOta,
  http.Client? httpClient,
}) async {
  final api = ApiClient(
    tokenProvider: () async => accessToken,
    httpClient: httpClient,
  );
  try {
    final lists = await VinService(api).fetchVinLists();
    final entry =
        (vehicleKey == null ? null : lists.byKey(vehicleKey)) ??
        (lists.ownedVins.isNotEmpty ? lists.ownedVins.first : null) ??
        (lists.all.isNotEmpty ? lists.all.first : null);
    if (entry == null) {
      throw const ApiException('Hesapta araç bulunamadı.');
    }
    final summary = await VehicleService(api).fetchSummary(entry);
    int? ota;
    if (wantOta) {
      try {
        ota = (await OtaService(api).fetch()).totalUpdates;
      } on ApiAuthException {
        rethrow;
      } on ApiException {
        ota = null; // OTA opsiyonel; özet yine de işlenir.
      }
    }
    return FetchedData(summary, otaCount: ota);
  } finally {
    api.close();
  }
}
