/// Şarj takibi veri modelleri (saf Dart; Flutter'a bağımlı değil).
///
/// GÜVENLİK: Örneklerde ve oturum özetlerinde VIN, plaka, konum, token YOKTUR;
/// yalnızca zaman, %, kWh, km ve bool/enum değerleri tutulur.
library;

import '../cloud/models.dart';

/// Şarj türü tahmini (ölçülen güce göre).
enum ChargeType { ac, dc, unknown }

/// Ardışık iki örnek arası bu süreden kısaysa oturum başlangıcı "bilinir"
/// (önceki şarj-dışı örnek ile ilk şarj örneği arası).
const Duration kSessionStartGap = Duration(minutes: 30);

/// Araç şarj sırasında kısa süreliğine STANDBY/ERROR/INIT/READY2CHARGE bildirip
/// tekrar CHARGE'a dönebilir (NORMAL). Son şarj örneğinden bu süre geçmeden
/// yeni şarj örneği gelirse AYNI oturumdur; geçerse oturum biter (bitiş = son
/// şarj örneği).
const Duration kSessionGap = Duration(minutes: 20);

/// Kesintisiz ERROR bu süreyi aşarsa (oturum bittikten sonra) "Şarj hatası".
const Duration kErrorHold = Duration(minutes: 10);

/// Aracın ilettiği tek bir şarj örneği (telemetri zaman damgasıyla).
class ChargeSample {
  const ChargeSample({
    required this.at,
    this.soc,
    this.energyKwh,
    this.rangeKm,
    this.charging = false,
    this.chargeModeRaw,
  });

  /// Telemetri zaman damgası (yoksa alım zamanı). Aynı `at` iki kez eklenmez.
  final DateTime at;

  /// Tam sayı batarya yüzdesi (kaba).
  final int? soc;

  /// Bataryadaki mevcut enerji (kWh) — güç hesabının ana kaynağı.
  final double? energyKwh;

  /// Tahmini menzil (km, ham).
  final double? rangeKm;

  /// Aktif şarj mı (CHARGE / PRECHARGE).
  final bool charging;

  /// Ham OBC şarj modu (`CHRGMODE_*`).
  final String? chargeModeRaw;

  /// Araç özetinden örnek üretir. Zaman damgası: telemetri `lastSyncAt`,
  /// yoksa alım zamanı, o da yoksa [fallbackNow].
  factory ChargeSample.fromSummary(VehicleSummary s, {DateTime? fallbackNow}) {
    final at =
        DateTime.tryParse(s.lastSyncAt ?? '') ??
        s.fetchedAt ??
        fallbackNow ??
        DateTime.now();
    return ChargeSample(
      at: at,
      soc: s.batteryPercent,
      // Yuvarlanmamış enerji (güç hesabı için); yoksa gösterim değeri.
      energyKwh: s.batteryEnergyKwhRaw ?? s.batteryEnergyKwh,
      rangeKm: s.range?.raw,
      charging: s.isCharging,
      chargeModeRaw: s.chargeModeRaw,
    );
  }

  Map<String, Object?> toJson() => {
    't': at.toUtc().millisecondsSinceEpoch,
    if (soc != null) 's': soc,
    if (energyKwh != null) 'e': double.parse(energyKwh!.toStringAsFixed(2)),
    if (rangeKm != null) 'r': rangeKm,
    'c': charging ? 1 : 0,
    if (chargeModeRaw != null) 'm': chargeModeRaw,
  };

  /// Bozuk girdide null döner.
  static ChargeSample? fromJson(Object? json) {
    if (json is! Map) return null;
    final t = json['t'];
    if (t is! int) return null;
    final s = json['s'];
    final e = json['e'];
    final r = json['r'];
    final m = json['m'];
    return ChargeSample(
      at: DateTime.fromMillisecondsSinceEpoch(t, isUtc: true).toLocal(),
      soc: s is num ? s.toInt() : null,
      energyKwh: e is num ? e.toDouble() : null,
      rangeKm: r is num ? r.toDouble() : null,
      charging: json['c'] == 1,
      chargeModeRaw: m is String ? m : null,
    );
  }

  @override
  String toString() => 'ChargeSample(soc=$soc, charging=$charging)';
}

/// Aktif şarj oturumu sırasında aracın bildirdiği kısa kesinti (STANDBY/ERROR...).
/// Kısa kesinti NORMALDİR; yalnızca kalıcı veride ve Şarj ekranında tutulur,
/// Aracım ekranında uyarı çıkarmaz.
///
/// [start] = kesintiden önceki son şarj örneği, [end] = şarjın sürdüğü ilk örnek
/// (oturumda sonlanmamış kesintide son örnek). [mode] en kötü moddur
/// (ERROR > STANDBY > diğerleri); `CHRGMODE_` öneki atılmış ham ad.
class ChargeInterruption {
  const ChargeInterruption({
    required this.start,
    required this.end,
    required this.mode,
  });

  final DateTime start;
  final DateTime end;
  final String mode;

  Duration get duration => end.difference(start);

  /// Dakika (yuvarlanmış; en az 1).
  int get durationMin {
    final m = (duration.inSeconds / 60).round();
    return m < 1 ? 1 : m;
  }

  bool get isError => mode == 'ERROR' || mode == 'FAULT';

  /// "Beklemede" / "Hata" / diğerleri.
  String get label => switch (mode) {
    'STANDBY' => 'Beklemede',
    'ERROR' || 'FAULT' => 'Hata',
    'READY2CHARGE' => 'Şarja hazır',
    'INIT' => 'Hazırlanıyor',
    _ => 'Kesinti',
  };

  /// Ham moddan kısa ad ("CHRGMODE_ERROR" → "ERROR"; yoksa "STANDBY").
  static String modeName(String? raw) {
    final k = (raw ?? '').trim().toUpperCase().replaceFirst('CHRGMODE_', '');
    return k.isEmpty || k == 'SNA' ? 'STANDBY' : k;
  }

  /// Mod önceliği: ERROR > STANDBY > diğerleri.
  static int rank(String mode) => switch (mode) {
    'ERROR' || 'FAULT' => 3,
    'STANDBY' => 2,
    _ => 1,
  };

  Map<String, Object?> toJson() => {
    'a': start.toUtc().millisecondsSinceEpoch,
    'b': end.toUtc().millisecondsSinceEpoch,
    'm': mode,
  };

  static ChargeInterruption? fromJson(Object? json) {
    if (json is! Map) return null;
    final a = json['a'];
    final b = json['b'];
    final m = json['m'];
    if (a is! int || b is! int) return null;
    return ChargeInterruption(
      start: DateTime.fromMillisecondsSinceEpoch(a, isUtc: true).toLocal(),
      end: DateTime.fromMillisecondsSinceEpoch(b, isUtc: true).toLocal(),
      mode: m is String ? m : 'STANDBY',
    );
  }
}

/// Tamamlanmış şarj oturumu özeti.
class ChargeSession {
  const ChargeSession({
    required this.startAt,
    required this.endAt,
    this.startSoc,
    this.endSoc,
    this.addedKwh,
    this.addedKm,
    this.avgKw,
    this.type = ChargeType.unknown,
    this.startKnown = true,
    this.interruptions = const [],
  });

  final DateTime startAt;
  final DateTime endAt;
  final int? startSoc;
  final int? endSoc;
  final double? addedKwh;
  final double? addedKm;
  final double? avgKw;
  final ChargeType type;

  /// false → başlangıç "en geç bu zamandan beri" (uygulama oturum ortasında
  /// ilk kez gördü).
  final bool startKnown;

  /// Oturum içindeki kesintiler (zaman sıralı).
  final List<ChargeInterruption> interruptions;

  /// Kesintilerin toplam süresi.
  Duration get interruptedFor =>
      interruptions.fold(Duration.zero, (a, i) => a + i.duration);

  Duration get duration => endAt.difference(startAt);

  Map<String, Object?> toJson() => {
    'a': startAt.toUtc().millisecondsSinceEpoch,
    'b': endAt.toUtc().millisecondsSinceEpoch,
    if (startSoc != null) 'ss': startSoc,
    if (endSoc != null) 'es': endSoc,
    if (addedKwh != null) 'k': addedKwh,
    if (addedKm != null) 'km': addedKm,
    if (avgKw != null) 'p': avgKw,
    'ty': type.name,
    'sk': startKnown ? 1 : 0,
    if (interruptions.isNotEmpty)
      'i': [for (final i in interruptions) i.toJson()],
  };

  static ChargeSession? fromJson(Object? json) {
    if (json is! Map) return null;
    final a = json['a'];
    final b = json['b'];
    if (a is! int || b is! int) return null;
    double? d(Object? v) => v is num ? v.toDouble() : null;
    final ss = json['ss'];
    final es = json['es'];
    return ChargeSession(
      startAt: DateTime.fromMillisecondsSinceEpoch(a, isUtc: true).toLocal(),
      endAt: DateTime.fromMillisecondsSinceEpoch(b, isUtc: true).toLocal(),
      startSoc: ss is num ? ss.toInt() : null,
      endSoc: es is num ? es.toInt() : null,
      addedKwh: d(json['k']),
      addedKm: d(json['km']),
      avgKw: d(json['p']),
      type: ChargeType.values.firstWhere(
        (t) => t.name == json['ty'],
        orElse: () => ChargeType.unknown,
      ),
      startKnown: json['sk'] != 0,
      interruptions: [
        if (json['i'] is List)
          for (final e in json['i'] as List) ?ChargeInterruption.fromJson(e),
      ],
    );
  }
}

/// Bir şarj oturumunun örnekleri: ilk şarj örneğinden başlayıp (kısa kesintilerdeki
/// şarj-dışı örnekler DAHİL) sona kadar. Ardışık şarj örnekleri arası
/// [kSessionGap]'ten uzunsa farklı oturumdur.
class ChargeRun {
  const ChargeRun(this.samples, {required this.startKnown});

  /// Zaman sıralı örnekler (araya giren STANDBY/ERROR vb. dahil).
  final List<ChargeSample> samples;

  /// Oturumdan hemen önce yakın zamanlı şarj-dışı örnek var mı.
  final bool startKnown;

  bool get isEmpty => samples.isEmpty;

  /// Son şarj örneği (yoksa null).
  ChargeSample? get lastCharge {
    for (var i = samples.length - 1; i >= 0; i--) {
      if (samples[i].charging) return samples[i];
    }
    return null;
  }

  static const empty = ChargeRun(<ChargeSample>[], startKnown: false);

  /// Şarj örneği kümeleri: (ilk şarj dizini, son şarj dizini).
  static List<(int, int)> clusters(List<ChargeSample> all) {
    final out = <(int, int)>[];
    int? start;
    int? last;
    for (var i = 0; i < all.length; i++) {
      if (!all[i].charging) continue;
      if (start != null &&
          last != null &&
          all[i].at.difference(all[last].at) <= kSessionGap) {
        last = i;
      } else {
        if (start != null && last != null) out.add((start, last));
        start = i;
        last = i;
      }
    }
    if (start != null && last != null) out.add((start, last));
    return out;
  }

  /// SÜREN oturum: son kümenin son şarj örneğinden sonra (en son örneğe göre)
  /// [kSessionGap] geçmediyse oturum sürüyor; örnekler sona kadar alınır
  /// (kesinti örnekleri dahil). Aksi hâlde boş.
  static ChargeRun trailing(List<ChargeSample> all) {
    final cl = clusters(all);
    if (cl.isEmpty) return empty;
    final (start, end) = cl.last;
    if (all.last.at.difference(all[end].at) > kSessionGap) return empty;
    return _build(all, start, all.length);
  }

  /// [all] içindeki [cluster] kümesinin (ilk..son şarj örneği) oturumu.
  static ChargeRun ofCluster(List<ChargeSample> all, (int, int) cluster) =>
      _build(all, cluster.$1, cluster.$2 + 1);

  static ChargeRun _build(List<ChargeSample> all, int start, int end) {
    var known = false;
    if (start > 0) {
      final prev = all[start - 1];
      known =
          !prev.charging &&
          all[start].at.difference(prev.at) <= kSessionStartGap;
    }
    return ChargeRun(
      List<ChargeSample>.unmodifiable(all.sublist(start, end)),
      startKnown: known,
    );
  }
}
