// Widget için çalışan tur (bildirimler kapalı): özet alınır, örnek kaydedilir,
// widget yazılır, olay motoru durumu ilerler ama bildirim GÖSTERİLMEZ.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/token_endpoint.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/background/background_auth.dart';
import 'package:opento66/src/background/background_runner.dart';
import 'package:opento66/src/background/monitor_pipeline.dart';
import 'package:opento66/src/background/monitor_state_store.dart';
import 'package:opento66/src/background/scheduler.dart';
import 'package:opento66/src/background/summary_fetcher.dart';
import 'package:opento66/src/charging/charge_session_store.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/notifications/notification_prefs.dart';
import 'package:opento66/src/notifications/notification_providers.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';

import 'support/fakes.dart';

class _Endpoint implements TokenEndpoint {
  @override
  Future<TokenSet> refresh(TokenSet current) => throw UnimplementedError();

  @override
  Future<TokenSet> exchangeCode({
    required String code,
    required String codeVerifier,
    String? expectedNonce,
  }) => throw UnimplementedError();
}

class _Sink implements SnapshotSink {
  final List<RunSnapshot> got = [];

  @override
  Future<void> onSnapshot(RunSnapshot snapshot) async => got.add(snapshot);
}

class _Sched implements MonitorScheduler {
  int enables = 0;
  int disables = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> enable() async => enables++;

  @override
  Future<void> disable() async => disables++;
}

void main() {
  var now = DateTime(2026, 12, 21, 14, 0);
  late SharedPreferences prefs;
  late FakeNotifier notifier;
  late _Sink sink;
  late BackgroundRunner runner;
  var widgets = true;
  var widgetCheckThrows = false;
  var fetchCalls = 0;
  var otaWanted = <bool>[];
  late FetchedData Function() next;

  VehicleSummary summary({int soc = 50, String mode = 'CHRGMODE_STANDBY'}) =>
      VehicleSummary(
        vehicleKey: 'abc123def456',
        name: 'Aracım',
        model: 'MODELX',
        batteryPercent: soc,
        batteryEnergyKwhRaw: soc * 0.8,
        lowVoltagePercent: 90,
        chargeModeRaw: mode,
        isCharging: mode == 'CHRGMODE_CHARGE',
        lastSyncAt: now.toIso8601String(),
      );

  Future<void> setUpRunner({required bool notificationsOn}) async {
    SharedPreferences.setMockInitialValues({
      if (notificationsOn) NotifyKeys.enabled: true,
    });
    prefs = await SharedPreferences.getInstance();
    notifier = FakeNotifier();
    sink = _Sink();
    fetchCalls = 0;
    otaWanted = [];
    widgets = true;
    widgetCheckThrows = false;
    next = () => FetchedData(summary());
    runner = BackgroundRunner(
      prefs: prefs,
      auth: BackgroundAuth(
        store: InMemoryTokenStore(
          TokenSet(
            accessToken: 'tok',
            refreshToken: 'ref',
            expiresAt: now.add(const Duration(days: 2)),
          ),
        ),
        endpoint: _Endpoint(),
        clock: () => now,
      ),
      fetcher: (token, {required vehicleKey, required wantOta}) async {
        fetchCalls++;
        otaWanted.add(wantOta);
        return next();
      },
      pipeline: MonitorPipeline(
        prefs: prefs,
        notifier: notifier,
        clock: () => now,
      ),
      sink: sink,
      hasWidgets: () async {
        if (widgetCheckThrows) throw StateError('x');
        return widgets;
      },
      clock: () => now,
    );
  }

  setUp(() => now = DateTime(2026, 12, 21, 14, 0));

  test(
    'bildirim kapalı + widget var → tur çalışır, widget yazılır, bildirim yok',
    () async {
      await setUpRunner(notificationsOn: false);
      final r = await runner.runOnce();
      expect(r.status, RunStatus.ok);
      expect(r.widgetOnly, isTrue);
      expect(fetchCalls, 1);
      expect(sink.got.single.soc, 50);
      expect(ChargeSessionStore(prefs: prefs).samples, hasLength(1));
      final st = await MonitorStateStore(prefs).load();
      expect(st.lastRunResult, 'ok');
      expect(otaWanted.single, isFalse); // gereksiz OTA isteği yok

      // Şarj başlasa bile bildirim yok; widget yine yazılır.
      now = now.add(const Duration(minutes: 15));
      next = () => FetchedData(summary(soc: 54, mode: 'CHRGMODE_CHARGE'));
      final r2 = await runner.runOnce();
      expect(r2.charging, isTrue);
      expect(r2.widgetOnly, isTrue);
      expect(notifier.shown, isEmpty);
      expect(sink.got, hasLength(2));
      expect(sink.got.last.charging, isTrue);
    },
  );

  test('bildirim kapalı + widget yok → tur atlanır (ağa çıkmaz)', () async {
    await setUpRunner(notificationsOn: false);
    widgets = false;
    final r = await runner.runOnce();
    expect(r.status, RunStatus.disabled);
    expect(r.widgetOnly, isFalse);
    expect(fetchCalls, 0);
    expect(sink.got, isEmpty);
    expect(notifier.shown, isEmpty);
  });

  test('widget algılama hatası → widget yok sayılır, tur atlanır', () async {
    await setUpRunner(notificationsOn: false);
    widgetCheckThrows = true;
    expect((await runner.runOnce()).status, RunStatus.disabled);
    expect(fetchCalls, 0);
  });

  test('bildirim açıkken widget algılaması sorulmaz; tur normal (widgetOnly değil)', () async {
    await setUpRunner(notificationsOn: true);
    widgetCheckThrows = true; // sorulsaydı patlardı
    final r = await runner.runOnce();
    expect(r.status, RunStatus.ok);
    expect(r.widgetOnly, isFalse);
    expect(sink.got, hasLength(1));
  });

  test(
    'bildirim sonradan açılınca widget turunda tüketilen olaylar bildirilmez',
    () async {
      await setUpRunner(notificationsOn: false);
      await runner.runOnce(); // temel durum
      now = now.add(const Duration(minutes: 15));
      next = () => FetchedData(summary(soc: 54, mode: 'CHRGMODE_CHARGE'));
      await runner.runOnce(); // şarj başladı → olay üretildi ama gösterilmedi
      expect(notifier.shown, isEmpty);

      // Kullanıcı bildirimleri açar; aynı şarj oturumu sürüyor.
      await prefs.setBool(NotifyKeys.enabled, true);
      now = now.add(const Duration(minutes: 15));
      next = () => FetchedData(summary(soc: 60, mode: 'CHRGMODE_CHARGE'));
      final r = await runner.runOnce();
      expect(r.widgetOnly, isFalse);
      expect(
        notifier.shown,
        isEmpty,
        reason: 'eski "Şarj başladı" geriye dönük gelmez',
      );

      // Sonraki YENİ olaylar normal bildirilir (şarj bitti: oturum sonu).
      now = now.add(const Duration(hours: 1));
      next = () => FetchedData(summary(soc: 100, mode: 'CHRGMODE_COMPLETE'));
      await runner.runOnce();
      now = now.add(const Duration(minutes: 30));
      next = () => FetchedData(summary(soc: 100));
      await runner.runOnce();
      expect(notifier.shown, isNotEmpty);
    },
  );

  group('MonitoringSync (zamanlayıcı)', () {
    Future<(ProviderContainer, _Sched)> container({
      required bool notifications,
      required bool widgetPresent,
    }) async {
      SharedPreferences.setMockInitialValues({
        if (notifications) NotifyKeys.enabled: true,
      });
      final p = await SharedPreferences.getInstance();
      final sched = _Sched();
      final c = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(p),
          monitorSchedulerProvider.overrideWithValue(sched),
          widgetsInstalledProvider.overrideWithValue(() async => widgetPresent),
        ],
      );
      addTearDown(c.dispose);
      return (c, sched);
    }

    test('bildirim açık → planlı', () async {
      final (c, s) = await container(notifications: true, widgetPresent: false);
      expect(await c.read(monitoringSyncProvider).sync(), isTrue);
      expect((s.enables, s.disables), (1, 0));
    });

    test('yalnızca widget → planlı', () async {
      final (c, s) = await container(notifications: false, widgetPresent: true);
      expect(await c.read(monitoringSyncProvider).sync(), isTrue);
      expect((s.enables, s.disables), (1, 0));
    });

    test('ikisi de yok → iptal', () async {
      final (c, s) = await container(
        notifications: false,
        widgetPresent: false,
      );
      expect(await c.read(monitoringSyncProvider).sync(), isFalse);
      expect((s.enables, s.disables), (0, 1));
    });

    test('bildirimler kapatılınca widget varsa zamanlayıcı kalır, yoksa iptal olur', () async {
      final (c, s) = await container(notifications: true, widgetPresent: true);
      await c.read(notificationSetupProvider).disable();
      expect((s.enables, s.disables), (1, 0));
      final (c2, s2) = await container(
        notifications: true,
        widgetPresent: false,
      );
      await c2.read(notificationSetupProvider).disable();
      expect((s2.enables, s2.disables), (0, 1));
    });
  });
}
