/// Bildirim / arka plan izleme provider'ları ve kurulum denetleyicisi.
library;

import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_controller.dart';
import '../background/foreground_monitor.dart';
import '../background/live_charge_service.dart';
import '../background/monitor_engine.dart';
import '../background/background_runner.dart' show WidgetsInstalled;
import '../background/monitor_state_store.dart';
import '../background/scheduler.dart';
import '../cloud/cloud_providers.dart';
import '../home_widget/widget_bridge.dart';
import '../router/app_router.dart';
import '../ui/appearance/appearance_providers.dart';
import '../ui/ui_providers.dart';
import '../ui/vehicle_link.dart';
import 'notification_content.dart';
import 'notification_prefs.dart';
import 'notifier.dart';

class NotificationPrefsNotifier extends StateNotifier<NotificationPrefs> {
  NotificationPrefsNotifier(this._prefs)
    : super(NotificationPrefs.read(_prefs));

  final SharedPreferences? _prefs;

  /// Diskten yeniden oku (arka plan değiştirmiş olabilir).
  Future<void> refresh() async {
    final p = _prefs;
    if (p == null) return;
    await p.reload();
    state = NotificationPrefs.read(p);
  }

  Future<void> setEnabled(bool v) async {
    state = state.copyWith(enabled: v);
    await _prefs?.setBool(NotifyKeys.enabled, v);
  }

  Future<void> setEvent(VehicleEventType t, bool v) async {
    if (!t.canDisable) return;
    state = state.copyWith(events: {...state.events, t: v});
    await _prefs?.setBool(NotifyKeys.event(t), v);
  }

  Future<void> setLiveCharge(bool v) async {
    state = state.copyWith(liveCharge: v);
    await _prefs?.setBool(NotifyKeys.liveCharge, v);
  }

  Future<void> setQuiet(QuietHours q) async {
    state = state.copyWith(quiet: q);
    await _prefs?.setBool(NotifyKeys.quietEnabled, q.enabled);
    await _prefs?.setInt(NotifyKeys.quietStart, q.startMinutes);
    await _prefs?.setInt(NotifyKeys.quietEnd, q.endMinutes);
  }
}

final notificationPrefsProvider =
    StateNotifierProvider<NotificationPrefsNotifier, NotificationPrefs>(
      (ref) => NotificationPrefsNotifier(ref.watch(sharedPreferencesProvider)),
    );

/// Gerçek bildirim eklentisi (testlerde geçersiz kılınır).
final notifierProvider = Provider<AppNotifier>((ref) => LocalNotifier());

final monitorSchedulerProvider = Provider<MonitorScheduler>(
  (ref) => const WorkmanagerScheduler(),
);

/// Ana ekranda widget kurulu mu (testlerde geçersiz kılınır).
final widgetsInstalledProvider = Provider<WidgetsInstalled>(
  (ref) => hasInstalledWidgets,
);

/// İzleme zamanlayıcısını gerekliliğe göre kurar/iptal eder: bildirimler açık
/// VEYA ana ekranda en az bir widget kurulu ise planlı; ikisi de yoksa iptal.
class MonitoringSync {
  MonitoringSync(this._ref);

  final Ref _ref;

  /// Dönüş: izleme planlı mı.
  Future<bool> sync() async {
    final scheduler = _ref.read(monitorSchedulerProvider);
    var wanted = _ref.read(notificationPrefsProvider).enabled;
    if (!wanted) {
      try {
        wanted = await _ref.read(widgetsInstalledProvider)();
      } on Object {
        wanted = false;
      }
    }
    if (wanted) {
      await scheduler.enable();
    } else {
      await scheduler.disable();
    }
    return wanted;
  }
}

final monitoringSyncProvider = Provider<MonitoringSync>(
  (ref) => MonitoringSync(ref),
);

final liveChargeServiceProvider = Provider<LiveChargeService>(
  (ref) => const ForegroundTaskLiveChargeService(),
);

/// Sistem bildirim izni durumu (ayarlar ekranı açılınca okunur; İZİN İSTEMEZ).
final notificationPermissionProvider =
    FutureProvider.autoDispose<NotifyPermission>(
      (ref) => ref.read(notifierProvider).permission(),
    );

/// Ön plan olay motoru köprüsü; `shared_preferences` yoksa null (testler).
final foregroundMonitorProvider = Provider<ForegroundMonitor?>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  if (prefs == null) return null;
  return ForegroundMonitor(
    prefs: prefs,
    notifier: () => ref.read(notifierProvider),
    otaCount: () async =>
        (await ref.read(otaServiceProvider).fetch()).totalUpdates,
    live: ref.read(liveChargeServiceProvider),
  );
});

/// "Son arka plan kontrolü" için son durum.
final monitorStateProvider = FutureProvider.autoDispose<MonitorState>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  if (prefs == null) return const MonitorState();
  return MonitorStateStore(prefs).load();
});

/// Bildirimleri açma/kapama akışı (izin yalnızca buradan, kullanıcı butonuyla).
class NotificationSetup {
  NotificationSetup(this._ref);

  final Ref _ref;

  /// İzin ister; verilirse ana anahtarı açar ve izlemeyi planlar.
  /// Dönüş: izin verildi mi.
  Future<bool> enable() async {
    final notifier = _ref.read(notifierProvider);
    await notifier.initialize(
      onTap: _ref.read(notificationNavigatorProvider).handlePayload,
    );
    final granted = await notifier.requestPermission();
    if (granted) {
      await _ref.read(notificationPrefsProvider.notifier).setEnabled(true);
      await _ref.read(monitoringSyncProvider).sync();
    }
    _ref.invalidate(notificationPermissionProvider);
    return granted;
  }

  Future<void> disable() async {
    await _ref.read(notificationPrefsProvider.notifier).setEnabled(false);
    // Widget kuruluysa izleme (yalnızca widget için) sürer; bildirim/servis durur.
    await _ref.read(monitoringSyncProvider).sync();
    await _ref.read(liveChargeServiceProvider).stop();
  }

  Future<void> openSystemSettings() =>
      _ref.read(notifierProvider).openSystemSettings();
}

final notificationSetupProvider = Provider<NotificationSetup>(
  (ref) => NotificationSetup(ref),
);

/// Giriş/araç seçimi hazır olmadan dokunulan bildirimin hedefi (soğuk açılış).
final pendingNotifyTargetProvider = StateProvider<NotifyTarget?>((ref) => null);

/// Bildirime dokununca ilgili ekranı açar. Payload YALNIZCA sabit rota anahtarıdır
/// (VIN yok); bilinmeyen payload yok sayılır.
class NotificationNavigator {
  NotificationNavigator(this._ref);

  final Ref _ref;

  void handlePayload(String? payload) {
    final target = NotifyTarget.parse(payload);
    if (target == null) return;
    final ready =
        _ref.read(authControllerProvider).isAuthenticated &&
        _ref.read(selectedVehicleProvider) != null;
    if (!ready) {
      _ref.read(pendingNotifyTargetProvider.notifier).state = target;
      return;
    }
    _open(target);
  }

  /// Araç seçilince bekleyen hedefi açar.
  void flushPending() {
    final target = _ref.read(pendingNotifyTargetProvider);
    if (target == null) return;
    if (_ref.read(selectedVehicleProvider) == null) return;
    _ref.read(pendingNotifyTargetProvider.notifier).state = null;
    _open(target);
  }

  void _open(NotifyTarget target) {
    final router = _ref.read(appRouterProvider);
    router.go(switch (target) {
      NotifyTarget.charging => AppRoutes.charging,
      NotifyTarget.vehicle => AppRoutes.vehicle,
      NotifyTarget.climate => AppRoutes.climate,
      NotifyTarget.key => AppRoutes.smartAccess,
      NotifyTarget.route => AppRoutes.route,
    });
    // Anahtar widget'ına araca gitmek üzereyken dokunulur; bağlantı bir dokunuş
    // daha beklemesin. Araca komut gitmez.
    if (target == NotifyTarget.key) {
      unawaited(_ref.read(vehicleLinkProvider.notifier).connect());
    }
  }
}

final notificationNavigatorProvider = Provider<NotificationNavigator>(
  (ref) => NotificationNavigator(ref),
);

/// Android pil optimizasyonu muafiyeti (null: Android değil / bilinmiyor).
final batteryOptimizationProvider = FutureProvider.autoDispose<bool?>((
  ref,
) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    return await FlutterForegroundTask.isIgnoringBatteryOptimizations;
  } on Object {
    return null;
  }
});

/// Pil optimizasyonu ayar listesini açar (izin gerektirmez).
Future<void> openBatteryOptimizationSettings() async {
  try {
    await FlutterForegroundTask.openIgnoreBatteryOptimizationSettings();
  } on Object {
    // En iyi çaba.
  }
}
