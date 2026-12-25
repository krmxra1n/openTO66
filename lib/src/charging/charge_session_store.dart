/// Şarj örnekleri ve biten oturum özetleri için yerel (cihaz içi) depo.
///
/// GÜVENLİK: Yalnızca zaman, %, kWh, km ve bool/enum saklanır; VIN, plaka,
/// konum, token YOKTUR. Tek araç, genel anahtar. Hiçbir şey loglanmaz.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:shared_preferences/shared_preferences.dart';

import 'charge_estimator.dart';
import 'charge_models.dart';

/// Saklama anahtarları (hassas olmayan).
class ChargePrefKeys {
  ChargePrefKeys._();

  static const samples = 'charging.samples';
  static const sessions = 'charging.sessions';
  static const targetPercent = 'charging.targetPercent';
  static const pricePerKwh = 'charging.pricePerKwh';
}

/// Örnek ve oturum deposu. [prefs] null ise yalnızca bellekte tutulur.
///
/// Oturum kuralı: araç şarj sırasında kısa süreliğine STANDBY/ERROR vb.
/// bildirebilir (NORMAL); son şarj örneğinden [kSessionGap] (20 dk) geçmeden
/// tekrar şarj gelirse AYNI oturumdur. 20 dk'dan sonra oturum biter, bitiş =
/// son şarj örneği; oturum bir SONRAKİ örnek eklenirken kapatılıp saklanır.
class ChargeSessionStore extends ChangeNotifier {
  ChargeSessionStore({this._prefs}) {
    _load();
  }

  /// Örnekler bu süreden eskiyse (en yeni örneğe göre) atılır.
  static const Duration maxAge = Duration(hours: 48);

  /// En fazla saklanan örnek sayısı.
  static const int maxSamples = 400;

  /// En fazla saklanan biten oturum sayısı.
  static const int maxSessions = 20;

  final SharedPreferences? _prefs;
  final List<ChargeSample> _samples = [];
  final List<ChargeSession> _sessions = [];

  /// Zaman sıralı örnekler (değiştirilemez görünüm).
  List<ChargeSample> get samples => List.unmodifiable(_samples);

  /// Biten oturumlar, en yeni başta.
  List<ChargeSession> get sessions => List.unmodifiable(_sessions);

  /// Süren oturum (son şarj örneği ≤ 20 dk önce; kesinti örnekleri dahil);
  /// yoksa boş.
  ChargeRun get currentRun => ChargeRun.trailing(_samples);

  /// Örnek ekler. Aynı (veya daha eski) zaman damgası eklenmez → false.
  bool add(ChargeSample sample) {
    if (_samples.isNotEmpty && !sample.at.isAfter(_samples.last.at)) {
      return false;
    }
    _closeIfEnded(sample.at);
    _samples.add(sample);
    _prune();
    _save();
    notifyListeners();
    return true;
  }

  /// Diskten yeniden yükler: arka plan izolatı örnek yazmış olabilir (uygulama
  /// öne dönünce çağrılır; aksi hâlde bellekteki eski liste onların üzerine yazar).
  Future<void> refreshFromDisk() async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.reload();
    _samples.clear();
    _sessions.clear();
    _load();
    notifyListeners();
  }

  /// Tüm örnek ve oturumları siler.
  void clear() {
    _samples.clear();
    _sessions.clear();
    _save();
    notifyListeners();
  }

  // ---- Oturum kapatma ----

  /// [nextAt] zamanlı yeni örnek, son şarj örneğinden 20 dk'dan fazla sonraysa
  /// önceki oturumu kapatıp saklar (bitiş = son şarj örneği).
  void _closeIfEnded(DateTime nextAt) {
    final cl = ChargeRun.clusters(_samples);
    if (cl.isEmpty) return;
    final last = cl.last;
    final lastCharge = _samples[last.$2];
    if (nextAt.difference(lastCharge.at) <= kSessionGap) return;
    if (_sessions.any((s) => s.endAt == lastCharge.at)) return; // zaten kayıtlı
    final session = ChargeEstimator.summarize(
      ChargeRun.ofCluster(_samples, last),
      capacityKwh: ChargeEstimator.capacityKwh(_samples),
    );
    if (session == null || !ChargeEstimator.isMeaningful(session)) return;
    _sessions.insert(0, session);
    _capSessions();
  }

  void _capSessions() {
    _sessions.sort((a, b) => b.startAt.compareTo(a.startAt));
    if (_sessions.length > maxSessions) {
      _sessions.removeRange(maxSessions, _sessions.length);
    }
  }

  // ---- Budama ----

  void _prune() {
    if (_samples.isEmpty) return;
    final cutoff = _samples.last.at.subtract(maxAge);
    _samples.removeWhere((s) => s.at.isBefore(cutoff));

    // Sayı sınırı: önce süren oturumdan ÖNCEKİ en eski örnekler atılır. Hâlâ
    // fazlaysa süren (uzun) oturum seyreltilir: başlangıç dayanakları (ilk örnek
    // ve ondan önceki) ile en yeni 30 örnek korunur, geri kalanlardan komşuları
    // arasındaki aralık en küçük olan atılır; böylece oturum 20 dk boşluk
    // kuralıyla bölünmez.
    var guard = 0;
    while (_samples.length > maxSamples && guard++ < maxSamples) {
      final run = ChargeRun.trailing(_samples);
      final runStart = run.isEmpty
          ? _samples.length
          : _samples.length - run.samples.length;
      if (run.isEmpty || runStart - 1 > 0) {
        _samples.removeAt(0);
        continue;
      }
      var best = -1;
      Duration? bestSpan;
      for (var i = runStart + 1; i < _samples.length - 30; i++) {
        final span = _samples[i + 1].at.difference(_samples[i - 1].at);
        if (bestSpan == null || span < bestSpan) {
          bestSpan = span;
          best = i;
        }
      }
      if (best < 0) {
        _samples.removeAt(runStart + 1 < _samples.length ? runStart + 1 : 0);
      } else {
        _samples.removeAt(best);
      }
    }
  }

  // ---- Kalıcılık ----

  void _load() {
    final prefs = _prefs;
    if (prefs == null) return;
    var stored = <ChargeSession>[];
    try {
      final rawSamples = prefs.getString(ChargePrefKeys.samples);
      if (rawSamples != null) {
        final list = jsonDecode(rawSamples);
        if (list is List) {
          for (final e in list) {
            final s = ChargeSample.fromJson(e);
            if (s != null) _samples.add(s);
          }
          _samples.sort((a, b) => a.at.compareTo(b.at));
        }
      }
      final rawSessions = prefs.getString(ChargePrefKeys.sessions);
      if (rawSessions != null) {
        final list = jsonDecode(rawSessions);
        if (list is List) {
          for (final e in list) {
            final s = ChargeSession.fromJson(e);
            if (s != null) stored.add(s);
          }
        }
      }
    } on FormatException {
      // Bozuk kayıt: temiz başla (içerik loglanmaz).
      _samples.clear();
      stored = [];
    }
    _prune();
    _sessions
      ..clear()
      ..addAll(_migrate(stored));
    _capSessions();
  }

  /// Kayıtlı oturumları güncel kurala göre düzeltir: eski sürümde her kısa
  /// kesintide bölünmüş "parça" oturumlar örneklerden yeniden kurulur veya
  /// (örnek kalmadıysa) 20 dk kuralıyla birleştirilir; 0 kWh / 0 dk oturumlar
  /// atılır.
  List<ChargeSession> _migrate(List<ChargeSession> stored) {
    // 1) Örneklerden kapanmış oturumlar.
    final rebuilt = <ChargeSession>[];
    final clusters = ChargeRun.clusters(_samples);
    final cap = ChargeEstimator.capacityKwh(_samples);
    for (final c in clusters) {
      final closed =
          c != clusters.last ||
          _samples.last.at.difference(_samples[c.$2].at) > kSessionGap;
      if (!closed) continue;
      final s = ChargeEstimator.summarize(
        ChargeRun.ofCluster(_samples, c),
        capacityKwh: cap,
      );
      if (s != null) rebuilt.add(s);
    }
    // 2) Kayıtlı oturumlar: örneklerden kurulanla aynı bitişe sahip ve en az o
    //    kadar kapsayıcıysa kayıtlı olan (önceden budanmış başlangıcı olabilir)
    //    tercih edilir. Daha kısaysa (eski parça) kurulan geçerlidir. Örnek
    //    aralığında kalıp hiçbiriyle eşleşmeyenler eski parçalardır → atılır.
    final rebuiltByEnd = {for (final r in rebuilt) r.endAt: r};
    final from = _samples.isEmpty
        ? null
        : _samples.first.at.subtract(kSessionGap);
    final to = _samples.isEmpty ? null : _samples.last.at;
    final keptStored = <ChargeSession>[];
    final loose = <ChargeSession>[]; // örnekle desteklenmeyen (eski) kayıtlar
    for (final s in stored) {
      final r = rebuiltByEnd[s.endAt];
      if (r != null) {
        if (!s.startAt.isAfter(r.startAt)) keptStored.add(s);
      } else if (from != null &&
          to != null &&
          !s.startAt.isBefore(from) &&
          !s.endAt.isAfter(to)) {
        // Örneklerle kapsanıyor ama kurulanla eşleşmiyor → parça; at.
      } else {
        loose.add(s);
      }
    }
    final keptEnds = {for (final s in keptStored) s.endAt};
    final result = <ChargeSession>[
      ...keptStored,
      for (final r in rebuilt)
        if (!keptEnds.contains(r.endAt)) r,
      ..._mergeFragments(loose),
    ];
    return [
      for (final s in result)
        if (ChargeEstimator.isMeaningful(s)) s,
    ];
  }

  /// Aralarında ≤ 20 dk olan parça oturumları birleştirir.
  static List<ChargeSession> _mergeFragments(List<ChargeSession> list) {
    final sorted = [...list]..sort((a, b) => a.startAt.compareTo(b.startAt));
    final out = <ChargeSession>[];
    for (final s in sorted) {
      if (out.isNotEmpty &&
          s.startAt.difference(out.last.endAt) <= kSessionGap) {
        out[out.length - 1] = _join(out.last, s);
      } else {
        out.add(s);
      }
    }
    return out;
  }

  static ChargeSession _join(ChargeSession a, ChargeSession b) {
    double? sum(double? x, double? y) =>
        (x == null && y == null) ? null : (x ?? 0) + (y ?? 0);
    final kwh = sum(a.addedKwh, b.addedKwh);
    final hours = b.endAt.difference(a.startAt).inSeconds / 3600;
    final avg = (kwh != null && kwh > 0 && hours >= 0.05) ? kwh / hours : null;
    return ChargeSession(
      startAt: a.startAt,
      endAt: b.endAt,
      startSoc: a.startSoc,
      endSoc: b.endSoc,
      addedKwh: kwh,
      addedKm: sum(a.addedKm, b.addedKm),
      avgKw: avg,
      type: ChargeEstimator.chargeType(avg),
      startKnown: a.startKnown,
      interruptions: [
        ...a.interruptions,
        ChargeInterruption(start: a.endAt, end: b.startAt, mode: 'STANDBY'),
        ...b.interruptions,
      ],
    );
  }

  void _save() {
    final prefs = _prefs;
    if (prefs == null) return;
    // Beklenmeden bırakılır: bellek önbelleği anında güncellenir.
    prefs.setString(
      ChargePrefKeys.samples,
      jsonEncode([for (final s in _samples) s.toJson()]),
    );
    prefs.setString(
      ChargePrefKeys.sessions,
      jsonEncode([for (final s in _sessions) s.toJson()]),
    );
  }
}
