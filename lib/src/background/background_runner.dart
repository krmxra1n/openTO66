/// Tek arka plan turu (spec §3): oturum aç → özet al → örnek kaydet → olaylar →
/// bildir → widget güncelle. Yalnızca GET.
///
/// Uygulama ön plandayken tur ATLANIR (ön plan yenilemesi aynı motoru çalıştırır).
///
/// GÜVENLİK: Token yalnızca bellekte; log/prefs/bildirimde VIN, plaka, konum,
/// token yoktur.
library;

import 'package:shared_preferences/shared_preferences.dart';

import '../charging/charge_estimator.dart';
import '../cloud/api_client.dart';
import '../home_widget/widget_snapshot.dart';
import '../notifications/notification_prefs.dart';
import 'background_auth.dart';
import 'monitor_engine.dart';
import 'monitor_pipeline.dart';
import 'monitor_state_store.dart';
import 'summary_fetcher.dart';

/// Turu kim başlattı.
enum RunSource { periodic, live }

/// Tur sonucu kodu (arayüzde "Son arka plan kontrolü" için de kullanılır).
enum RunStatus {
  ok,
  disabled,
  skippedForeground,
  signedOut,
  needsLogin,
  offline,
}

/// Widget'a verilecek sade, hassas olmayan veri (§6 kancası).
/// VIN, plaka, konum, token YOKTUR.
class RunSnapshot {
  const RunSnapshot({
    required this.model,
    required this.soc,
    required this.rangeKm,
    required this.charging,
    required this.powerKw,
    required this.finishAt,
    required this.dataAt,
    required this.now,
    this.targetPercent,
    this.extras = const WidgetExtras(),
  });

  final String? model;
  final int? soc;
  final double? rangeKm;
  final bool charging;
  final double? powerKw;
  final DateTime? finishAt;
  final DateTime? dataAt;
  final DateTime now;

  /// Şarj tahmin hedefi (%); yalnızca widget metni için.
  final int? targetPercent;
  final WidgetExtras extras;
}

/// Widget katmanının (§6) takacağı kanca. Her başarılı tur sonunda çağrılır.
abstract class SnapshotSink {
  Future<void> onSnapshot(RunSnapshot snapshot);
}

/// Boş uygulama (testler ve kancası olmayan çağrılar için).
class NoopSnapshotSink implements SnapshotSink {
  const NoopSnapshotSink();

  @override
  Future<void> onSnapshot(RunSnapshot snapshot) async {}
}

class RunOutcome {
  const RunOutcome(
    this.status, {
    this.charging = false,
    this.snapshot,
    this.events = const [],
    this.widgetOnly = false,
  });

  final RunStatus status;

  /// Şarj oturumu sürüyor mu (canlı servis bunu izler).
  final bool charging;
  final RunSnapshot? snapshot;
  final List<VehicleEvent> events;

  /// Tur yalnızca widget için çalıştı (bildirimler kapalı): bildirim ve canlı
  /// şarj servisi YOK.
  final bool widgetOnly;
}

/// Ana ekranda en az bir widget kurulu mu? (Hata → false.)
typedef WidgetsInstalled = Future<bool> Function();

Future<bool> _noWidgets() async => false;

class BackgroundRunner {
  BackgroundRunner({
    required this._prefs,
    required this._auth,
    required this._fetcher,
    required this._pipeline,
    this._sink = const NoopSnapshotSink(),
    this._hasWidgets = _noWidgets,
    DateTime Function()? clock,
    this.otaEvery = const Duration(hours: 1),
  }) : _clock = clock ?? DateTime.now;

  final SharedPreferences _prefs;
  final BackgroundAuth _auth;
  final SummaryFetcher _fetcher;
  final MonitorPipeline _pipeline;
  final SnapshotSink _sink;
  final WidgetsInstalled _hasWidgets;
  final DateTime Function() _clock;

  /// OTA en sık bu aralıkta sorgulanır.
  final Duration otaEvery;

  Future<RunOutcome> runOnce({RunSource source = RunSource.periodic}) async {
    await _prefs.reload();
    final np = NotificationPrefs.read(_prefs);
    // Tur şu durumlarda çalışır: bildirimler açık VEYA ana ekranda widget kurulu.
    // Yalnızca widget varsa: özet alınır, örnek kaydedilir, widget yazılır,
    // olay motoru durumu güncellenir ama bildirim gösterilmez.
    var widgetOnly = false;
    if (!np.enabled) {
      var widgets = false;
      try {
        widgets = await _hasWidgets();
      } on Object {
        widgets = false;
      }
      if (!widgets) return const RunOutcome(RunStatus.disabled);
      widgetOnly = true;
    }
    final now = _clock();
    if (MonitorPipeline.foregroundActive(_prefs, now)) {
      return const RunOutcome(RunStatus.skippedForeground);
    }

    final auth = await _auth.acquire();
    switch (auth.status) {
      case BackgroundAuthStatus.signedOut:
        await _pipeline.recordRun('signedOut');
        return const RunOutcome(RunStatus.signedOut);
      case BackgroundAuthStatus.needsLogin:
        await _pipeline.reportSessionExpired();
        return const RunOutcome(RunStatus.needsLogin);
      case BackgroundAuthStatus.unavailable:
        await _pipeline.recordRun('offline');
        return const RunOutcome(RunStatus.offline);
      case BackgroundAuthStatus.ok:
        break;
    }

    final state = await MonitorStateStore(_prefs).load();
    final lastOta = state.otaCheckedAtMs;
    final wantOta =
        !widgetOnly &&
        np.isOn(VehicleEventType.otaAvailable) &&
        (lastOta == null ||
            now.difference(DateTime.fromMillisecondsSinceEpoch(lastOta)) >=
                otaEvery);

    final FetchedData data;
    try {
      data = await _fetcher(
        auth.accessToken!,
        vehicleKey: _prefs.getString(NotifyKeys.vehicleKey),
        wantOta: wantOta,
      );
    } on ApiAuthException {
      // Sunucu bu oturumu reddetti: silmeden "oturum yenilenmeli".
      await _pipeline.reportSessionExpired();
      return const RunOutcome(RunStatus.needsLogin);
    } on ApiException {
      await _pipeline.recordRun('offline');
      return const RunOutcome(RunStatus.offline);
    }

    final samples = MonitorPipeline.recordSample(_prefs, data.summary, now);
    final result = await _pipeline.process(
      summary: data.summary,
      samples: samples,
      otaCount: data.otaCount,
      evaluateWhenDisabled: widgetOnly,
    );
    final snap = result.snapshot;
    final snapshot = RunSnapshot(
      model: data.summary.model,
      soc: data.summary.batteryPercent,
      rangeKm: data.summary.range?.raw,
      charging: snap?.isCharging ?? data.summary.isCharging,
      powerKw: snap?.powerKw,
      finishAt: snap?.eta?.finishAt,
      dataAt: snap?.dataAt,
      now: now,
      targetPercent: snap?.targetPercent,
      extras: WidgetExtras.of(data.summary),
    );
    try {
      await _sink.onSnapshot(snapshot);
    } on Exception {
      // Widget yazılamadı: tur başarısız sayılmaz.
    }
    return RunOutcome(
      RunStatus.ok,
      charging: snap != null && snap.phase == ChargePhase.charging,
      snapshot: snapshot,
      events: result.events,
      widgetOnly: widgetOnly,
    );
  }
}
