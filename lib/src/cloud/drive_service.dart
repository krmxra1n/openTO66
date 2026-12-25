/// Sürüş günlüğü servisleri — YALNIZCA salt okunur GET.
///
/// * [DriveHistoryService]: araç sunucusu (VIN bazlı sürüş günlüğü).
/// * [NavigationJourneyService]: eski navigasyon entegrasyon kayıtları
///   (hesap bazlı; tüm sürüşler değil).
///
/// Başlıklar (Authorization, Accept-Language, API dosyasındaki ek) [ApiClient]
/// tarafından eklenir. VIN ve sürüş kimliği yalnızca URL yolunda (kodlanmış)
/// kullanılır; hata mesajlarına/loglara yazılmaz.
library;

import '../core/app_config.dart';
import 'api_client.dart';
import 'drive_insights.dart';
import 'drive_models.dart';

class DriveHistoryService {
  DriveHistoryService(this._api);

  final ApiClient _api;

  /// `{sürüş günlüğü}/{VIN}/{uç}` (VIN URL-kodlanır).
  static String overviewPath(String vin, DrivePeriod period) {
    if (vin.trim().isEmpty) throw ArgumentError('VIN gerekli.');
    return '${ApiPaths.driveBase}/${Uri.encodeComponent(vin)}'
        '/${period.endpoint}';
  }

  /// `driveBase/{VIN}/driveJourneys/{journeyId}` (ikisi de kodlanır).
  static String detailPath(String vin, String journeyId) {
    if (vin.trim().isEmpty || journeyId.trim().isEmpty) {
      throw ArgumentError('VIN ve sürüş kimliği gerekli.');
    }
    return '${ApiPaths.driveBase}/${Uri.encodeComponent(vin)}'
        '/${ApiPaths.driveJourneys}/${Uri.encodeComponent(journeyId)}';
  }

  /// `driveBase/{VIN}/driveInsights` (salt okunur).
  static String insightsPath(String vin) {
    if (vin.trim().isEmpty) throw ArgumentError('VIN gerekli.');
    return '${ApiPaths.driveBase}/${Uri.encodeComponent(vin)}'
        '/${ApiPaths.driveInsights}';
  }

  /// Dönemin TÜM sayfalarını `has_more` bitene kadar çeker ve birleştirir.
  /// Güvenlik sınırı: [DriveHistoryConfig.maxRecords] kayıt /
  /// [DriveHistoryConfig.maxPages] sayfa; aşılırsa `truncated = true`.
  /// Otomatik yeniden deneme YOKTUR.
  Future<DriveOverview> fetchOverview(
    String vin,
    DrivePeriod period,
    DateTime anchorDate,
  ) async {
    final path = overviewPath(vin, period);
    final anchor = period.anchor(anchorDate);
    final pages = <Map<String, dynamic>>[];
    var offset = 0;
    var truncated = false;
    while (true) {
      final payload = await _api.getJson(
        ApiHosts.vehicle,
        path,
        query: {
          period.anchorParam: anchor,
          'limit': '${DriveHistoryConfig.pageLimit}',
          'offset': '$offset',
        },
      );
      if (payload is! Map) break;
      final page = payload.cast<String, dynamic>();
      pages.add(page);
      final items = page['journeys'];
      final count = items is List ? items.length : 0;
      final pagination = page['journeys_pagination'];
      final hasMore = pagination is Map && pagination['has_more'] == true;
      if (!hasMore || count == 0) break;
      offset += count;
      if (pages.length >= DriveHistoryConfig.maxPages ||
          offset >= DriveHistoryConfig.maxRecords) {
        truncated = true;
        break;
      }
    }
    return DriveOverview.fromPages(pages, truncated: truncated);
  }

  /// Tek yolculuk detayı. 404 → "kayıt bulunamadı" (StateError, kimliksiz).
  Future<DriveDetail> fetchDetail(String vin, String journeyId) async {
    final payload = await _api.getJson(
      ApiHosts.vehicle,
      detailPath(vin, journeyId),
      emptyStatuses: const {404},
    );
    if (payload == null) {
      throw StateError('Bu sürüş kaydı bulunamadı.');
    }
    return DriveDetail.fromJson(payload);
  }

  /// Aylık özet, sürüş alışkanlıkları ve topluluk karşılaştırması.
  Future<DriveInsights> fetchInsights(String vin) async {
    final payload = await _api.getJson(ApiHosts.vehicle, insightsPath(vin));
    if (payload is! Map) {
      throw StateError('Sürüş içgörüleri okunamadı.');
    }
    return DriveInsights.fromJson(payload);
  }
}

class NavigationJourneyService {
  NavigationJourneyService(this._api);

  final ApiClient _api;

  /// `GET navJourneys` — hesap bazlı; sorgu parametresi YOK (sunucu
  /// yok sayar). Yalnızca araç içi navigasyon oturumları.
  Future<List<NavJourney>> fetchAll() async {
    final payload = await _api.getJson(
      ApiHosts.navigation,
      ApiPaths.navJourneysAll,
    );
    return NavJourney.listFromJson(payload);
  }
}
