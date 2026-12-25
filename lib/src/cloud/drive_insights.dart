/// Sürüş içgörüleri yanıtı (`driveInsights` yolu).
///
/// Gizlilik: `vin_id`, `journey_id`, `charge_id` ve koordinatlar modele
/// ALINMAZ. Son yolculuk/şarj için yalnızca il/ilçe, zaman, mesafe, enerji,
/// sıcaklık/skor gibi gösterim alanları tutulur.
library;

import 'drive_models.dart';

Map<String, dynamic>? _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : null;

int? _int(Object? v) => driveNum(v)?.truncate();

DateTime? _ts(Object? v) {
  final s = cleanDriveText(v);
  return s == null ? null : DateTime.tryParse(s)?.toLocal();
}

/// Dönem özeti (`this_month`, `last_month`, `last_month_calendar`, `all_time`).
class DriveInsightSummary {
  const DriveInsightSummary({
    this.journeyCount,
    this.distanceKm,
    this.totalKwhAdded,
    this.totalConsumptionKwh,
    this.economyScore,
    this.monthlyAverageConsumptionKwh,
    this.drivingTimeHours,
    this.averageTripDurationMin,
    this.airCondition,
    this.preferredMode,
    this.preferredModeRatePct,
    this.chargingType,
    this.chargingTypeRatePct,
  });

  final int? journeyCount;
  final double? distanceKm;
  final double? totalKwhAdded;
  final double? totalConsumptionKwh;
  final double? economyScore;
  final double? monthlyAverageConsumptionKwh;
  final double? drivingTimeHours;
  final double? averageTripDurationMin;
  final String? airCondition;
  final String? preferredMode;
  final double? preferredModeRatePct;
  final String? chargingType;
  final double? chargingTypeRatePct;

  bool get hasData =>
      journeyCount != null ||
      distanceKm != null ||
      totalKwhAdded != null ||
      totalConsumptionKwh != null ||
      economyScore != null ||
      monthlyAverageConsumptionKwh != null ||
      drivingTimeHours != null ||
      averageTripDurationMin != null ||
      airCondition != null ||
      preferredMode != null ||
      chargingType != null;

  factory DriveInsightSummary.fromJson(Object? json) {
    final j = _map(json) ?? const <String, dynamic>{};
    return DriveInsightSummary(
      journeyCount: _int(j['journey_count']),
      distanceKm: driveNum(j['distance_km']),
      totalKwhAdded: driveNum(j['total_kwh_added']),
      totalConsumptionKwh:
          driveNum(j['total_consumption_kwh']) ??
          driveNum(j['consumption_kwh']),
      economyScore: driveNum(j['economy_score']),
      monthlyAverageConsumptionKwh: driveNum(
        j['monthly_average_consumption_kwh'],
      ),
      drivingTimeHours: driveNum(j['driving_time_hours']),
      averageTripDurationMin: driveNum(j['average_trip_duration_min']),
      airCondition: cleanDriveText(j['air_condition']),
      preferredMode: cleanDriveText(j['preferred_mode']),
      preferredModeRatePct: driveNum(j['preferred_mode_rate_pct']),
      chargingType: cleanDriveText(j['charging_type']),
      chargingTypeRatePct: driveNum(j['charging_type_rate_pct']),
    );
  }
}

/// Son yolculuk (kimlik ve koordinat YOK).
class DriveInsightLastJourney {
  const DriveInsightLastJourney({
    this.startedAt,
    this.endedAt,
    this.durationMin,
    this.distanceKm,
    this.avgSpeedKmh,
    this.avgKwhPer100Km,
    this.start = DrivePlace.empty,
    this.end = DrivePlace.empty,
  });

  final DateTime? startedAt;
  final DateTime? endedAt;
  final double? durationMin;
  final double? distanceKm;
  final double? avgSpeedKmh;
  final double? avgKwhPer100Km;
  final DrivePlace start;
  final DrivePlace end;

  bool get hasData =>
      startedAt != null || distanceKm != null || endedAt != null;

  factory DriveInsightLastJourney.fromJson(Object? json) {
    final j = _map(json) ?? const <String, dynamic>{};
    return DriveInsightLastJourney(
      startedAt: _ts(j['start_time']) ?? _ts(j['date']),
      endedAt: _ts(j['end_time']),
      durationMin: driveNum(j['duration_min']),
      distanceKm: driveNum(j['distance_km']),
      avgSpeedKmh: driveNum(j['avg_speed_kmh']),
      avgKwhPer100Km: driveNum(j['avg_kwh_per_100km']),
      start: DrivePlace.fromJson(j['start_location']),
      end: DrivePlace.fromJson(j['end_location']),
    );
  }
}

/// Son şarj (kimlik ve koordinat YOK). Tutarlar sunucunun bildirdiği hâliyle
/// taşınır; para birimi ayrıca gelir.
class DriveInsightLastCharge {
  const DriveInsightLastCharge({
    this.startedAt,
    this.endedAt,
    this.durationMin,
    this.chargeType,
    this.socStartPct,
    this.socEndPct,
    this.totalKwhAdded,
    this.totalPrice,
    this.currency,
    this.place = DrivePlace.empty,
  });

  final DateTime? startedAt;
  final DateTime? endedAt;
  final double? durationMin;
  final String? chargeType;
  final double? socStartPct;
  final double? socEndPct;
  final double? totalKwhAdded;
  final double? totalPrice;
  final String? currency;
  final DrivePlace place;

  bool get hasData =>
      startedAt != null || totalKwhAdded != null || totalPrice != null;

  factory DriveInsightLastCharge.fromJson(Object? json) {
    final j = _map(json) ?? const <String, dynamic>{};
    return DriveInsightLastCharge(
      startedAt: _ts(j['start_time']) ?? _ts(j['date']),
      endedAt: _ts(j['end_time']),
      durationMin: driveNum(j['duration_min']),
      chargeType: cleanDriveText(j['charge_type']),
      socStartPct: driveNum(j['soc_start_pct']),
      socEndPct: driveNum(j['soc_end_pct']),
      totalKwhAdded: driveNum(j['total_kwh_added']),
      totalPrice: driveNum(j['total_price']),
      currency: cleanDriveText(j['currency']),
      place: DrivePlace.fromJson(j['start_location']),
    );
  }
}

/// Sunucunun dönem karşılaştırma yönü (`higher/lower/equal`).
enum InsightDirection { higher, lower, equal, unknown }

class InsightDelta {
  const InsightDelta(this.field, this.label, this.direction);

  final String field;
  final String label;
  final InsightDirection direction;
}

enum CommunityMetricKind { kwhPer100Km, count, score }

class CommunityMetric {
  const CommunityMetric({
    required this.key,
    required this.label,
    required this.kind,
    this.you,
    this.community,
  });

  final String key;
  final String label;
  final CommunityMetricKind kind;
  final double? you;
  final double? community;
}

const _comparisonLabels = <String, String>{
  'journey_count': 'Yolculuk sayısı',
  'total_kwh_added': 'Eklenen enerji',
  'consumption_kwh': 'Tüketilen enerji',
  'economy_score': 'Ekonomi puanı',
  'monthly_average_consumption_kwh': 'Ort. tüketim',
  'average_trip_duration_min': 'Ort. yolculuk süresi',
  'driving_time_hours': 'Sürüş süresi',
};

const _communitySpecs = <(String, String, CommunityMetricKind)>[
  (
    'avg_consumption_per_100km',
    'Ort. tüketim',
    CommunityMetricKind.kwhPer100Km,
  ),
  ('total_trips', 'Toplam sürüş', CommunityMetricKind.count),
  ('monthly_charges', 'Aylık şarj', CommunityMetricKind.count),
  ('economy_score', 'Ekonomi puanı', CommunityMetricKind.score),
  ('total_journeys', 'Toplam yolculuk', CommunityMetricKind.count),
];

/// "Sürüş içgörüleri" ekranının tüm salt-okunur verisi.
class DriveInsights {
  const DriveInsights({
    this.allTime = const DriveInsightSummary(),
    this.thisMonth = const DriveInsightSummary(),
    this.lastMonth = const DriveInsightSummary(),
    this.lastMonthCalendar = const DriveInsightSummary(),
    this.lastJourney,
    this.lastCharge,
    this.comparison = const [],
    this.community = const [],
  });

  final DriveInsightSummary allTime;
  final DriveInsightSummary thisMonth;
  final DriveInsightSummary lastMonth;
  final DriveInsightSummary lastMonthCalendar;
  final DriveInsightLastJourney? lastJourney;
  final DriveInsightLastCharge? lastCharge;
  final List<InsightDelta> comparison;
  final List<CommunityMetric> community;

  bool get hasData =>
      allTime.hasData ||
      thisMonth.hasData ||
      lastMonth.hasData ||
      lastMonthCalendar.hasData ||
      (lastJourney?.hasData ?? false) ||
      (lastCharge?.hasData ?? false) ||
      comparison.isNotEmpty ||
      community.any((m) => m.you != null || m.community != null);

  factory DriveInsights.fromJson(Object? json) {
    final j = _map(json) ?? const <String, dynamic>{};
    final rawComparison = _map(j['comparison']);
    final comparison = <InsightDelta>[];
    if (rawComparison != null) {
      for (final entry in _comparisonLabels.entries) {
        final d = _direction(rawComparison[entry.key]);
        if (d != null) comparison.add(InsightDelta(entry.key, entry.value, d));
      }
    }
    final rawCommunity = _map(j['community_comparison']);
    final community = <CommunityMetric>[];
    if (rawCommunity != null) {
      for (final (key, label, kind) in _communitySpecs) {
        final pair = _map(rawCommunity[key]);
        if (pair == null) continue;
        community.add(
          CommunityMetric(
            key: key,
            label: label,
            kind: kind,
            you: driveNum(pair['you']),
            community: driveNum(pair['community']),
          ),
        );
      }
    }
    final lastJourney = DriveInsightLastJourney.fromJson(j['last_journey']);
    final lastCharge = DriveInsightLastCharge.fromJson(j['last_charge']);
    return DriveInsights(
      allTime: DriveInsightSummary.fromJson(j['all_time']),
      thisMonth: DriveInsightSummary.fromJson(j['this_month']),
      lastMonth: DriveInsightSummary.fromJson(j['last_month']),
      lastMonthCalendar: DriveInsightSummary.fromJson(j['last_month_calendar']),
      lastJourney: lastJourney.hasData ? lastJourney : null,
      lastCharge: lastCharge.hasData ? lastCharge : null,
      comparison: List.unmodifiable(comparison),
      community: List.unmodifiable(community),
    );
  }

  static InsightDirection? _direction(Object? raw) {
    if (raw is! String) return null;
    return switch (raw.toLowerCase()) {
      'higher' => InsightDirection.higher,
      'lower' => InsightDirection.lower,
      'equal' => InsightDirection.equal,
      _ => InsightDirection.unknown,
    };
  }
}
