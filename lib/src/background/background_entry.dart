/// Arka plan izolatı giriş noktaları ve bağımlılık kurulumu.
///
/// `callbackDispatcher` WorkManager (Android) / BGTask (iOS) tarafından ayrı bir
/// Dart izolatında çağrılır. Bu izolat ön plandaki `AuthController` kilidini
/// göremez; yenileme [FileAuthLock] ile korunur (spec §4).
library;

import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import '../auth/auth_lock.dart';
import '../auth/token_endpoint.dart';
import '../auth/token_store.dart';
import '../core/api_profile.dart';
import '../home_widget/widget_bridge.dart';
import '../notifications/notification_prefs.dart';
import '../notifications/notifier.dart';
import '../watch/watch_wake.dart';
import 'background_auth.dart';
import 'background_runner.dart';
import 'live_charge_service.dart';
import 'monitor_pipeline.dart';
import 'scheduler.dart';
import 'summary_fetcher.dart';

/// Android periyodik iş adı/etiketi.
const String kMonitorUniqueName = 'opento66.monitor';
const String kMonitorTaskName = 'opento66.monitor';

/// iOS BGAppRefreshTask kimliği (Info.plist `BGTaskSchedulerPermittedIdentifiers`).
const String kIosRefreshTaskId = 'dev.opento66.refresh';

/// Widget katmanının (§6) kancası. Her izolatın kendi statiği vardır; arka plan
/// izolatında varsayılan olarak ana ekran widget'larını yazan sink kullanılır.
abstract final class BackgroundHooks {
  static SnapshotSink snapshotSink = HomeWidgetSnapshotSink();
}

/// Tek tur çalıştırır (WorkManager ve canlı şarj servisi ortak).
/// Hatalar yutulur; tur sonucu döner.
Future<RunOutcome> runBackgroundOnce(RunSource source) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final endpoint = HttpTokenEndpoint();
  try {
    final prefs = await SharedPreferences.getInstance();
    // API dosyası ön planda değişmiş olabilir; her turda yeniden okunur.
    await prefs.reload();
    ApiProfile.active = ApiProfileStore(prefs).load();
    if (ApiProfile.active == null) return const RunOutcome(RunStatus.offline);
    final notifier = LocalNotifier();
    await notifier.initialize();
    final runner = BackgroundRunner(
      prefs: prefs,
      auth: BackgroundAuth(
        store: SecureTokenStore(),
        endpoint: endpoint,
        lock: FileAuthLock.lazy(getApplicationSupportDirectory),
      ),
      fetcher: (token, {required vehicleKey, required wantOta}) =>
          fetchSummaryOverHttp(token, vehicleKey: vehicleKey, wantOta: wantOta),
      pipeline: MonitorPipeline(prefs: prefs, notifier: notifier),
      sink: BackgroundHooks.snapshotSink,
      hasWidgets: hasInstalledWidgets,
    );
    final out = await runner.runOnce(source: source);
    // Aktif şarj: canlı takip servisi (Android; arka plandan en iyi çaba).
    // YALNIZCA bildirimler ve "Şarjı canlı takip et" açıkken; widget tek başına
    // bu servisi başlatmaz.
    final np = NotificationPrefs.read(prefs);
    if (source == RunSource.periodic &&
        out.charging &&
        !out.widgetOnly &&
        np.enabled &&
        np.liveCharge) {
      await const ForegroundTaskLiveChargeService().ensureRunning();
    }
    // Bildirimler kapalı ve widget kalmadı: zamanlayıcı kendini iptal eder.
    if (out.status == RunStatus.disabled && source == RunSource.periodic) {
      try {
        await const WorkmanagerScheduler().disable();
      } on Object {
        // En iyi çaba; sonraki turda yeniden denenir.
      }
    }
    return out;
  } on Object {
    // İçerik loglanmaz; tur başarısız sayılır.
    return const RunOutcome(RunStatus.offline);
  } finally {
    endpoint.close();
  }
}

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    await runBackgroundOnce(RunSource.periodic);
    await refreshWatchInBackground();
    // Her zaman başarılı: yeniden deneme/backoff istenmez (15 dk döngü yeterli).
    return true;
  });
}
