/// Uygulama AÇIKKEN yapılan özet yenilemesinde olay motorunu çalıştırır
/// (spec §3). Olayların tek kaynağı [MonitorEngine]'dir; arka plan turu uygulama
/// ön plandayken atlanır, böylece aynı olay iki kez üretilmez.
library;

import 'package:shared_preferences/shared_preferences.dart';

import '../charging/charge_models.dart';
import '../cloud/models.dart';
import '../notifications/notification_content.dart';
import '../notifications/notification_prefs.dart';
import '../notifications/notifier.dart';
import 'live_charge_service.dart';
import 'monitor_engine.dart';
import 'monitor_pipeline.dart';
import 'monitor_state_store.dart';

class ForegroundMonitor {
  ForegroundMonitor({
    required this._prefs,
    required this._notifier,
    required this._otaCount,
    required this._live,
    DateTime Function()? clock,
    this.otaEvery = const Duration(hours: 1),
  }) : _clock = clock ?? DateTime.now;

  final SharedPreferences _prefs;
  final AppNotifier Function() _notifier;
  final Future<int?> Function() _otaCount;
  final LiveChargeService _live;
  final DateTime Function() _clock;
  final Duration otaEvery;

  MonitorPipeline? _pipeline;
  bool _charging = false;

  /// Son özette şarj sürüyor muydu (uygulama arka plana inerken canlı takip için).
  bool get charging => _charging;

  MonitorPipeline get _p => _pipeline ??= MonitorPipeline(
    prefs: _prefs,
    notifier: _notifier(),
    clock: _clock,
  );

  /// [samples]: özetin örneği dahil güncel depo içeriği.
  Future<PipelineResult?> onSummary(
    VehicleSummary summary,
    List<ChargeSample> samples,
  ) async {
    final np = NotificationPrefs.read(_prefs);
    if (!np.enabled) return null;
    final st = await MonitorStateStore(_prefs).load();
    final now = _clock();
    final lastOta = st.otaCheckedAtMs;
    int? ota;
    if (np.isOn(VehicleEventType.otaAvailable) &&
        (lastOta == null ||
            now.difference(DateTime.fromMillisecondsSinceEpoch(lastOta)) >=
                otaEvery)) {
      try {
        ota = await _otaCount();
      } on Exception {
        ota = null; // OTA opsiyonel
      }
    }
    final r = await _p.process(
      summary: summary,
      samples: samples,
      otaCount: ota,
    );
    _charging = r.snapshot?.isCharging ?? false;
    return r;
  }

  /// Uygulama arka plana inerken şarj sürüyorsa canlı takibi başlatır
  /// (Android; ön plandan hemen sonra başlatma en güvenilir yoldur).
  Future<void> onAppBackgrounded() async {
    final np = NotificationPrefs.read(_prefs);
    if (np.enabled && np.liveCharge && _charging) {
      await _live.ensureRunning();
    }
  }

  Future<void> onLogout() async {
    await MonitorStateStore(_prefs).clear();
    await _prefs.remove(NotifyKeys.vehicleKey);
    await _live.stop();
    try {
      await _notifier().cancel(kLiveNotificationId);
    } on Exception {
      // En iyi çaba.
    }
    _charging = false;
  }
}
