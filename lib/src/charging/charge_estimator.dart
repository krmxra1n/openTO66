/// Şarj gücü / süre / maliyet tahmini — saf fonksiyonlar (Flutter'a bağımlı değil).
///
/// Araç servisleri şarj gücünü, kalan süreyi, türü veya hedefi VERMEZ. Tüm
/// değerler aracın ilettiği batarya örneklerinden (enerji kWh, yüzde, menzil)
/// ardışık örneklerin zaman eğiminden HESAPLANIR ve her zaman tahminidir.
///
/// Hesaplama kararları:
///  * Oturum: araç şarj sırasında kısa süreliğine STANDBY/ERROR bildirebilir
///    (NORMAL); son şarj örneğinden 20 dk geçmeden tekrar CHARGE gelirse aynı
///    oturumdur. Süren oturumda kart "Şarj oluyor" kalır.
///  * Pencere: oturumun son [powerWindow] (30 dk) TÜM örnekleri (kısa kesintiler
///    dahil) → efektif güç. Hesap ham (yuvarlanmamış) enerjiyle yapılır.
///  * Güç: enerji–zaman doğrusal regresyon eğimi (≥ 2 örnek, aralık ≥ 3 dk,
///    Δenerji ≥ 0.2 kWh). Olmazsa yüzde × kapasite ile aynı hesap (Δ% ≥ 1).
///  * Eğim ≤ 0 veya [maxPlausibleKw] üstü ise aykırı sayılıp reddedilir.
///  * Tür: ≤ 11.5 kW AC (yavaş), üstü DC (hızlı).
///  * DC tahmininde %80 üstü güç ×0.35 (soğuma/taper varsayımı).
library;

import 'dart:math' as math;

import '../core/app_config.dart';
import '../cloud/models.dart';
import 'charge_models.dart';

/// Aracım şarj kartının hali.
enum ChargePhase {
  /// Şarjla ilgili gösterilecek bir şey yok.
  none,

  /// CHARGE / PRECHARGE.
  charging,

  /// READY2CHARGE / INIT: fiş takılı, şarj başlamadı.
  ready,

  /// ERROR / FAULT.
  error,
}

/// Özetten şarj kartı halini çıkarır.
ChargePhase chargePhaseOf(VehicleSummary s) {
  final key = (s.chargeModeRaw ?? '').trim().toUpperCase();
  if (s.isCharging) return ChargePhase.charging;
  switch (key) {
    case 'CHRGMODE_READY2CHARGE':
    case 'CHRGMODE_INIT':
      return ChargePhase.ready;
    case 'CHRGMODE_ERROR':
    case 'CHRGMODE_FAULT':
      return ChargePhase.error;
  }
  return ChargePhase.none;
}

/// Hedef %'ye tahmini kalan süre.
class ChargeEta {
  const ChargeEta({required this.remaining, required this.finishAt, this.to80});

  final Duration remaining;

  /// Tahmini bitiş saati (`now + remaining`).
  final DateTime finishAt;

  /// DC'de ve %80'in altındayken %80'e kalan süre.
  final Duration? to80;
}

/// Oturum toplamları (hepsi null olabilir).
class SessionTotals {
  const SessionTotals({
    this.addedKwh,
    this.addedKm,
    this.addedPercent,
    this.elapsed,
    this.cost,
  });

  static const empty = SessionTotals();

  final double? addedKwh;
  final double? addedKm;
  final int? addedPercent;
  final Duration? elapsed;

  /// Elektrik fiyatı girildiyse `addedKwh × fiyat` (₺).
  final double? cost;
}

/// Ekranların kullandığı tek parça çözümleme sonucu.
class ChargeSnapshot {
  const ChargeSnapshot({
    required this.phase,
    required this.now,
    required this.targetPercent,
    this.rawMode,
    this.soc,
    this.rangeKm,
    this.capacityKwh,
    this.powerKw,
    this.type = ChargeType.unknown,
    this.rangeRateKmPerHour,
    this.eta,
    this.totals = SessionTotals.empty,
    this.run = ChargeRun.empty,
    this.pricePerKwh,
    this.dataAt,
    this.interruptions = const [],
  });

  final ChargePhase phase;
  final DateTime now;
  final int targetPercent;
  final String? rawMode;
  final int? soc;
  final double? rangeKm;
  final double? capacityKwh;
  final double? powerKw;
  final ChargeType type;
  final double? rangeRateKmPerHour;
  final ChargeEta? eta;
  final SessionTotals totals;

  /// Güncel oturumun şarj örnekleri (grafik için).
  final ChargeRun run;
  final double? pricePerKwh;

  /// Araç verisinin zaman damgası.
  final DateTime? dataAt;

  /// Güncel oturumdaki kesintiler.
  final List<ChargeInterruption> interruptions;

  bool get isCharging => phase == ChargePhase.charging;

  /// Şarj var ama güç henüz hesaplanamadı.
  bool get measuring => isCharging && powerKw == null;

  /// CHRGMODE_PRECHARGE.
  bool get isPrecharge => (rawMode ?? '').toUpperCase() == 'CHRGMODE_PRECHARGE';
}

abstract final class ChargeEstimator {
  static const Duration powerWindow = Duration(minutes: 30);
  static const Duration minSpan = Duration(minutes: 3);
  static const double minDeltaKwh = 0.2;
  static const double minDeltaKm = 1.0;

  /// Bunun üstündeki eğim aykırı (veri sıçraması) kabul edilir.
  static const double maxPlausibleKw = 350;
  static const double maxPlausibleKmPerHour = 2000;

  /// AC / DC ayrım eşiği (kW).
  static const double acMaxKw = 11.5;

  /// DC'de bu yüzdenin üstünde güç düşer.
  static const int taperFromPercent = 80;
  static const double taperFactor = 0.35;

  /// Uzun menzil brüt kapasite (kWh); standart: 52.4.
  static const double longRangeKwh = 88.5;
  static const double standardKwh = 52.4;

  // -------------------------------------------------------------------------
  // Kapasite
  // -------------------------------------------------------------------------

  /// Örneklerden `enerji / % × 100` medyanı (% ≥ 10). Yoksa [navCapacityKwh],
  /// o da yoksa model varsayılanı; hiçbiri yoksa null.
  static double? capacityKwh(
    Iterable<ChargeSample> samples, {
    double? navCapacityKwh,
    String? model,
  }) {
    final values = <double>[];
    for (final s in samples) {
      final soc = s.soc;
      final e = s.energyKwh;
      if (soc == null || e == null || soc < 10 || e <= 0) continue;
      final c = e / soc * 100;
      if (c >= 30 && c <= 150) values.add(c);
    }
    if (values.isNotEmpty) return _median(values);
    if (navCapacityKwh != null && navCapacityKwh > 0) return navCapacityKwh;
    return modelDefaultCapacityKwh(model);
  }

  /// Model adına göre varsayılan kapasite; bilinmiyorsa null.
  static double? modelDefaultCapacityKwh(String? model) {
    final m = (model ?? '').toUpperCase();
    if (VehicleModelCodes.all.any(m.contains)) return longRangeKwh;
    return null;
  }

  // -------------------------------------------------------------------------
  // Güç / hız
  // -------------------------------------------------------------------------

  /// Son 30 dk'lık örnekler: oturumdaki TÜM örnekler (kısa kesintiler dahil).
  /// [samples] zaman sıralı bir oturum dizisi olmalıdır.
  static List<ChargeSample> _window(List<ChargeSample> samples) {
    if (samples.isEmpty) return const [];
    final from = samples.last.at.subtract(powerWindow);
    return [
      for (final s in samples)
        if (!s.at.isBefore(from)) s,
    ];
  }

  /// Şarj gücü (kW) tahmini; ölçülemiyorsa null ("ölçülüyor").
  static double? powerKw(List<ChargeSample> samples, {double? capacityKwh}) {
    final window = _window(samples);
    if (window.length < 2) return null;

    // 1) Enerji (kWh) doğrusal regresyonu.
    final energy = [
      for (final s in window)
        if (s.energyKwh != null) (s.at, s.energyKwh!),
    ];
    if (energy.length >= 2 &&
        energy.last.$1.difference(energy.first.$1) >= minSpan &&
        energy.last.$2 - energy.first.$2 >= minDeltaKwh) {
      final slope = _slopePerHour(energy);
      if (_plausible(slope, maxPlausibleKw)) return slope;
    }

    // 2) Yüzde × kapasite ile aynı hesap.
    if (capacityKwh != null && capacityKwh > 0) {
      final pct = [
        for (final s in window)
          if (s.soc != null) (s.at, s.soc! * capacityKwh / 100),
      ];
      final firstSoc = window.firstWhere(
        (s) => s.soc != null,
        orElse: () => window.first,
      );
      final lastSoc = window.lastWhere(
        (s) => s.soc != null,
        orElse: () => window.last,
      );
      if (pct.length >= 2 &&
          pct.last.$1.difference(pct.first.$1) >= minSpan &&
          (lastSoc.soc ?? 0) - (firstSoc.soc ?? 0) >= 1) {
        final slope = _slopePerHour(pct);
        if (_plausible(slope, maxPlausibleKw)) return slope;
      }
    }
    return null;
  }

  /// Menzil kazanım hızı (km/sa); ölçülemiyorsa null.
  static double? rangeRateKmPerHour(List<ChargeSample> samples) {
    final window = _window(samples);
    final pts = [
      for (final s in window)
        if (s.rangeKm != null) (s.at, s.rangeKm!),
    ];
    if (pts.length < 2) return null;
    if (pts.last.$1.difference(pts.first.$1) < minSpan) return null;
    if (pts.last.$2 - pts.first.$2 < minDeltaKm) return null;
    final slope = _slopePerHour(pts);
    return _plausible(slope, maxPlausibleKmPerHour) ? slope : null;
  }

  /// ≤ 11.5 kW → AC (yavaş), üstü → DC (hızlı), null → bilinmiyor.
  static ChargeType chargeType(double? kw) {
    if (kw == null) return ChargeType.unknown;
    return kw <= acMaxKw ? ChargeType.ac : ChargeType.dc;
  }

  // -------------------------------------------------------------------------
  // ETA
  // -------------------------------------------------------------------------

  /// Hedef %'ye tahmini kalan süre. Güç/kapasite/yüzde yoksa null.
  ///
  /// AC → doğrusal. DC → %80'e kadar ölçülen güç, %80 üstü için güç × 0.35;
  /// ölçüm zaten %80 üstünde yapıldıysa güç olduğu gibi kullanılır.
  static ChargeEta? eta({
    required int? soc,
    required double? energyKwh,
    required double? capacityKwh,
    required double? powerKw,
    required int targetPercent,
    required DateTime now,
  }) {
    if (soc == null || capacityKwh == null || capacityKwh <= 0) return null;
    if (powerKw == null || powerKw <= 0) return null;
    if (soc >= targetPercent) {
      return ChargeEta(remaining: Duration.zero, finishAt: now);
    }
    // Hassas yüzde: enerji varsa onunla, yoksa kaba % ile.
    var pct = energyKwh != null
        ? energyKwh / capacityKwh * 100
        : soc.toDouble();
    if (pct.isNaN || pct > targetPercent) pct = soc.toDouble();
    pct = pct.clamp(0, 100);

    double hours;
    Duration? to80;
    final isDc = chargeType(powerKw) == ChargeType.dc;
    if (isDc && pct < taperFromPercent) {
      final lowEnd = math.min(targetPercent, taperFromPercent).toDouble();
      final t1 = capacityKwh * (lowEnd - pct) / 100 / powerKw;
      var t2 = 0.0;
      if (targetPercent > taperFromPercent) {
        t2 =
            capacityKwh *
            (targetPercent - taperFromPercent) /
            100 /
            (powerKw * taperFactor);
      }
      hours = t1 + t2;
      to80 = _hours(t1);
    } else {
      hours = capacityKwh * (targetPercent - pct) / 100 / powerKw;
    }
    final remaining = _hours(hours);
    return ChargeEta(
      remaining: remaining,
      finishAt: now.add(remaining),
      to80: to80,
    );
  }

  // -------------------------------------------------------------------------
  // Oturum toplamları / özet
  // -------------------------------------------------------------------------

  /// Oturum toplamları: eklenen kWh/km/%, geçen süre, maliyet.
  static SessionTotals totals(
    List<ChargeSample> run, {
    double? capacityKwh,
    double? pricePerKwh,
  }) {
    if (run.length < 2) return SessionTotals.empty;
    final first = run.first;
    final last = run.last;

    double? kwh;
    final e0 = _firstWhereOrNull(run, (s) => s.energyKwh != null)?.energyKwh;
    final e1 = _lastWhereOrNull(run, (s) => s.energyKwh != null)?.energyKwh;
    if (e0 != null && e1 != null) {
      kwh = e1 - e0;
    } else if (capacityKwh != null && first.soc != null && last.soc != null) {
      kwh = (last.soc! - first.soc!) * capacityKwh / 100;
    }
    if (kwh != null && kwh < 0) kwh = null;

    double? km;
    final r0 = _firstWhereOrNull(run, (s) => s.rangeKm != null)?.rangeKm;
    final r1 = _lastWhereOrNull(run, (s) => s.rangeKm != null)?.rangeKm;
    if (r0 != null && r1 != null) km = r1 - r0;
    if (km != null && km < 0) km = null;

    int? pct;
    if (first.soc != null && last.soc != null) {
      pct = last.soc! - first.soc!;
      if (pct < 0) pct = null;
    }

    return SessionTotals(
      addedKwh: kwh,
      addedKm: km,
      addedPercent: pct,
      elapsed: last.at.difference(first.at),
      cost: (kwh != null && pricePerKwh != null) ? kwh * pricePerKwh : null,
    );
  }

  /// Saklamaya/göstermeye değer oturum mu: en az 1 dk sürmeli ve enerji (yoksa
  /// yüzde) eklemiş olmalı. 0 kWh / 0 dk parça oturumlar elenir.
  static bool isMeaningful(ChargeSession s) {
    if (s.duration < const Duration(minutes: 1)) return false;
    if (s.addedKwh != null) return s.addedKwh! > 0;
    final a = s.startSoc;
    final b = s.endSoc;
    return a != null && b != null && b > a;
  }

  /// Biten oturumun özeti. En az 2 şarj örneği yoksa null.
  static ChargeSession? summarize(ChargeRun run, {double? capacityKwh}) {
    final s = run.samples;
    if (s.length < 2) return null;
    final t = totals(s, capacityKwh: capacityKwh);
    final elapsed = t.elapsed ?? Duration.zero;
    double? avg;
    if (t.addedKwh != null && t.addedKwh! > 0 && elapsed >= minSpan) {
      final v = t.addedKwh! / (elapsed.inSeconds / 3600);
      if (_plausible(v, maxPlausibleKw)) avg = v;
    }
    return ChargeSession(
      startAt: s.first.at,
      endAt: s.last.at,
      startSoc: s.first.soc,
      endSoc: s.last.soc,
      addedKwh: t.addedKwh,
      addedKm: t.addedKm,
      avgKw: avg,
      type: chargeType(avg),
      startKnown: run.startKnown,
      interruptions: interruptions(s, includeOngoing: false),
    );
  }

  /// Oturumdaki kesintiler: iki şarj örneği arasındaki ardışık şarj-dışı
  /// örnekler tek kesintidir (başlangıç = önceki şarj örneği, bitiş = şarjın
  /// sürdüğü ilk örnek; mod = en kötü mod). [includeOngoing] açıkken, oturum
  /// sonunda hâlâ süren kesinti son örneğe kadar eklenir.
  static List<ChargeInterruption> interruptions(
    List<ChargeSample> run, {
    bool includeOngoing = true,
  }) {
    final out = <ChargeInterruption>[];
    int? lastCharge;
    int? pendingFrom;
    var worst = 'STANDBY';
    for (var i = 0; i < run.length; i++) {
      final s = run[i];
      if (s.charging) {
        if (pendingFrom != null) {
          out.add(
            ChargeInterruption(
              start: run[pendingFrom].at,
              end: s.at,
              mode: worst,
            ),
          );
          pendingFrom = null;
        }
        lastCharge = i;
      } else if (lastCharge != null) {
        final mode = ChargeInterruption.modeName(s.chargeModeRaw);
        if (pendingFrom == null) {
          pendingFrom = lastCharge;
          worst = mode;
        } else if (ChargeInterruption.rank(mode) >
            ChargeInterruption.rank(worst)) {
          worst = mode;
        }
      }
    }
    if (includeOngoing && pendingFrom != null) {
      out.add(
        ChargeInterruption(
          start: run[pendingFrom].at,
          end: run.last.at,
          mode: worst,
        ),
      );
    }
    return out;
  }

  // -------------------------------------------------------------------------
  // Tek parça çözümleme
  // -------------------------------------------------------------------------

  /// Özet + saklı örneklerden ekranların ihtiyacı olan her şeyi üretir.
  ///
  /// Faz kararı:
  ///  * Özet şarjda VEYA süren bir oturum varsa (son şarj örneği ≤ 20 dk önce)
  ///    → [ChargePhase.charging]; en son örnek STANDBY/ERROR/INIT/READY2CHARGE
  ///    olsa bile ("kısa kesinti" kullanıcıya gösterilmez).
  ///  * Oturum yoksa: READY2CHARGE/INIT → ready; son mod ERROR ve kesintisiz
  ///    ERROR ≥ 10 dk sürmüşse → error; aksi hâlde none.
  static ChargeSnapshot analyze({
    required VehicleSummary summary,
    required List<ChargeSample> samples,
    required DateTime now,
    int targetPercent = 100,
    double? pricePerKwh,
  }) {
    // Özetin kendi örneğini (henüz depoya yazılmamış olabilir) sona ekle.
    final current = ChargeSample.fromSummary(summary, fallbackNow: now);
    final all = [
      ...samples,
      if (samples.isEmpty || current.at.isAfter(samples.last.at)) current,
    ];
    final run = ChargeRun.trailing(all);
    final phase = _phase(summary, all, run);
    final active = phase == ChargePhase.charging;

    final capacity = capacityKwh(
      all,
      navCapacityKwh: summary.batteryCapacityKwh,
      model: summary.model,
    );
    final power = active ? powerKw(run.samples, capacityKwh: capacity) : null;
    final energy = summary.batteryEnergyKwhRaw ?? summary.batteryEnergyKwh;
    return ChargeSnapshot(
      phase: phase,
      now: now,
      targetPercent: targetPercent,
      rawMode: summary.chargeModeRaw,
      soc: summary.batteryPercent,
      rangeKm: summary.range?.raw,
      capacityKwh: capacity,
      powerKw: power,
      type: chargeType(power),
      rangeRateKmPerHour: active ? rangeRateKmPerHour(run.samples) : null,
      eta: active
          ? eta(
              soc: summary.batteryPercent,
              energyKwh: energy,
              capacityKwh: capacity,
              powerKw: power,
              targetPercent: targetPercent,
              now: now,
            )
          : null,
      totals: totals(
        run.samples,
        capacityKwh: capacity,
        pricePerKwh: pricePerKwh,
      ),
      run: run,
      pricePerKwh: pricePerKwh,
      dataAt: DateTime.tryParse(summary.lastSyncAt ?? '') ?? summary.fetchedAt,
      interruptions: active ? interruptions(run.samples) : const [],
    );
  }

  static ChargePhase _phase(
    VehicleSummary summary,
    List<ChargeSample> all,
    ChargeRun run,
  ) {
    if (summary.isCharging || !run.isEmpty) return ChargePhase.charging;
    final key = (summary.chargeModeRaw ?? '').trim().toUpperCase();
    switch (key) {
      case 'CHRGMODE_READY2CHARGE':
      case 'CHRGMODE_INIT':
        return ChargePhase.ready;
      case 'CHRGMODE_ERROR':
      case 'CHRGMODE_FAULT':
        return errorLasted(all) >= kErrorHold
            ? ChargePhase.error
            : ChargePhase.none;
    }
    return ChargePhase.none;
  }

  /// Sondaki kesintisiz ERROR örneklerinin ilkinden sonuncusuna süre
  /// (son örnek ERROR değilse sıfır).
  static Duration errorLasted(List<ChargeSample> all) {
    bool isError(ChargeSample s) {
      final k = (s.chargeModeRaw ?? '').toUpperCase();
      return k == 'CHRGMODE_ERROR' || k == 'CHRGMODE_FAULT';
    }

    if (all.isEmpty || !isError(all.last)) return Duration.zero;
    var i = all.length - 1;
    while (i > 0 && isError(all[i - 1])) {
      i--;
    }
    return all.last.at.difference(all[i].at);
  }

  // -------------------------------------------------------------------------
  // Yardımcılar
  // -------------------------------------------------------------------------

  static bool _plausible(double? v, double max) =>
      v != null && v.isFinite && v > 0 && v <= max;

  static Duration _hours(double h) =>
      Duration(seconds: (h.isFinite && h > 0 ? h * 3600 : 0).round());

  static double _median(List<double> v) {
    final s = [...v]..sort();
    final mid = s.length ~/ 2;
    return s.length.isOdd ? s[mid] : (s[mid - 1] + s[mid]) / 2;
  }

  /// En küçük kareler eğimi: değer birimi / saat.
  static double? _slopePerHour(List<(DateTime, double)> pts) {
    if (pts.length < 2) return null;
    final t0 = pts.first.$1;
    final xs = [
      for (final p in pts) p.$1.difference(t0).inMicroseconds / 3.6e9,
    ];
    final ys = [for (final p in pts) p.$2];
    final n = pts.length;
    final mx = xs.reduce((a, b) => a + b) / n;
    final my = ys.reduce((a, b) => a + b) / n;
    var sxx = 0.0;
    var sxy = 0.0;
    for (var i = 0; i < n; i++) {
      sxx += (xs[i] - mx) * (xs[i] - mx);
      sxy += (xs[i] - mx) * (ys[i] - my);
    }
    if (sxx == 0) return null;
    return sxy / sxx;
  }

  static T? _firstWhereOrNull<T>(List<T> l, bool Function(T) test) {
    for (final e in l) {
      if (test(e)) return e;
    }
    return null;
  }

  static T? _lastWhereOrNull<T>(List<T> l, bool Function(T) test) {
    for (var i = l.length - 1; i >= 0; i--) {
      if (test(l[i])) return l[i];
    }
    return null;
  }
}
