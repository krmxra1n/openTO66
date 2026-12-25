/// Olay motoru (spec §5): önceki durum + yeni özet → olaylar. SAF Dart; ağ,
/// bildirim ve depolama bilmez, bu yüzden tamamen test edilebilir.
///
/// Şarj oturumu / kesinti kuralları YENİDEN YAZILMAZ: [ChargeRun], [kSessionGap],
/// [kErrorHold], [ChargeEstimator] kullanılır (CHARGING-SPEC).
///
/// Kararlar:
///  * İlk çalıştırmada olay üretilmez; mevcut durum "zaten bildirildi" sayılarak
///    temel durum alınır.
///  * Oturum kimliği = oturumun ilk şarj örneğinin zaman damgası (ms). Aynı
///    oturumda aynı olay bir kez bildirilir.
///  * Şarj sırasındaki kısa STANDBY/ERROR kesintileri olay ÜRETMEZ; yalnızca
///    oturumda ≥3 kesinti olursa `chargeInterruptions` (varsayılan kapalı).
///  * Hedef %100 ise `chargeTargetReached` üretilmez (`chargeCompleted` kapsar).
///  * Oturum, son şarj örneğinden [kSessionGap] sonra biter; uygulama iki tur
///    arasında tüm oturumu kaçırdıysa yalnızca bitiş olayı üretilir.
///  * Oturum hata ile bittiyse (kuyrukta ERROR/FAULT) `chargeStoppedEarly`
///    üretilmez; hata ≥ [kErrorHold] sürerse `chargeError` üretilir.
///
/// GÜVENLİK: Olaylar ve durum yalnızca sayı/enum/zaman taşır; VIN, plaka,
/// konum, token YOKTUR.
library;

import '../charging/charge_estimator.dart';
import '../charging/charge_models.dart';
import '../cloud/models.dart';

enum VehicleEventType {
  chargeStarted(defaultEnabled: true),
  pluggedNotCharging(defaultEnabled: true),
  chargeTargetReached(defaultEnabled: true),
  chargeCompleted(defaultEnabled: true),
  chargeStoppedEarly(defaultEnabled: true),
  chargeError(defaultEnabled: true, alwaysLoud: true, highPriority: true),
  chargeInterruptions(defaultEnabled: false),
  lowBattery12v(defaultEnabled: true, highPriority: true),
  lowHvBattery(defaultEnabled: true, highPriority: true),
  otaAvailable(defaultEnabled: true),
  sessionExpired(
    defaultEnabled: true,
    alwaysLoud: true,
    highPriority: true,
    canDisable: false,
  );

  const VehicleEventType({
    required this.defaultEnabled,
    this.alwaysLoud = false,
    this.highPriority = false,
    this.canDisable = true,
  });

  final bool defaultEnabled;

  /// Sessiz saatlerde de sesli (spec §5).
  final bool alwaysLoud;

  /// Android "Uyarılar" kanalı (yüksek önem); aksi hâlde "Şarj".
  final bool highPriority;

  /// Kullanıcı kapatabilir mi (sessionExpired kapatılamaz).
  final bool canDisable;
}

/// Motorun ürettiği tek olay. Yalnızca sayısal/enum alanlar.
class VehicleEvent {
  const VehicleEvent(
    this.type, {
    this.soc,
    this.addedKwh,
    this.rangeKm,
    this.count,
    this.percent12v,
  });

  final VehicleEventType type;
  final int? soc;
  final double? addedKwh;
  final double? rangeKm;

  /// Kesinti sayısı.
  final int? count;
  final int? percent12v;

  @override
  String toString() => 'VehicleEvent(${type.name})';
}

/// Tekrar önleme + temel durum. Prefs'e JSON olarak yazılır (hassas veri yok).
class MonitorState {
  const MonitorState({
    this.initialized = false,
    this.watermarkMs,
    this.sessionId,
    this.startedFor,
    this.targetFor,
    this.interruptionsFor,
    this.endedFor,
    this.pluggedSince,
    this.errorSince,
    this.low12vAtMs,
    this.lowHvAtMs,
    this.otaCount,
    this.otaCheckedAtMs,
    this.needsLogin = false,
    this.lastRunAtMs,
    this.lastRunResult,
  });

  final bool initialized;

  /// En son işlenen örneğin zamanı (ms).
  final int? watermarkMs;

  /// Süren oturum kimliği.
  final int? sessionId;

  /// Olayı bildirilen oturum kimlikleri.
  final int? startedFor;
  final int? targetFor;
  final int? interruptionsFor;
  final int? endedFor;

  /// Bildirilen "fiş takılı" / "hata" dönemlerinin başlangıç zamanı (ms).
  final int? pluggedSince;
  final int? errorSince;

  final int? low12vAtMs;
  final int? lowHvAtMs;

  /// Son bilinen OTA bekleyen güncelleme sayısı.
  final int? otaCount;
  final int? otaCheckedAtMs;

  /// Oturum yenilenmeli (invalid_grant) bildirildi mi.
  final bool needsLogin;

  /// Arayüzdeki "Son arka plan kontrolü".
  final int? lastRunAtMs;

  /// Sonuç kodu: ok / signedOut / needsLogin / offline / skipped ...
  final String? lastRunResult;

  static const Object _keep = Object();

  MonitorState copyWith({
    bool? initialized,
    Object? watermarkMs = _keep,
    Object? sessionId = _keep,
    Object? startedFor = _keep,
    Object? targetFor = _keep,
    Object? interruptionsFor = _keep,
    Object? endedFor = _keep,
    Object? pluggedSince = _keep,
    Object? errorSince = _keep,
    Object? low12vAtMs = _keep,
    Object? lowHvAtMs = _keep,
    Object? otaCount = _keep,
    Object? otaCheckedAtMs = _keep,
    bool? needsLogin,
    Object? lastRunAtMs = _keep,
    Object? lastRunResult = _keep,
  }) {
    int? i(Object? v, int? old) => identical(v, _keep) ? old : v as int?;
    return MonitorState(
      initialized: initialized ?? this.initialized,
      watermarkMs: i(watermarkMs, this.watermarkMs),
      sessionId: i(sessionId, this.sessionId),
      startedFor: i(startedFor, this.startedFor),
      targetFor: i(targetFor, this.targetFor),
      interruptionsFor: i(interruptionsFor, this.interruptionsFor),
      endedFor: i(endedFor, this.endedFor),
      pluggedSince: i(pluggedSince, this.pluggedSince),
      errorSince: i(errorSince, this.errorSince),
      low12vAtMs: i(low12vAtMs, this.low12vAtMs),
      lowHvAtMs: i(lowHvAtMs, this.lowHvAtMs),
      otaCount: i(otaCount, this.otaCount),
      otaCheckedAtMs: i(otaCheckedAtMs, this.otaCheckedAtMs),
      needsLogin: needsLogin ?? this.needsLogin,
      lastRunAtMs: i(lastRunAtMs, this.lastRunAtMs),
      lastRunResult: identical(lastRunResult, _keep)
          ? this.lastRunResult
          : lastRunResult as String?,
    );
  }

  Map<String, Object?> toJson() => {
    'init': initialized ? 1 : 0,
    if (watermarkMs != null) 'wm': watermarkMs,
    if (sessionId != null) 'sid': sessionId,
    if (startedFor != null) 'st': startedFor,
    if (targetFor != null) 'tg': targetFor,
    if (interruptionsFor != null) 'in': interruptionsFor,
    if (endedFor != null) 'en': endedFor,
    if (pluggedSince != null) 'pl': pluggedSince,
    if (errorSince != null) 'er': errorSince,
    if (low12vAtMs != null) 'l12': low12vAtMs,
    if (lowHvAtMs != null) 'lhv': lowHvAtMs,
    if (otaCount != null) 'ota': otaCount,
    if (otaCheckedAtMs != null) 'otat': otaCheckedAtMs,
    'nl': needsLogin ? 1 : 0,
    if (lastRunAtMs != null) 'lr': lastRunAtMs,
    if (lastRunResult != null) 'lrr': lastRunResult,
  };

  static MonitorState fromJson(Object? json) {
    if (json is! Map) return const MonitorState();
    int? n(String k) => json[k] is int ? json[k] as int : null;
    final r = json['lrr'];
    return MonitorState(
      initialized: json['init'] == 1,
      watermarkMs: n('wm'),
      sessionId: n('sid'),
      startedFor: n('st'),
      targetFor: n('tg'),
      interruptionsFor: n('in'),
      endedFor: n('en'),
      pluggedSince: n('pl'),
      errorSince: n('er'),
      low12vAtMs: n('l12'),
      lowHvAtMs: n('lhv'),
      otaCount: n('ota'),
      otaCheckedAtMs: n('otat'),
      needsLogin: json['nl'] == 1,
      lastRunAtMs: n('lr'),
      lastRunResult: r is String ? r : null,
    );
  }
}

/// Motor girdisi.
class MonitorInput {
  const MonitorInput({
    required this.summary,
    required this.samples,
    required this.now,
    this.targetPercent = 100,
    this.otaCount,
  });

  final VehicleSummary summary;

  /// Depodaki örnekler (özetin kendi örneği yoksa motor sona sanal ekler).
  final List<ChargeSample> samples;
  final DateTime now;

  /// Şarj hedefi (ChargingPrefs; yalnızca tahmin/bildirim eşiği).
  final int targetPercent;

  /// Bekleyen OTA güncelleme sayısı; alınamadıysa null.
  final int? otaCount;
}

class MonitorOutcome {
  const MonitorOutcome(this.events, this.state);

  final List<VehicleEvent> events;
  final MonitorState state;
}

abstract final class MonitorEngine {
  /// 12V eşiği ve en sık bildirim aralığı.
  static const int low12vPercent = 60;
  static const Duration low12vEvery = Duration(hours: 24);

  /// Şarj dışı HV eşiği ve aralığı.
  static const int lowHvPercent = 15;
  static const Duration lowHvEvery = Duration(hours: 12);

  /// "Fiş takılı ama şarj başlamadı" bekleme süresi.
  static const Duration pluggedHold = Duration(minutes: 10);

  /// Oturumda bu sayıda kesintide (≥) bildirilir.
  static const int interruptionThreshold = 3;

  static MonitorOutcome evaluate(MonitorState prev, MonitorInput input) {
    final s = input.summary;
    final now = input.now;
    final current = ChargeSample.fromSummary(s, fallbackNow: now);
    final samples = input.samples;
    final all = [
      ...samples,
      if (samples.isEmpty || current.at.isAfter(samples.last.at)) current,
    ];
    final run = ChargeRun.trailing(all);
    final clusters = ChargeRun.clusters(all);
    final int? activeId = run.isEmpty
        ? null
        : run.samples.first.at.millisecondsSinceEpoch;
    final target = input.targetPercent;
    final soc = s.batteryPercent;
    final watermark = all.last.at.millisecondsSinceEpoch;

    // Kapanmış son küme (süren küme hariç).
    final closedClusters = activeId == null
        ? clusters
        : (clusters.isEmpty
              ? clusters
              : clusters.sublist(0, clusters.length - 1));
    final (int, int)? closed = closedClusters.isEmpty
        ? null
        : closedClusters.last;
    final int? closedId = closed == null
        ? null
        : all[closed.$1].at.millisecondsSinceEpoch;

    final readyStart = activeId == null ? _readyTailStart(all) : null;
    final readyId = readyStart == null
        ? null
        : all[readyStart].at.millisecondsSinceEpoch;
    final readyLasted = readyStart == null
        ? Duration.zero
        : all.last.at.difference(all[readyStart].at);
    final errStart = activeId == null ? _errorTailStart(all) : null;
    final errId = errStart == null
        ? null
        : all[errStart].at.millisecondsSinceEpoch;
    final errLasted = ChargeEstimator.errorLasted(all);

    final lv = s.lowVoltagePercent;
    final low12 = lv != null && lv <= low12vPercent;
    final lowHv =
        activeId == null && !s.isCharging && soc != null && soc <= lowHvPercent;

    // ---------------------------------------------------------- temel durum
    if (!prev.initialized) {
      final interruptionCount = run.isEmpty
          ? 0
          : ChargeEstimator.interruptions(run.samples).length;
      final base = MonitorState(
        initialized: true,
        watermarkMs: watermark,
        sessionId: activeId,
        startedFor: activeId,
        targetFor: (activeId != null && soc != null && soc >= target)
            ? activeId
            : null,
        interruptionsFor: interruptionCount >= interruptionThreshold
            ? activeId
            : null,
        endedFor: closedId,
        pluggedSince: (readyId != null && readyLasted >= pluggedHold)
            ? readyId
            : null,
        errorSince: (errId != null && errLasted >= kErrorHold) ? errId : null,
        low12vAtMs: low12 ? now.millisecondsSinceEpoch : null,
        lowHvAtMs: lowHv ? now.millisecondsSinceEpoch : null,
        otaCount: input.otaCount,
        otaCheckedAtMs: input.otaCount == null
            ? null
            : now.millisecondsSinceEpoch,
        lastRunAtMs: prev.lastRunAtMs,
        lastRunResult: prev.lastRunResult,
      );
      return MonitorOutcome(const [], base);
    }

    final events = <VehicleEvent>[];
    var st = prev.copyWith(needsLogin: false, watermarkMs: watermark);

    // -------------------------------------------------- bitmiş oturum olayları
    if (closed != null && closedId != null && closedId != prev.endedFor) {
      final wasTracked = closedId == prev.sessionId;
      final missed = closedId > (prev.watermarkMs ?? 0);
      final cRun = ChargeRun.ofCluster(all, closed);
      if ((wasTracked || missed) && (wasTracked || cRun.samples.length >= 2)) {
        final tail = all.sublist(closed.$2 + 1);
        final endSoc = cRun.lastCharge?.soc ?? soc;
        final summary = ChargeEstimator.summarize(cRun);
        final completed =
            (endSoc != null && endSoc >= 99) ||
            tail.any(
              (t) => (t.chargeModeRaw ?? '').toUpperCase().contains('COMPLETE'),
            );
        final errorTail = tail.any(_isErrorSample);
        if (completed) {
          final kwh = summary?.addedKwh;
          events.add(
            VehicleEvent(
              VehicleEventType.chargeCompleted,
              soc: endSoc,
              addedKwh: (kwh != null && kwh > 0) ? kwh : null,
            ),
          );
        } else if (!errorTail && (endSoc == null || endSoc < target)) {
          events.add(
            VehicleEvent(VehicleEventType.chargeStoppedEarly, soc: endSoc),
          );
        }
        final count = ChargeEstimator.interruptions(
          cRun.samples,
          includeOngoing: false,
        ).length;
        if (count >= interruptionThreshold &&
            prev.interruptionsFor != closedId) {
          events.add(
            VehicleEvent(VehicleEventType.chargeInterruptions, count: count),
          );
        }
      }
      st = st.copyWith(
        endedFor: closedId,
        sessionId: closedId == prev.sessionId ? null : prev.sessionId,
      );
    }

    // --------------------------------------------------------- süren oturum
    if (activeId != null) {
      if (prev.startedFor != activeId) {
        events.add(VehicleEvent(VehicleEventType.chargeStarted, soc: soc));
        st = st.copyWith(startedFor: activeId);
      }
      st = st.copyWith(sessionId: activeId);
      if (target < 100 &&
          soc != null &&
          soc >= target &&
          prev.targetFor != activeId) {
        events.add(
          VehicleEvent(VehicleEventType.chargeTargetReached, soc: soc),
        );
        st = st.copyWith(targetFor: activeId);
      }
      final count = ChargeEstimator.interruptions(run.samples).length;
      if (count >= interruptionThreshold && prev.interruptionsFor != activeId) {
        events.add(
          VehicleEvent(VehicleEventType.chargeInterruptions, count: count),
        );
        st = st.copyWith(interruptionsFor: activeId);
      }
    }

    // ------------------------------------------- fiş takılı / hata (oturum yok)
    if (readyId != null &&
        readyLasted >= pluggedHold &&
        prev.pluggedSince != readyId) {
      events.add(const VehicleEvent(VehicleEventType.pluggedNotCharging));
      st = st.copyWith(pluggedSince: readyId);
    }
    if (errId != null && errLasted >= kErrorHold && prev.errorSince != errId) {
      events.add(VehicleEvent(VehicleEventType.chargeError, soc: soc));
      st = st.copyWith(errorSince: errId);
    }

    // --------------------------------------------------------- aküler / OTA
    if (low12) {
      final last = prev.low12vAtMs;
      if (last == null ||
          now.difference(DateTime.fromMillisecondsSinceEpoch(last)) >=
              low12vEvery) {
        events.add(
          VehicleEvent(VehicleEventType.lowBattery12v, percent12v: lv),
        );
        st = st.copyWith(low12vAtMs: now.millisecondsSinceEpoch);
      }
    }
    if (lowHv) {
      final last = prev.lowHvAtMs;
      if (last == null ||
          now.difference(DateTime.fromMillisecondsSinceEpoch(last)) >=
              lowHvEvery) {
        events.add(
          VehicleEvent(
            VehicleEventType.lowHvBattery,
            soc: soc,
            rangeKm: s.range?.raw,
          ),
        );
        st = st.copyWith(lowHvAtMs: now.millisecondsSinceEpoch);
      }
    }
    final ota = input.otaCount;
    if (ota != null) {
      final before = prev.otaCount;
      if (before == 0 && ota > 0) {
        events.add(const VehicleEvent(VehicleEventType.otaAvailable));
      }
      st = st.copyWith(
        otaCount: ota,
        otaCheckedAtMs: now.millisecondsSinceEpoch,
      );
    }
    return MonitorOutcome(events, st);
  }

  /// §4.3: refresh `invalid_grant`. Tek seferlik; giriş yapılana kadar tekrarlanmaz.
  static MonitorOutcome sessionExpired(MonitorState prev) {
    if (prev.needsLogin) return MonitorOutcome(const [], prev);
    return MonitorOutcome(const [
      VehicleEvent(VehicleEventType.sessionExpired),
    ], prev.copyWith(needsLogin: true));
  }

  /// Başarılı kimlik doğrulamadan sonra "oturum yenilenmeli" durumunu sıfırlar.
  static MonitorState clearNeedsLogin(MonitorState prev) =>
      prev.needsLogin ? prev.copyWith(needsLogin: false) : prev;

  // ------------------------------------------------------------ yardımcılar

  static bool _isErrorSample(ChargeSample s) {
    final k = (s.chargeModeRaw ?? '').toUpperCase();
    return k == 'CHRGMODE_ERROR' || k == 'CHRGMODE_FAULT';
  }

  static bool _isReadySample(ChargeSample s) {
    final k = (s.chargeModeRaw ?? '').toUpperCase();
    return !s.charging &&
        (k == 'CHRGMODE_READY2CHARGE' || k == 'CHRGMODE_INIT');
  }

  /// Sondaki kesintisiz READY2CHARGE/INIT örneklerinin ilk dizini (yoksa null).
  static int? _readyTailStart(List<ChargeSample> all) {
    if (all.isEmpty || !_isReadySample(all.last)) return null;
    var i = all.length - 1;
    while (i > 0 && _isReadySample(all[i - 1])) {
      i--;
    }
    return i;
  }

  /// Sondaki kesintisiz ERROR/FAULT örneklerinin ilk dizini (yoksa null).
  static int? _errorTailStart(List<ChargeSample> all) {
    if (all.isEmpty || !_isErrorSample(all.last)) return null;
    var i = all.length - 1;
    while (i > 0 && _isErrorSample(all[i - 1])) {
      i--;
    }
    return i;
  }
}
