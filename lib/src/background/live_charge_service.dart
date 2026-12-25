/// Android canlı şarj takibi (spec §3): ön plan servisi (`dataSync`) 90 sn'de
/// bir tur atar ve kalıcı, sessiz bildirimi (ilerleme çubuklu) günceller.
///
/// Sınırlar:
///  * Android 12+ arka plandan ön plan servisi BAŞLATILAMAZ; arka plan turundan
///    başlatma "en iyi çaba"dır (hata sessizce yutulur, 15 dk WorkManager sürer).
///    Güvenilir başlatma: uygulama açıkken şarj tespit edilince.
///  * Android 15'te dataSync için 6 saat sınırı vardır; süre dolunca servis
///    durur ve izleme 15 dk'lık WorkManager'a döner.
///  * Oturum bitince (son şarj örneğinden 20 dk sonra hâlâ şarj yok) servis
///    kendini durdurur.
///
/// GÜVENLİK: Yalnızca GET turu çalışır; bildirimde VIN/plaka/konum/token yok.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../notifications/notification_content.dart';
import '../notifications/notifier.dart';
import 'background_entry.dart';
import 'background_runner.dart';

/// Servis tur aralığı.
const Duration kLiveInterval = Duration(seconds: 90);

abstract class LiveChargeService {
  /// Servisi başlatır (zaten çalışıyorsa dokunmaz). Başarısızlık sessizdir.
  Future<void> ensureRunning();
  Future<void> stop();
}

class NoopLiveChargeService implements LiveChargeService {
  const NoopLiveChargeService();

  @override
  Future<void> ensureRunning() async {}

  @override
  Future<void> stop() async {}
}

class ForegroundTaskLiveChargeService implements LiveChargeService {
  const ForegroundTaskLiveChargeService();

  bool get _supported => !kIsWeb && Platform.isAndroid;

  /// Kanal ve servis seçenekleri (her izolatta bir kez).
  static void configure() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: NotifyChannel.live.id,
        channelName: NotifyChannel.live.title,
        channelDescription: NotifyChannel.live.description,
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(
          kLiveInterval.inMilliseconds,
        ),
        // Android 15: BOOT_COMPLETED dataSync servisi başlatamaz.
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
        allowWakeLock: true,
        allowWifiLock: false,
      ),
    );
  }

  @override
  Future<void> ensureRunning() async {
    if (!_supported) return;
    try {
      configure();
      if (await FlutterForegroundTask.isRunningService) return;
      await FlutterForegroundTask.startService(
        serviceId: kLiveNotificationId,
        serviceTypes: const [ForegroundServiceTypes.dataSync],
        notificationTitle: 'Şarj takibi',
        notificationText: 'Şarj durumu alınıyor…',
        notificationIcon: const NotificationIcon(
          metaDataName: 'dev.opento66.service.NOTIFICATION_ICON',
        ),
        callback: liveChargeStartCallback,
      );
      // Sonuç (ServiceRequestFailure dahil) yutulur: arka plandan başlatma
      // Android 12+'ta reddedilebilir; WorkManager devam eder.
    } on Object {
      // En iyi çaba.
    }
  }

  @override
  Future<void> stop() async {
    if (!_supported) return;
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    } on Object {
      // En iyi çaba.
    }
  }
}

/// Servis izolatı girişi.
@pragma('vm:entry-point')
void liveChargeStartCallback() {
  FlutterForegroundTask.setTaskHandler(LiveChargeTaskHandler());
}

class LiveChargeTaskHandler extends TaskHandler {
  bool _busy = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    await _tick();
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    unawaited(_tick());
  }

  Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    try {
      final out = await runBackgroundOnce(RunSource.live);
      switch (out.status) {
        case RunStatus.ok:
          // Widget için çalışan tur bildirim göstermez; servis gereksizdir.
          if (out.charging && !out.widgetOnly) {
            await _showLive(out.snapshot);
          } else {
            await _finish();
          }
        case RunStatus.disabled:
        case RunStatus.signedOut:
        case RunStatus.needsLogin:
          await _finish();
        case RunStatus.skippedForeground:
        case RunStatus.offline:
          break; // sonraki turda yeniden dene
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _showLive(RunSnapshot? s) async {
    if (s == null) return;
    final notifier = LocalNotifier();
    await notifier.initialize();
    await notifier.showLive(
      title: 'Şarj oluyor',
      body: liveChargeText(
        soc: s.soc,
        powerKw: s.powerKw,
        finishAt: s.finishAt,
      ),
      progress: s.soc ?? 0,
    );
  }

  Future<void> _finish() async {
    await const ForegroundTaskLiveChargeService().stop();
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    // Süre dolduysa (Android 15) izleme 15 dk'lık WorkManager'a döner.
  }
}
