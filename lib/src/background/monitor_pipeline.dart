/// Özet → olay motoru → bildirim. Hem ön plan yenilemesi hem arka plan turu
/// AYNI yolu kullanır: olayların tek kaynağı [MonitorEngine]'dir.
///
/// GÜVENLİK: Yalnızca GET verisiyle çalışır; bildirim içeriği
/// [contentFor] ile üretilir (VIN/plaka/konum/token yok).
library;

import 'package:shared_preferences/shared_preferences.dart';

import '../charging/charge_estimator.dart';
import '../charging/charge_models.dart';
import '../charging/charge_session_store.dart';
import '../charging/charging_prefs.dart';
import '../cloud/models.dart';
import '../notifications/notification_content.dart';
import '../notifications/notification_prefs.dart';
import '../notifications/notifier.dart';
import 'monitor_engine.dart';
import 'monitor_state_store.dart';

class PipelineResult {
  const PipelineResult({
    required this.ran,
    this.events = const [],
    this.shown = const [],
    this.snapshot,
  });

  /// Ana anahtar kapalıysa false (hiçbir şey yapılmadı).
  final bool ran;

  /// Motorun ürettiği tüm olaylar.
  final List<VehicleEvent> events;

  /// Kullanıcı tercihine göre gerçekten bildirilenler.
  final List<VehicleEvent> shown;

  /// Şarj çözümlemesi (canlı bildirim ve widget için).
  final ChargeSnapshot? snapshot;
}

class MonitorPipeline {
  MonitorPipeline({
    required this._prefs,
    required this._notifier,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       _states = MonitorStateStore(_prefs);

  final SharedPreferences _prefs;
  final AppNotifier _notifier;
  final DateTime Function() _clock;
  final MonitorStateStore _states;

  Future<void> _tail = Future<void>.value();

  /// Aynı izolatta turları sıraya dizer (üst üste binen yazmayı önler).
  Future<T> _serial<T>(Future<T> Function() job) {
    final done = _tail.then((_) => job());
    _tail = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  int _targetPercent() {
    final t = _prefs.getInt(ChargePrefKeys.targetPercent);
    return kChargeTargets.contains(t) ? t! : 100;
  }

  /// Örnek depoya yazılmış OLMALIDIR ([samples] güncel listedir).
  ///
  /// [evaluateWhenDisabled]: bildirimler kapalıyken (yalnızca widget için çalışan
  /// tur) motor yine değerlendirilir ve durum kaydedilir, ama HİÇBİR bildirim
  /// gösterilmez. Olaylar böylece "tüketilir": bildirimler sonradan açılınca eski
  /// olaylar birden bildirilmez.
  Future<PipelineResult> process({
    required VehicleSummary summary,
    required List<ChargeSample> samples,
    int? otaCount,
    String resultCode = 'ok',
    bool evaluateWhenDisabled = false,
  }) => _serial(() async {
    final state = await _states.load();
    final np = NotificationPrefs.read(_prefs);
    if (!np.enabled && !evaluateWhenDisabled) {
      return const PipelineResult(ran: false);
    }
    final now = _clock();
    final target = _targetPercent();
    final outcome = MonitorEngine.evaluate(
      MonitorEngine.clearNeedsLogin(state),
      MonitorInput(
        summary: summary,
        samples: samples,
        now: now,
        targetPercent: target,
        otaCount: otaCount,
      ),
    );
    // Önce durum kaydedilir: bildirim sırasında çökse bile tekrar gönderilmez.
    await _states.save(
      outcome.state.copyWith(
        lastRunAtMs: now.millisecondsSinceEpoch,
        lastRunResult: resultCode,
      ),
    );
    final shown = np.enabled
        ? await _deliver(outcome.events, np, now)
        : const <VehicleEvent>[];
    return PipelineResult(
      ran: true,
      events: outcome.events,
      shown: shown,
      snapshot: ChargeEstimator.analyze(
        summary: summary,
        samples: samples,
        now: now,
        targetPercent: target,
      ),
    );
  });

  /// §4.3: tek seferlik "Oturum yenilenmeli".
  Future<void> reportSessionExpired() => _serial(() async {
    final state = await _states.load();
    final np = NotificationPrefs.read(_prefs);
    final now = _clock();
    final outcome = MonitorEngine.sessionExpired(state);
    await _states.save(
      outcome.state.copyWith(
        lastRunAtMs: now.millisecondsSinceEpoch,
        lastRunResult: 'needsLogin',
      ),
    );
    if (np.enabled) await _deliver(outcome.events, np, now);
  });

  /// Bildirim üretmeyen turların sonucunu (ör. offline) kaydeder.
  Future<void> recordRun(String resultCode) => _serial(() async {
    final state = await _states.load();
    await _states.save(
      state.copyWith(
        lastRunAtMs: _clock().millisecondsSinceEpoch,
        lastRunResult: resultCode,
      ),
    );
  });

  Future<List<VehicleEvent>> _deliver(
    List<VehicleEvent> events,
    NotificationPrefs np,
    DateTime now,
  ) async {
    final shown = <VehicleEvent>[];
    for (final e in events) {
      if (!np.isOn(e.type)) continue;
      try {
        await _notifier.show(
          contentFor(e, silent: np.quiet.silentFor(e.type, now)),
        );
        shown.add(e);
      } on Exception {
        // Bildirim gösterilemedi (izin yok vb.): tur başarısız sayılmaz.
      }
    }
    return shown;
  }

  /// Ön plan "yaşıyorum" damgası okuyucu için yardımcı.
  static bool foregroundActive(
    SharedPreferences prefs,
    DateTime now, {
    Duration within = const Duration(seconds: 90),
  }) {
    final ms = prefs.getInt(NotifyKeys.foregroundAt);
    if (ms == null) return false;
    return now.difference(DateTime.fromMillisecondsSinceEpoch(ms)) < within;
  }

  /// Örneği (varsa) depoya ekleyip güncel örnek listesini döndürür.
  /// Arka plan izolatı için: depo diskten yüklenir.
  static List<ChargeSample> recordSample(
    SharedPreferences prefs,
    VehicleSummary summary,
    DateTime now,
  ) {
    final store = ChargeSessionStore(prefs: prefs);
    store.add(ChargeSample.fromSummary(summary, fallbackNow: now));
    final list = store.samples;
    store.dispose();
    return list;
  }
}
