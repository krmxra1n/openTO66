// Ön plan entegrasyonu: uygulama açıkken özet yenilemesi de olay motorunu
// çalıştırır (olayların tek kaynağı monitor_engine).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/background/foreground_monitor.dart';
import 'package:opento66/src/background/live_charge_service.dart';
import 'package:opento66/src/background/monitor_state_store.dart';
import 'package:opento66/src/charging/charging_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/notifications/notification_prefs.dart';
import 'package:opento66/src/notifications/notification_providers.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/charging_refresh_host.dart';
import 'package:opento66/src/ui/ui_providers.dart';

import '../background/support/fakes.dart';

class _Live implements LiveChargeService {
  int started = 0;
  int stopped = 0;

  @override
  Future<void> ensureRunning() async => started++;

  @override
  Future<void> stop() async => stopped++;
}

void main() {
  var now = DateTime(2026, 12, 21, 14, 0);
  late SharedPreferences prefs;
  late FakeNotifier notifier;
  late _Live live;
  var otaCalls = 0;
  var ota = 0;

  VehicleSummary summary({int soc = 50, String mode = 'CHRGMODE_STANDBY'}) =>
      VehicleSummary(
        vehicleKey: 'k',
        name: 'Aracım',
        batteryPercent: soc,
        batteryEnergyKwhRaw: soc * 0.8,
        chargeModeRaw: mode,
        isCharging: mode == 'CHRGMODE_CHARGE',
        lastSyncAt: now.toIso8601String(),
      );

  ForegroundMonitor monitor() => ForegroundMonitor(
    prefs: prefs,
    notifier: () => notifier,
    otaCount: () async {
      otaCalls++;
      return ota;
    },
    live: live,
    clock: () => now,
  );

  setUp(() async {
    now = DateTime(2026, 12, 21, 14, 0);
    SharedPreferences.setMockInitialValues({NotifyKeys.enabled: true});
    prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    notifier = FakeNotifier();
    live = _Live();
    otaCalls = 0;
    ota = 0;
  });

  test('kapalıyken hiçbir şey yapmaz', () async {
    await prefs.setBool(NotifyKeys.enabled, false);
    expect(await monitor().onSummary(summary(), const []), isNull);
    expect(otaCalls, 0);
    expect(notifier.shown, isEmpty);
  });

  test(
    'önce temel durum, sonra şarj başlayınca bildirim; OTA saatte bir',
    () async {
      final m = monitor();
      await m.onSummary(summary(), const []);
      expect(notifier.shown, isEmpty);
      expect(otaCalls, 1);
      now = now.add(const Duration(minutes: 1));
      await m.onSummary(summary(soc: 52, mode: 'CHRGMODE_CHARGE'), const []);
      expect(notifier.shown.single.title, 'Şarj başladı · %52');
      expect(otaCalls, 1); // 1 saat dolmadan tekrar sorulmaz
      expect(m.charging, isTrue);
      now = now.add(const Duration(hours: 2));
      ota = 1;
      await m.onSummary(summary(soc: 60, mode: 'CHRGMODE_CHARGE'), const []);
      expect(otaCalls, 2);
      expect(
        notifier.shown.map((n) => n.title),
        contains('Yazılım güncellemesi var'),
      );
    },
  );

  test('arka plana inerken şarj sürüyorsa canlı takip başlar', () async {
    final m = monitor();
    await m.onSummary(summary(), const []);
    await m.onAppBackgrounded();
    expect(live.started, 0);
    now = now.add(const Duration(minutes: 1));
    await m.onSummary(summary(soc: 52, mode: 'CHRGMODE_CHARGE'), const []);
    await m.onAppBackgrounded();
    expect(live.started, 1);
    await prefs.setBool(NotifyKeys.liveCharge, false);
    await m.onAppBackgrounded();
    expect(live.started, 1);
  });

  test('çıkışta durum, araç anahtarı ve canlı servis temizlenir', () async {
    final m = monitor();
    await m.onSummary(summary(), const []);
    await prefs.setString(NotifyKeys.vehicleKey, 'abc');
    await m.onLogout();
    expect((await MonitorStateStore(prefs).load()).initialized, isFalse);
    expect(prefs.getString(NotifyKeys.vehicleKey), isNull);
    expect(live.stopped, 1);
  });

  testWidgets('ChargingRefreshHost her özette motoru çalıştırır', (t) async {
    var current = summary();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        clockProvider.overrideWithValue(() => now),
        vehicleSummaryProvider.overrideWith((ref) async => current),
        foregroundMonitorProvider.overrideWithValue(monitor()),
      ],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ChargingRefreshHost(child: SizedBox())),
      ),
    );
    await t.pumpAndSettle();
    expect(notifier.shown, isEmpty); // temel durum

    now = now.add(const Duration(minutes: 1));
    current = summary(soc: 55, mode: 'CHRGMODE_CHARGE');
    container.invalidate(vehicleSummaryProvider);
    await t.pumpAndSettle();
    expect(notifier.shown.single.title, 'Şarj başladı · %55');
    // Örnek de depoya yazıldı (tek yol).
    expect(container.read(chargeSessionStoreProvider).samples.length, 2);
    // Gerçek Timer kalmadığından emin ol.
    await t.pumpWidget(const SizedBox());
  });
}
