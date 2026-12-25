// Ana ekran kumandası, alt menü ve açılış akışı. Gerçek yönlendirici, sahte
// servisler; ağ/BLE/native YOK, bütün değerler sentetiktir.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/ble/ble.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/charging/charging_providers.dart';
import 'package:opento66/src/cloud/climate_service.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vehicle_service.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/digitalkey/app_certificate_loader.dart';
import 'package:opento66/src/notifications/notification_content.dart';
import 'package:opento66/src/notifications/notification_providers.dart';
import 'package:opento66/src/offline/offline_vault.dart';
import 'package:opento66/src/router/app_router.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/app_shell.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/auto_connect_host.dart';
import 'package:opento66/src/ui/car_finder.dart';
import 'package:opento66/src/ui/car_pose.dart';
import 'package:opento66/src/ui/climate_control.dart';
import 'package:opento66/src/ui/smart_access_screen.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/ui/vehicle_link.dart';
import 'package:opento66/src/watch/watch_models.dart';
import 'package:opento66/src/watch/watch_providers.dart';

import '../watch/support/fake_watch_transport.dart';
import 'support/link_fakes.dart';

class _FakeAuth extends StateNotifier<AuthState> implements AuthController {
  _FakeAuth() : super(const AuthState(status: AuthStatus.authenticated));

  @override
  Future<void> logout() async =>
      state = const AuthState(status: AuthStatus.unauthenticated);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeClimate implements ClimateService {
  final sent = <(bool, double)>[];
  Completer<void>? gate;
  Object? error;

  @override
  Future<ClimateStatus> fetchStatus(String vin) async =>
      const ClimateStatus(available: true);

  @override
  Future<void> sendCommand(String vin, bool activate, double tempC) async {
    sent.add((activate, tempC));
    await gate?.future;
    if (error != null) throw error!;
  }
}

class _FakeVehicles implements VehicleService {
  RoutePoint? point = const RoutePoint(
    placeName: '',
    latitude: 12.345678,
    longitude: 23.456789,
  );

  @override
  Future<RoutePoint?> fetchLocationPoint(VinEntry entry) async => point;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final _a = VinEntry(vin: kLinkVin, name: 'Birinci araç', model: 'MODELX');
final _b = VinEntry(
  vin: 'XXXSENTETIK098765',
  name: 'İkinci araç',
  model: 'MODELS',
);

class _Home {
  final link = LinkEnv()..bonded = true;
  final climate = _FakeClimate();
  final vehicles = _FakeVehicles();
  final auth = _FakeAuth();
  final launched = <Uri>[];
  final watch = FakeWatchTransport(capabilities: const WatchCapabilities());
  List<VinEntry> owned = [_a];
  ClimateStatus climateStatus = const ClimateStatus(
    available: true,
    activate: false,
    temperatureC: 22,
  );
  int updates = 0;
  int soc = 58;

  /// Aracın bildirdiği son veri zamanı.
  DateTime? syncedAt;
  int summaryReads = 0;
  DateTime now = DateTime(2026, 12, 22, 10);
  SharedPreferences? prefs;
  late ProviderContainer container;

  Future<void> start(WidgetTester t, {bool settle = true}) async {
    t.view.physicalSize = const Size(360, 1500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          ...link.overrides,
          selectedVehicleProvider.overrideWith((ref) => null),
          sharedPreferencesProvider.overrideWithValue(prefs),
          authControllerProvider.overrideWith((ref) => auth),
          clockProvider.overrideWithValue(() => now),
          climateServiceProvider.overrideWithValue(climate),
          vehicleServiceProvider.overrideWithValue(vehicles),
          climateStatusProvider.overrideWith((ref) async => climateStatus),
          currentRouteProvider.overrideWith((ref) async => null),
          vinListsProvider.overrideWith(
            (ref) async => VinLists(ownedVins: owned, friendVins: const []),
          ),
          otaStatusProvider.overrideWith(
            (ref) async => OtaStatus(
              ok: true,
              vehicleCount: 1,
              totalUpdates: updates,
              vehicles: const [],
            ),
          ),
          vehicleSummaryProvider.overrideWith((ref) async {
            summaryReads++;
            return VehicleSummary(
              vehicleKey: vehicleKeyFor(kLinkVin),
              name: 'Birinci araç',
              batteryPercent: soc,
              fetchedAt: now,
              lastSyncAt: syncedAt?.toIso8601String(),
            );
          }),
          watchTransportProvider.overrideWithValue(watch),
          mapLauncherProvider.overrideWithValue((u) async {
            launched.add(u);
            return true;
          }),
        ],
        child: Consumer(
          builder: (_, ref, _) => MaterialApp.router(
            theme: AppTheme.light(),
            routerConfig: ref.watch(appRouterProvider),
          ),
        ),
      ),
    );
    container = ProviderScope.containerOf(t.element(find.byType(MaterialApp)));
    await _run(t);
  }

  List<int> get commands => link.controller.commands;
  GoRouter get router => container.read(appRouterProvider);
}

Future<void> _run(WidgetTester t, [int ms = 1400]) async {
  for (var i = 0; i < ms; i += 50) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Finder _k(String k) => find.byKey(Key(k));

void main() {
  group('açılış', () {
    testWidgets('tek araç varsa doğrudan ana ekrana girilir', (t) async {
      final h = _Home();
      await h.start(t);
      expect(find.text('Araçlarım'), findsNothing);
      expect(_k('control_unlock'), findsOneWidget);
      expect(_k('tab_car'), findsOneWidget);
    });

    testWidgets('birden çok araçta seçim sorulur ve sonra hatırlanır', (
      t,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final h = _Home()
        ..owned = [_a, _b]
        ..prefs = prefs;
      await h.start(t);
      expect(find.text('Araçlarım'), findsOneWidget);
      await t.tap(find.text('İkinci araç'));
      await _run(t);
      expect(h.container.read(selectedVehicleProvider)?.vin, _b.vin);
      expect(_k('control_unlock'), findsOneWidget);
      // Saklanan değer VIN içermez.
      expect(
        prefs.getKeys().map((k) => '${prefs.get(k)}').join(),
        isNot(contains(_b.vin)),
      );
      await t.pumpWidget(const SizedBox());

      final next = _Home()
        ..owned = [_a, _b]
        ..prefs = prefs;
      await next.start(t);
      expect(find.text('Araçlarım'), findsNothing);
      expect(next.container.read(selectedVehicleProvider)?.vin, _b.vin);
    });

    testWidgets('"Değiştir" listeyi açar, kendiliğinden araca dönmez', (
      t,
    ) async {
      final h = _Home();
      await h.start(t);
      await t.tap(_k('tab_more'));
      await _run(t);
      await t.tap(_k('row_switch_vehicle'));
      await _run(t);
      expect(find.text('Araçlarım'), findsOneWidget);
    });

    testWidgets('bildirimden gelindiyse Şarj sekmesi açılır', (t) async {
      final h = _Home();
      // Uygulamadaki MonitorLifecycleHost'un yaptığı bağlama.
      await h.start(t);
      h.container.read(selectedVehicleProvider.notifier).state = null;
      h.container.read(pendingNotifyTargetProvider.notifier).state =
          NotifyTarget.charging;
      h.container.listen(selectedVehicleProvider, (_, e) {
        if (e != null) {
          h.container.read(notificationNavigatorProvider).flushPending();
        }
      });
      await _run(t);
      expect(
        h.router.routerDelegate.currentConfiguration.uri.path,
        AppRoutes.charging,
      );
    });

    testWidgets('çıkışta araç seçimi kapanır', (t) async {
      final h = _Home();
      await h.start(t);
      await h.auth.logout();
      await _run(t);
      expect(h.container.read(selectedVehicleProvider), isNull);
      expect(_k('login_button'), findsOneWidget);
    });
  });

  group('alt menü', () {
    testWidgets('sekmeler arası geçiş; geri tuşu önce Araç sekmesine döner', (
      t,
    ) async {
      final h = _Home();
      await h.start(t);
      for (final (tab, path) in [
        ('charge', AppRoutes.charging),
        ('route', AppRoutes.route),
        ('trips', AppRoutes.driveLog),
        ('more', AppRoutes.more),
      ]) {
        await t.tap(_k('tab_$tab'));
        await _run(t, 600);
        expect(h.router.routerDelegate.currentConfiguration.uri.path, path);
        expect(_k('nav_back'), findsNothing);
      }
      expect(await t.binding.handlePopRoute(), isTrue);
      await _run(t, 600);
      expect(
        h.router.routerDelegate.currentConfiguration.uri.path,
        AppRoutes.vehicle,
      );
    });

    testWidgets('alt ekran menünün üstünde açılır, geri kendi yerine döner', (
      t,
    ) async {
      final h = _Home();
      await h.start(t);
      await t.tap(_k('tab_more'));
      await _run(t, 600);
      await t.tap(_k('row_smart_access'));
      await _run(t);
      expect(_k('tab_car'), findsNothing);
      expect(await t.binding.handlePopRoute(), isTrue);
      await _run(t);
      expect(_k('row_smart_access'), findsOneWidget); // Diğer sekmesindeyiz.
    });

    testWidgets('Diğer > Akıllı saat ekranı açılır, geri menüye döner', (
      t,
    ) async {
      final h = _Home();
      await h.start(t);
      await t.tap(_k('tab_more'));
      await _run(t, 600);
      expect(find.text('Akıllı saat'), findsOneWidget);
      await t.tap(_k('row_watch'));
      await _run(t);
      expect(
        find.text('Bu cihaz akıllı saat bağlantısını desteklemiyor.'),
        findsOneWidget,
      );
      expect(h.commands, isEmpty);
      expect(h.watch.sent, isEmpty);
      expect(await t.binding.handlePopRoute(), isTrue);
      await _run(t);
      expect(_k('row_watch'), findsOneWidget);
    });

    testWidgets('güncelleme ana ekranda yalnızca varsa görünür', (t) async {
      final h = _Home();
      await h.start(t);
      expect(_k('alert_ota'), findsNothing);
      await t.pumpWidget(const SizedBox());

      final u = _Home()
        ..updates = 1
        ..soc = 15;
      await u.start(t);
      expect(_k('alert_ota'), findsOneWidget);
      expect(_k('alert_battery'), findsOneWidget);
    });
  });

  for (final (name, inset) in [('üç tuşlu', 48.0), ('hareketle', 24.0)]) {
    testWidgets('$name gezinmede menü sistem alanına binmez', (t) async {
      t.view.physicalSize = const Size(344, 882);
      t.view.devicePixelRatio = 1;
      t.view.viewPadding = FakeViewPadding(bottom: inset);
      t.view.padding = FakeViewPadding(bottom: inset);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            bottomNavigationBar: GlassTabBar(index: 0, onSelect: (_) {}),
          ),
        ),
      );
      final bottom = t.getBottomLeft(_k('tab_car')).dy;
      // Üç tuşta tamamen üstte; hareket tutamacına en çok birkaç piksel yakın.
      expect(bottom, lessThanOrEqualTo(882 - (inset > 34 ? inset : inset - 8)));
    });
  }

  testWidgets('"Tüm kontroller" kontrol ekranını açar, komut göndermez', (
    t,
  ) async {
    final h = _Home();
    await h.start(t);
    await t.tap(_k('control_all'));
    await _run(t);
    expect(find.byType(SmartAccessScreen), findsOneWidget);
    expect(h.commands, isEmpty);
    h.router.pop();
    await _run(t);
    expect(_k('control_unlock'), findsOneWidget);
  });

  group('kumanda', () {
    testWidgets('bağlı değilken tek dokunuş: bağlanır ve TEK komut gider', (
      t,
    ) async {
      final h = _Home();
      await h.start(t);
      expect(_k('control_start'), findsNothing);
      h.link.controller.connectGate = Completer<void>();
      await t.tap(_k('control_unlock'));
      await _run(t, 100);
      // Sürerken yapılan dokunuşlar yeni komut başlatmaz.
      await t.tap(_k('control_unlock'));
      await t.tap(_k('control_lock'));
      await _run(t, 100);
      expect(h.commands, isEmpty);
      h.link.controller.connectGate!.complete();
      await _run(t);
      expect(h.link.controller.connects, 1);
      expect(h.commands, [CarCommand.doorOpen]);
      expect(h.container.read(carPoseProvider).doorsOpen, isTrue);
      expect(find.text('Kilit açma isteği araca iletildi.'), findsOneWidget);
      expect(_k('control_start'), findsOneWidget); // Bağlanınca belirir.
    });

    testWidgets('bagaj düğmesi duruma göre açar / kapatır', (t) async {
      final h = _Home();
      await h.start(t);
      await t.tap(_k('control_trunk'));
      await _run(t);
      await t.tap(_k('control_trunk'));
      await _run(t);
      expect(h.commands, [CarCommand.etgOpen, CarCommand.etgClose]);
    });

    testWidgets('eşleştirme gerekirse kod gösterilir; komut kendiliğinden '
        'gitmez', (t) async {
      final h = _Home()..link.bonded = false;
      await h.start(t);
      await t.tap(_k('control_unlock'));
      await t.pump();
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 4));
      }
      expect(_k('pairing_sheet'), findsOneWidget);
      expect(h.link.controller.connects, 0);
      h.link.bonded = true;
      await _run(t);
      expect(_k('pairing_sheet'), findsNothing);
      expect(h.link.controller.connects, 1);
      expect(h.commands, isEmpty);
      expect(find.textContaining('yeniden dokunun'), findsOneWidget);
      // Sayfa yalnızca kendini kapatır; ana ekran yerinde kalır.
      expect(_k('control_unlock'), findsOneWidget);
    });

    testWidgets('eşleşmiş iPhone: kod yeniden çıkmaz, komut ilk dokunuşta '
        'gider', (t) async {
      final h = _Home()..link.bonded = null;
      await h.start(t);
      await t.tap(_k('control_unlock'));
      await _run(t);
      expect(h.commands, isEmpty); // İlk bağlantı: kod gösterildi.
      expect(_k('pairing_sheet'), findsNothing);
      unawaited(h.container.read(vehicleLinkProvider.notifier).disconnect());
      await _run(t);

      final gate = h.link.controller.connectGate = Completer<void>();
      await t.tap(_k('control_unlock'));
      await _run(t, 300);
      expect(_k('pairing_sheet'), findsNothing);
      gate.complete();
      await _run(t);
      expect(h.commands, [CarCommand.doorOpen]);
    });

    group('kendiliğinden bağlanma', () {
      Future<_Home> pairedHome() async {
        final h = _Home()..link.bonded = null;
        await h.link.vault.savePairedCar(
          kLinkAccountId,
          _a.vin,
          const PairedCar(deviceId: 'fake-device', name: 'Example Car TEST'),
        );
        return h;
      }

      testWidgets('ana ekran açılınca bağlanır, komut göndermez', (t) async {
        final h = await pairedHome();
        await h.start(t);
        await _run(t);
        expect(h.container.read(vehicleLinkProvider).connected, isTrue);
        expect(h.commands, isEmpty);
        expect(_k('pairing_sheet'), findsNothing);
        expect(find.text('Araca bağlandı.'), findsNothing);
      });

      testWidgets(
        'araç yakında değilse ekran sakin kalır, yaklaşınca bağlanır',
        (t) async {
          final h = await pairedHome();
          h.link.controller.connectError = const BleTransportException('Test');
          await h.start(t);
          await _run(t);
          expect(find.text('Bağlan'), findsOneWidget);
          h.link.controller.connectError = null;
          await _run(t, 3500);
          expect(find.text('Bağlı'), findsOneWidget);
        },
      );

      testWidgets('bağlanırken dokunulan komut bir kez gider', (t) async {
        final h = await pairedHome();
        final gate = h.link.controller.connectGate = Completer<void>();
        await h.start(t);
        await _run(t, 300);
        await t.tap(_k('control_unlock'));
        await _run(t, 300);
        expect(h.commands, isEmpty);
        gate.complete();
        await _run(t);
        expect(h.commands, [CarCommand.doorOpen]);
        expect(h.link.controller.connects, 1);
      });

      testWidgets('ayar kapalıysa bağlanmaz', (t) async {
        SharedPreferences.setMockInitialValues({AutoConnectSetting.key: false});
        final h = await pairedHome();
        h.prefs = await SharedPreferences.getInstance();
        await h.start(t);
        await _run(t, 3500);
        expect(h.link.controller.connects, 0);
      });

      testWidgets('arka planda bağlantıyı bırakır, dönünce yeniden kurar', (
        t,
      ) async {
        final h = await pairedHome();
        await h.start(t);
        await _run(t);
        void go(AppLifecycleState s) =>
            t.binding.handleAppLifecycleStateChanged(s);
        addTearDown(() => go(AppLifecycleState.resumed));
        go(AppLifecycleState.inactive);
        go(AppLifecycleState.hidden);
        go(AppLifecycleState.paused);
        await _run(t, 3500);
        expect(h.container.read(vehicleLinkProvider).connected, isFalse);
        expect(h.link.controller.connects, 1);
        go(AppLifecycleState.hidden);
        go(AppLifecycleState.inactive);
        go(AppLifecycleState.resumed);
        await _run(t);
        expect(h.container.read(vehicleLinkProvider).connected, isTrue);
      });
    });

    testWidgets('bağlantı uzun sürerse komut kendiliğinden gitmez', (t) async {
      final h = _Home();
      h.link.controller.connectGate = Completer<void>();
      await h.start(t);
      await t.tap(_k('control_unlock'));
      await _run(t, 300);
      expect(_k('control_progress'), findsOneWidget);
      h.now = h.now.add(const Duration(seconds: 40));
      h.link.controller.connectGate!.complete();
      await _run(t);
      expect(h.commands, isEmpty);
      expect(find.textContaining('yeniden dokunun'), findsOneWidget);
    });

    testWidgets('vazgeçince komut gitmez, hata gösterilmez', (t) async {
      final h = _Home();
      h.link.controller.connectGate = Completer<void>();
      await h.start(t);
      await t.tap(_k('control_lock'));
      await _run(t, 300);
      await t.tap(_k('control_cancel'));
      h.link.controller.connectGate!.complete();
      await _run(t);
      expect(h.commands, isEmpty);
      expect(_k('control_error'), findsNothing);
    });

    testWidgets('anahtar yoksa kurulum önerilir', (t) async {
      final h = _Home()..link.bonded = false;
      h.link.certificate = () async => throw DigitalKeyMissingError();
      await h.start(t);
      await t.tap(_k('control_unlock'));
      await _run(t);
      expect(_k('setup_sheet'), findsOneWidget);
      await t.tap(find.text('Anahtarı kur'));
      await _run(t);
      expect(_k('setup_primary'), findsOneWidget);
      expect(h.commands, isEmpty);
    });
  });

  group('klima', () {
    testWidgets('tek dokunuş tek komut; çift dokunuş ikinciyi göndermez', (
      t,
    ) async {
      final h = _Home()..climate.gate = Completer<void>();
      await h.start(t);
      expect(find.text('Klima · Kapalı'), findsOneWidget);
      await t.tap(_k('control_climate'));
      await t.tap(_k('control_climate'));
      await _run(t, 200);
      expect(h.climate.sent, [(true, 22.0)]);
      h.climate.gate!.complete();
      await _run(t, 400);
      expect(find.text('Klima · Açılıyor…'), findsOneWidget);
      expect(h.climate.sent, hasLength(1));
    });

    testWidgets('kapalıyken sıcaklık ayarı komut göndermez', (t) async {
      final h = _Home();
      await h.start(t);
      await t.tap(_k('home_temp_plus'));
      await _run(t, 3000);
      expect(find.text('23°'), findsOneWidget);
      expect(h.climate.sent, isEmpty);
      await t.tap(_k('control_climate'));
      await _run(t, 200);
      expect(h.climate.sent, [(true, 23.0)]);
    });

    testWidgets('açıkken art arda ayar tek komutla uygulanır', (t) async {
      final h = _Home()
        ..climateStatus = const ClimateStatus(
          available: true,
          activate: true,
          temperatureC: 20,
        );
      await h.start(t);
      for (var i = 0; i < 3; i++) {
        await t.tap(_k('home_temp_plus'));
        await _run(t, 300);
      }
      expect(h.climate.sent, isEmpty);
      await _run(t, 1500);
      expect(h.climate.sent, [(true, 23.0)]);
    });

    testWidgets('araç isteği uygulayınca durum kesinleşir', (t) async {
      final h = _Home();
      await h.start(t);
      await t.tap(_k('control_climate'));
      await _run(t, 300);
      expect(h.container.read(climateControlProvider).pending, isTrue);
      h.climateStatus = const ClimateStatus(
        available: true,
        activate: true,
        temperatureC: 22,
      );
      await t.pump(const Duration(seconds: 8)); // Durum yeniden okunur.
      await _run(t, 300);
      expect(h.container.read(climateControlProvider).pending, isFalse);
      expect(find.text('Klima · Açık'), findsOneWidget);
      expect(h.climate.sent, hasLength(1)); // Komut tekrarlanmaz.
    });
  });

  group('aracımı bul', () {
    testWidgets('harita bir kez açılır; konum ekrana yazılmaz', (t) async {
      final h = _Home();
      await h.start(t);
      expect(h.launched, isEmpty); // Kendiliğinden konum okunmaz.
      await t.tap(_k('tile_find_car'));
      await _run(t, 300);
      expect(h.launched, hasLength(1));
      expect(h.launched.single.scheme, 'geo');
      expect('${h.launched.single}', contains('12.345678,23.456789'));
      final text = t
          .widgetList<RichText>(find.byType(RichText))
          .map((r) => r.text.toPlainText())
          .join();
      expect(text, isNot(contains('12.34')));
    });

    testWidgets('konum yoksa anlaşılır mesaj', (t) async {
      final h = _Home();
      h.vehicles.point = null;
      await h.start(t);
      await t.tap(_k('tile_find_car'));
      await _run(t, 300);
      expect(h.launched, isEmpty);
      expect(find.textContaining('konumu şu anda alınamıyor'), findsOneWidget);
    });
  });
}
