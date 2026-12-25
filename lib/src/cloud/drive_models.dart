/// Sürüş günlüğü modelleri — salt okunur, gizlilik süzgeçli.
///
/// İki AYRI kayıt ailesi vardır ve birleştirilmez:
/// * [DriveOverview]/[DriveJourney]/[DriveDetail]: araç sunucusunun sürüş günlüğü
///   (VIN bazlı gerçek sürüş günlüğü).
/// * [NavJourney]: eski navigasyon entegrasyon kayıtları
///   (`navJourneys`, hesap bazlı; yalnızca araç içi navigasyon
///   oturumları — TÜM sürüşler DEĞİL).
///
/// Ham koordinatlar, VIN, `vin_id`, log `id`, `prev_journey_end_lat/lon`,
/// navigasyon `id`/hesap kimliği/`routeId`/`sourcePoint`/`geoLocation` modele HİÇ
/// alınmaz. Sürüş kimliği ([DriveJourney.journeyId]) yalnızca detay çağrısı
/// için bellekte tutulur; UI/log/analitiğe yazılmaz. Sınıflar `toString`
/// override etmez (varsayılan "Instance of …" hassas veri taşımaz).
library;

import '../core/app_config.dart';

const int _maxText = 160;

/// Boşlukları sadeleştirilmiş, ≤160 karakter metin; boşsa null.
String? cleanDriveText(Object? v) {
  if (v == null) return null;
  if (v is! String && v is! num) return null;
  final s = v.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.isEmpty) return null;
  return s.length > _maxText ? s.substring(0, _maxText) : s;
}

/// Sonlu sayı (num veya sayısal metin); aksi halde null (0'a ÇEVRİLMEZ).
double? driveNum(Object? v) {
  if (v == null) return null;
  double? d;
  if (v is num) {
    d = v.toDouble();
  } else if (v is String && v.trim().isNotEmpty) {
    d = double.tryParse(v.trim());
  }
  if (d == null || !d.isFinite) return null;
  return d;
}

int? _int(Object? v) {
  return driveNum(v)?.truncate();
}

/// ISO zaman damgası → yerel saat; çözülemezse null.
DateTime? _ts(Object? v) {
  final s = cleanDriveText(v);
  if (s == null) return null;
  return DateTime.tryParse(s)?.toLocal();
}

Map<String, dynamic>? _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : null;

// ---------------------------------------------------------------------------
// Dönem
// ---------------------------------------------------------------------------

/// Dönem türü ve API eşlemesi.
enum DrivePeriod {
  week('anchor_date', 'Hafta'),
  month('anchor_month', 'Ay'),
  year('anchor_year', 'Yıl');

  const DrivePeriod(this.anchorParam, this.label);

  String get endpoint => switch (this) {
    week => ApiPaths.driveOverviewWeekly,
    month => ApiPaths.driveOverviewMonthly,
    year => ApiPaths.driveOverviewAnnual,
  };
  final String anchorParam;
  final String label;

  /// Hafta: `YYYY-MM-DD`, Ay: `YYYY-MM`, Yıl: `YYYY`.
  String anchor(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return switch (this) {
      DrivePeriod.week => '$y-$m-$day',
      DrivePeriod.month => '$y-$m',
      DrivePeriod.year => y,
    };
  }

  /// Dönemin ilk günü (hafta: Pazartesi).
  DateTime start(DateTime d) => switch (this) {
    DrivePeriod.week => DateTime(d.year, d.month, d.day - (d.weekday - 1)),
    DrivePeriod.month => DateTime(d.year, d.month),
    DrivePeriod.year => DateTime(d.year),
  };

  /// Dönemin son günü (hafta: Pazar).
  DateTime end(DateTime d) {
    final s = start(d);
    return switch (this) {
      DrivePeriod.week => DateTime(s.year, s.month, s.day + 6),
      DrivePeriod.month => DateTime(s.year, s.month + 1, 0),
      DrivePeriod.year => DateTime(s.year, 12, 31),
    };
  }

  /// [delta] dönem ileri/geri kaydırılmış dönem başlangıcı.
  DateTime shift(DateTime d, int delta) {
    final s = start(d);
    return switch (this) {
      DrivePeriod.week => DateTime(s.year, s.month, s.day + 7 * delta),
      DrivePeriod.month => DateTime(s.year, s.month + delta),
      DrivePeriod.year => DateTime(s.year + delta),
    };
  }
}

// ---------------------------------------------------------------------------
// Sürüş günlüğü
// ---------------------------------------------------------------------------

/// Yalnızca il/ilçe (koordinat YOK).
class DrivePlace {
  const DrivePlace({this.city, this.district});

  final String? city;
  final String? district;

  static const empty = DrivePlace();

  /// `{location:{city,district}, coordinates:{…}}` veya düz `{city,district}`.
  factory DrivePlace.fromJson(Object? json) {
    final outer = _map(json);
    if (outer == null) return empty;
    final loc = _map(outer['location']) ?? outer;
    return DrivePlace(
      city: cleanDriveText(loc['city']),
      district: cleanDriveText(loc['district']),
    );
  }

  bool get isEmpty => city == null && district == null;

  /// "İlçe, İl" (biri yoksa diğeri; ikisi de yoksa "—").
  String get label {
    final parts = [district, city].whereType<String>().toList();
    if (parts.length == 2 && parts[0] == parts[1]) return parts[0];
    return parts.isEmpty ? '—' : parts.join(', ');
  }
}

/// Liste kaydı ("journey"; birden fazla sürüş + şarj adımı içerebilir).
class DriveJourney {
  const DriveJourney({
    required this.journeyId,
    this.startedAt,
    this.endedAt,
    this.driveCount,
    this.distanceKm,
    this.energyKwh,
    this.durationMin,
    this.avgSpeedKmh,
    this.avgKwhPer100Km,
    this.endSocPct,
    this.economyScore,
    this.start = DrivePlace.empty,
    this.end = DrivePlace.empty,
  });

  /// Ham sürüş kimliği (VIN öneki içerebilir). YALNIZCA detay çağrısı için;
  /// UI'da, logda, analitikte GÖSTERİLMEZ.
  final String journeyId;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final int? driveCount;
  final double? distanceKm;
  final double? energyKwh;
  final double? durationMin;
  final double? avgSpeedKmh;
  final double? avgKwhPer100Km;
  final double? endSocPct;
  final double? economyScore;
  final DrivePlace start;
  final DrivePlace end;

  /// `journey_id` yoksa null (detayı açılamayan kayıt listelenmez).
  static DriveJourney? fromJson(Object? json) {
    final j = _map(json);
    if (j == null) return null;
    final id = j['journey_id'];
    if (id is! String || id.trim().isEmpty) return null;
    return DriveJourney(
      journeyId: id.trim(),
      startedAt: _ts(j['start_ts']),
      endedAt: _ts(j['end_ts']),
      driveCount: _int(j['drive_count']),
      distanceKm: driveNum(j['total_distance_km']),
      energyKwh: driveNum(j['total_kwh_consumed']),
      durationMin: driveNum(j['duration_min']),
      avgSpeedKmh: driveNum(j['avg_speed_kmh']),
      avgKwhPer100Km: driveNum(j['avg_kwh_per_100km']),
      endSocPct: driveNum(j['end_soc_pct']),
      economyScore: driveNum(j['journey_score']),
      start: DrivePlace.fromJson(j['start_location']),
      end: DrivePlace.fromJson(j['end_location']),
    );
  }
}

/// `period_km[]` grafik kovası (hafta: 7 gün, ay: ~5 hafta, yıl: 12 ay).
/// Etiket İngilizce gelebilir (`Week 1`); UI kendi etiketini tarihten üretir.
class DriveBucket {
  const DriveBucket({
    this.start,
    this.end,
    this.rawLabel,
    this.km,
    this.journeyCount,
    this.durationMin,
    this.avgSpeedKmh,
  });

  final DateTime? start;
  final DateTime? end;
  final String? rawLabel;
  final double? km;
  final int? journeyCount;
  final double? durationMin;
  final double? avgSpeedKmh;

  static DriveBucket? fromJson(Object? json) {
    final j = _map(json);
    if (j == null) return null;
    return DriveBucket(
      start: _ts(j['period_start']),
      end: _ts(j['period_end']),
      rawLabel: cleanDriveText(j['period_label']),
      km: driveNum(j['km_total']),
      journeyCount: _int(j['journey_count']),
      durationMin: driveNum(j['total_duration_min']),
      avgSpeedKmh: driveNum(j['avg_speed_kmh']),
    );
  }

  static List<DriveBucket> listFromJson(Object? json) {
    if (json is! List) return const [];
    final list = json.map(fromJson).whereType<DriveBucket>().toList();
    list.sort((a, b) {
      final x = a.start, y = b.start;
      if (x == null || y == null) return 0;
      return x.compareTo(y);
    });
    return List.unmodifiable(list);
  }
}

/// Dönem özeti + tüm sayfalardan birleştirilmiş kayıtlar.
class DriveOverview {
  const DriveOverview({
    this.from,
    this.to,
    this.journeys = const [],
    this.availableCount = 0,
    this.journeyCount,
    this.driveCount = 0,
    this.totalKm,
    this.totalDurationMin,
    this.avgSpeedKmh,
    this.avgEconomyScore,
    this.avgKwhPer100Km,
    this.truncated = false,
    this.buckets = const [],
  });

  /// Kilometre dağılımı (grafik). Boş olabilir.
  final List<DriveBucket> buckets;

  /// Grafikte gösterilecek anlamlı veri var mı (en az bir kova > 0 km).
  bool get hasChart => buckets.any((b) => (b.km ?? 0) > 0);

  /// Yanıttaki dönem sınırları (`YYYY-MM-DD`).
  final DateTime? from;
  final DateTime? to;

  /// En yeni önce.
  final List<DriveJourney> journeys;

  /// `journeys_pagination.total` (yoksa yüklenen kayıt sayısı).
  final int availableCount;

  /// `summary.journey_count` (yoksa null → [availableCount] kullanılır).
  final int? journeyCount;

  /// Yüklenen kayıtlardaki `drive_count` toplamı.
  final int driveCount;
  final double? totalKm;
  final double? totalDurationMin;
  final double? avgSpeedKmh;
  final double? avgEconomyScore;
  final double? avgKwhPer100Km;

  /// Güvenlik sınırı (2000 kayıt / 12 sayfa) nedeniyle tüm kayıtlar alınamadı.
  final bool truncated;

  /// Gösterilecek yolculuk sayısı.
  int get journeyTotal => journeyCount ?? availableCount;

  /// Sürüş toplamı yalnızca yüklenen kayıtlardan; eksikse kısmi.
  bool get driveCountIsPartial => journeys.length < availableCount;

  bool get isEmpty => journeys.isEmpty;

  /// Sayfaları birleştirir. Özet/dönem alanları ilk sayfadan alınır.
  factory DriveOverview.fromPages(
    List<Map<String, dynamic>> pages, {
    bool truncated = false,
  }) {
    if (pages.isEmpty) return const DriveOverview();
    final first = pages.first;
    final journeys = <DriveJourney>[];
    for (final p in pages) {
      final raw = p['journeys'];
      if (raw is! List) continue;
      for (final item in raw) {
        final j = DriveJourney.fromJson(item);
        if (j != null) journeys.add(j);
      }
    }
    journeys.sort((a, b) {
      final x = a.startedAt, y = b.startedAt;
      if (x == null && y == null) return 0;
      if (x == null) return 1;
      if (y == null) return -1;
      return y.compareTo(x);
    });
    final total = _int(_map(first['journeys_pagination'])?['total']);
    final summary = _map(first['summary']) ?? const <String, dynamic>{};
    final drives = journeys.fold<int>(
      0,
      (sum, j) => sum + ((j.driveCount ?? 0) < 0 ? 0 : (j.driveCount ?? 0)),
    );
    final jc = _int(summary['journey_count']);
    return DriveOverview(
      from: _ts(first['from']),
      to: _ts(first['to']),
      journeys: List.unmodifiable(journeys),
      availableCount: total == null || total < 0 ? journeys.length : total,
      journeyCount: jc == null || jc < 0 ? null : jc,
      driveCount: drives,
      totalKm: driveNum(summary['total_km']),
      totalDurationMin: driveNum(summary['total_duration_min']),
      avgSpeedKmh: driveNum(summary['avg_speed_kmh']),
      avgEconomyScore: driveNum(summary['avg_economy_score']),
      avgKwhPer100Km: driveNum(summary['avg_kwh_per_100km']),
      truncated: truncated,
      buckets: DriveBucket.listFromJson(first['period_km']),
    );
  }
}

/// `journey_log[].type`.
enum DriveLogType { drive, charge, unknown }

/// Detaydaki sürüş/şarj adımı (log `id` ALINMAZ).
class DriveLogEntry {
  const DriveLogEntry({
    required this.type,
    this.rawType,
    this.startedAt,
    this.endedAt,
    this.socStartPct,
    this.socEndPct,
    this.chargeType,
    this.start = DrivePlace.empty,
    this.end = DrivePlace.empty,
  });

  final DriveLogType type;

  /// Bilinmeyen tür gelirse gösterim için ham değer.
  final String? rawType;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final double? socStartPct;
  final double? socEndPct;

  /// Yalnızca şarj adımında (ör. `Fast`).
  final String? chargeType;
  final DrivePlace start;
  final DrivePlace end;

  factory DriveLogEntry.fromJson(Map<String, dynamic> j) {
    final raw = cleanDriveText(j['type']);
    final type = switch (raw?.toLowerCase()) {
      'drive' => DriveLogType.drive,
      'charge' => DriveLogType.charge,
      _ => DriveLogType.unknown,
    };
    return DriveLogEntry(
      type: type,
      rawType: raw,
      startedAt: _ts(j['start_ts']),
      endedAt: _ts(j['end_ts']),
      socStartPct: driveNum(j['soc_start_pct']),
      socEndPct: driveNum(j['soc_end_pct']),
      chargeType: type == DriveLogType.charge
          ? cleanDriveText(j['charge_type'])
          : null,
      start: DrivePlace.fromJson(j['start_location']),
      end: DrivePlace.fromJson(j['end_location']),
    );
  }
}

/// Tek yolculuk detayı (koordinat/VIN/kimlik YOK).
class DriveDetail {
  const DriveDetail({
    this.startedAt,
    this.endedAt,
    this.distanceKm,
    this.avgSpeedKmh,
    this.durationMin,
    this.energyKwh,
    this.avgKwhPer100Km,
    this.socStartPct,
    this.socEndPct,
    this.outsideTempStartC,
    this.outsideTempEndC,
    this.outsideTempChangeC,
    this.tripEfficiencyPct,
    this.economyScore,
    this.acUsage,
    this.elevationBaseProfile,
    this.elevationProfile,
    this.elevationChangeM,
    this.driveModeProfile,
    this.preferredModeRatePct,
    this.start = DrivePlace.empty,
    this.end = DrivePlace.empty,
    this.log = const [],
  });

  final DateTime? startedAt;
  final DateTime? endedAt;
  final double? distanceKm;
  final double? avgSpeedKmh;
  final double? durationMin;
  final double? energyKwh;
  final double? avgKwhPer100Km;
  final double? socStartPct;
  final double? socEndPct;
  final double? outsideTempStartC;
  final double? outsideTempEndC;
  final double? outsideTempChangeC;

  /// Negatif olabilir; anlamı doğrulanmadı → ham gösterilir.
  final double? tripEfficiencyPct;
  final double? economyScore;
  final String? acUsage;
  final String? elevationBaseProfile;
  final String? elevationProfile;
  final double? elevationChangeM;
  final String? driveModeProfile;
  final double? preferredModeRatePct;
  final DrivePlace start;
  final DrivePlace end;
  final List<DriveLogEntry> log;

  /// Zaman çizelgesi yalnızca birden fazla adım veya şarj varsa anlamlı.
  bool get hasTimeline =>
      log.length > 1 || log.any((e) => e.type == DriveLogType.charge);

  factory DriveDetail.fromJson(Object? json) {
    final j = _map(json) ?? const <String, dynamic>{};
    final rawLog = j['journey_log'];
    return DriveDetail(
      startedAt: _ts(j['start_ts']),
      endedAt: _ts(j['end_ts']),
      distanceKm: driveNum(j['distance_km']),
      avgSpeedKmh: driveNum(j['avg_speed_kmh']),
      durationMin: driveNum(j['duration_min']),
      energyKwh: driveNum(j['kwh_consumed']),
      avgKwhPer100Km: driveNum(j['avg_kwh_per_100km']),
      socStartPct: driveNum(j['soc_start_pct']),
      socEndPct: driveNum(j['soc_end_pct']),
      outsideTempStartC: driveNum(j['outside_temp_start_c']),
      outsideTempEndC: driveNum(j['outside_temp_end_c']),
      outsideTempChangeC: driveNum(j['outside_temp_change_c']),
      tripEfficiencyPct: driveNum(j['trip_efficiency_pct']),
      economyScore: driveNum(j['economy_score']),
      acUsage: cleanDriveText(j['ac_usage']),
      elevationBaseProfile: cleanDriveText(j['elevation_base_profile']),
      elevationProfile: cleanDriveText(j['elevation_profile']),
      elevationChangeM: driveNum(j['elevation_change_m']),
      driveModeProfile: cleanDriveText(j['drive_mode_profile']),
      preferredModeRatePct: driveNum(j['preferred_mode_rate_pct']),
      start: DrivePlace.fromJson(j['start_location']),
      end: DrivePlace.fromJson(j['end_location']),
      log: rawLog is List
          ? List.unmodifiable(
              rawLog.whereType<Map>().map(
                (e) => DriveLogEntry.fromJson(e.cast<String, dynamic>()),
              ),
            )
          : const [],
    );
  }
}

// --- Enum etiketleri (bilinmeyen → ham değer; null → "—") ---

String acUsageLabel(String? v) => switch (v) {
  null => '—',
  'Intense AC' => 'Yoğun',
  'Medium AC' => 'Orta',
  'Low AC' => 'Düşük',
  _ => v,
};

String elevationLabel(String? v) => switch (v) {
  null => '—',
  'Uphill' => 'Yokuş yukarı',
  'Downhill' => 'Yokuş aşağı',
  'Flat' => 'Düz',
  _ => v,
};

String driveModeLabel(String? v) => switch (v) {
  null => '—',
  'COMFORT' => 'Konfor',
  'SPORT' => 'Spor',
  'ECO' => 'Eko',
  _ => v,
};

String chargeTypeLabel(String? v) => switch (v) {
  null => '—',
  'Fast' => 'Hızlı',
  'Slow' => 'Yavaş',
  _ => v,
};

// ---------------------------------------------------------------------------
// Eski navigasyon entegrasyon kayıtları
// ---------------------------------------------------------------------------

/// Başlangıç/varış noktası: adres etiketi + il/ilçe + hava özeti.
/// `geoLocation`/enlem/boylam ALINMAZ.
class NavPoint {
  const NavPoint({
    this.label,
    this.city,
    this.district,
    this.temperature,
    this.temperatureType,
    this.weatherStatus,
  });

  final String? label;
  final String? city;
  final String? district;
  final double? temperature;
  final String? temperatureType;
  final String? weatherStatus;

  static const empty = NavPoint();

  factory NavPoint.fromJson(Object? json) {
    final j = _map(json);
    if (j == null) return empty;
    final a = _map(j['address']) ?? const <String, dynamic>{};
    final w = _map(j['weather']) ?? const <String, dynamic>{};
    return NavPoint(
      label: cleanDriveText(a['label']),
      city: cleanDriveText(a['city']),
      district: cleanDriveText(a['district']) ?? cleanDriveText(a['county']),
      temperature: driveNum(w['temperature']),
      temperatureType: cleanDriveText(w['temperatureType']),
      weatherStatus: cleanDriveText(w['status']),
    );
  }

  /// "İlçe, İl" ya da "—".
  String get area {
    final parts = [district, city].whereType<String>().toList();
    if (parts.length == 2 && parts[0] == parts[1]) return parts[0];
    return parts.isEmpty ? '—' : parts.join(', ');
  }
}

/// Navigasyon entegrasyon kaydı (`id`/hesap kimliği/`routeId`/`sourcePoint` YOK).
class NavJourney {
  const NavJourney({
    this.startedAt,
    this.arrivedAt,
    this.routeDistanceKm,
    this.averageSpeedKmh,
    this.start = NavPoint.empty,
    this.arrival = NavPoint.empty,
    this.waypointCount = 0,
  });

  final DateTime? startedAt;
  final DateTime? arrivedAt;
  final double? routeDistanceKm;
  final double? averageSpeedKmh;
  final NavPoint start;
  final NavPoint arrival;
  final int waypointCount;

  factory NavJourney.fromJson(Map<String, dynamic> j) {
    final wp = j['waypoints'];
    return NavJourney(
      startedAt: _ts(j['startingDate']),
      arrivedAt: _ts(j['arrivalDate']),
      routeDistanceKm: driveNum(j['routeDistance']),
      averageSpeedKmh: driveNum(j['averageSpeed']),
      start: NavPoint.fromJson(j['startingPoint']),
      arrival: NavPoint.fromJson(j['arrivalPoint']),
      waypointCount: wp is List ? wp.length : 0,
    );
  }

  /// Kök JSON dizi → en yeni önce liste. Dizi değilse boş.
  static List<NavJourney> listFromJson(Object? json) {
    if (json is! List) return const [];
    final list = json
        .whereType<Map>()
        .map((e) => NavJourney.fromJson(e.cast<String, dynamic>()))
        .toList();
    list.sort((a, b) {
      final x = a.startedAt, y = b.startedAt;
      if (x == null && y == null) return 0;
      if (x == null) return 1;
      if (y == null) return -1;
      return y.compareTo(x);
    });
    return List.unmodifiable(list);
  }
}
