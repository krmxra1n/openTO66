/// Platforma göre zamanlama (spec §3): Android WorkManager 15 dk periyodik,
/// iOS BGAppRefreshTask (zamanı iOS belirler). Exact alarm KULLANILMAZ.
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:workmanager/workmanager.dart';

import 'background_entry.dart';

abstract class MonitorScheduler {
  /// Eklenti başlatma (uygulama açılışında; platform dışında no-op).
  Future<void> initialize();

  /// Periyodik izlemeyi planlar (idempotent).
  Future<void> enable();

  Future<void> disable();
}

/// Hiçbir şey yapmayan zamanlayıcı (test / masaüstü).
class NoopScheduler implements MonitorScheduler {
  const NoopScheduler();

  @override
  Future<void> initialize() async {}

  @override
  Future<void> enable() async {}

  @override
  Future<void> disable() async {}
}

class WorkmanagerScheduler implements MonitorScheduler {
  const WorkmanagerScheduler();

  /// Android'in periyodik iş alt sınırı.
  static const Duration period = Duration(minutes: 15);

  bool get _supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  Future<void> initialize() async {
    if (!_supported) return;
    await Workmanager().initialize(callbackDispatcher);
  }

  @override
  Future<void> enable() async {
    if (!_supported) return;
    if (Platform.isAndroid) {
      await Workmanager().registerPeriodicTask(
        kMonitorUniqueName,
        kMonitorTaskName,
        frequency: period,
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      );
    } else {
      // iOS: mümkün olan en erken 15 dk sonra; her çalışmada eklenti yeniden planlar.
      await Workmanager().registerPeriodicTask(
        kIosRefreshTaskId,
        kIosRefreshTaskId,
        initialDelay: period,
      );
    }
  }

  @override
  Future<void> disable() async {
    if (!_supported) return;
    await Workmanager().cancelByUniqueName(
      Platform.isAndroid ? kMonitorUniqueName : kIosRefreshTaskId,
    );
  }
}
