// Ekran görüntüsü (golden) testleri: uygulama ekranlarının
// açık VE koyu mod görüntüleri. Ağ/BLE/native çağrısı YAPILMAZ; tüm veri sentetiktir
// (gerçek VIN/plaka yok; plaka ekranda maskeli görünür).
//
// Üretmek için:
//   flutter test --update-goldens test/ui/screenshot_test.dart
// Doğrulamak için:
//   flutter test test/ui/screenshot_test.dart
//
// Çıktılar: test/ui/goldens/<ekran>_<light|dark>.png (390×844 mantıksal, DPR 2;
// uzun ekranlar için _Case.height ile daha yüksek) ve README'nin başındaki görsel:
// docs/ekranlar.png.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/ble/smart_access_providers.dart';
import 'package:opento66/src/charging/charge_models.dart';
import 'package:opento66/src/charging/charge_session_store.dart';
import 'package:opento66/src/charging/charging_providers.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/map_url_parser.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/core/api_profile.dart';
import 'package:opento66/src/ui/api_profile_providers.dart';
import 'package:opento66/src/ui/api_screen.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/charging_screen.dart';
import 'package:opento66/src/ui/climate_screen.dart';
import 'package:opento66/src/ui/login_screen.dart';
import 'package:opento66/src/ui/ota_screen.dart';
import 'package:opento66/src/ui/route_send.dart';
import 'package:opento66/src/ui/route_share_screen.dart';
import 'package:opento66/src/ui/settings_screen.dart';
import 'package:opento66/src/ui/smart_access_screen.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/digitalkey/certificate_dates.dart';
import 'package:opento66/src/offline/offline_vault.dart';
import 'package:opento66/src/ui/app_shell.dart';
import 'package:opento66/src/ui/car_pose.dart';
import 'package:opento66/src/ui/more_screen.dart';
import 'package:opento66/src/ui/digital_key_screen.dart';
import 'package:opento66/src/ui/key_setup.dart';
import 'package:opento66/src/ui/vehicle_link.dart';
import 'package:opento66/src/ui/offline_access.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/ui/vehicle_detail_screen.dart';
import 'package:opento66/src/ui/vehicles_screen.dart';
import 'package:opento66/src/ui/watch_screen.dart';
import 'package:opento66/src/watch/watch_controller.dart';
import 'package:opento66/src/watch/watch_models.dart';
import 'package:opento66/src/watch/watch_providers.dart';

import '../ble/support/fake_ble_transport.dart';
import '../watch/support/fake_watch_transport.dart';
import 'support/readme_banner.dart';

// ---------------------------------------------------------------------------
// Sentetik veri (gerçek VIN/plaka/konum DEĞİL)
// ---------------------------------------------------------------------------

const _vin = 'TESTVIN0000000001';

final _vehicle = VinEntry(
  vin: _vin,
  plate: '34TEST123',
  name: 'Test SUV',
  brand: 'Test',
  model: 'MODELX',
  year: '2024',
);

// Şarj senaryosu SABİT zamanlıdır (golden'lar saatten bağımsız): oturum 14:00'te
// başlar, son araç verisi 14:45, "şimdi" 14:47:20.
final _chargeStart = DateTime(2026, 12, 21, 14, 0);
final _chargeLast = DateTime(2026, 12, 21, 14, 45);
final _chargeNow = DateTime(2026, 12, 21, 14, 47, 20);

// Şarj dışı senaryolar da sabit zamanlı ("Son veri" satırı saatten bağımsız).
final _idleNow = DateTime(2026, 12, 21, 11, 48, 20);

const _trip = TripInfo(
  distanceKm: 163.864,
  duration: Duration(hours: 10, minutes: 21),
  avgSpeedKmh: 15,
  avgConsumptionRaw: 33,
);

/// Şarjdaki araç: %48, ~38,6 kWh, 115 km (sentetik).
VehicleSummary _chargingSummary() {
  final base = _summary();
  return VehicleSummary(
    vehicleKey: base.vehicleKey,
    name: base.name,
    plate: base.plate,
    brand: base.brand,
    model: base.model,
    year: base.year,
    batteryPercent: 48,
    batteryEnergyKwh: 38.65,
    range: const UnitValue(value: 115, unit: 'km', raw: 115),
    lowVoltagePercent: base.lowVoltagePercent,
    insideTemp: base.insideTemp,
    outsideTemp: base.outsideTemp,
    batteryTemperature: base.batteryTemperature,
    tires: base.tires,
    driveMode: 'Konfor',
    chargeMode: 'Şarj oluyor',
    chargeModeRaw: 'CHRGMODE_CHARGE',
    isCharging: true,
    vehicleStatus: 'Bilinmiyor',
    locationAvailable: true,
    softwareVersion: '2.2.0',
    lastSyncAt: _chargeLast.toIso8601String(),
    fetchedAt: _chargeLast,
    lastChargeTrip: _trip,
  );
}

/// Sentetik şarj geçmişi: dün akşam 90 dk AC (biten oturum) + bugün ~45 dk,
/// ~11 kW AC, %38 → %48 (süren oturum; son örnek özetten gelir).
ChargeSessionStore _chargingStore(SharedPreferences prefs) {
  final store = ChargeSessionStore(prefs: prefs);
  ChargeSample s(
    DateTime at,
    double e, {
    required bool charging,
    String? mode,
  }) {
    final pct = e / 80 * 100;
    return ChargeSample(
      at: at,
      soc: pct.round(),
      energyKwh: double.parse(e.toStringAsFixed(2)),
      rangeKm: double.parse((pct * 2.4).toStringAsFixed(1)),
      charging: charging,
      chargeModeRaw:
          mode ?? (charging ? 'CHRGMODE_CHARGE' : 'CHRGMODE_STANDBY'),
    );
  }

  // Dün 18:40 → 20:10, 7,4 kW.
  final prev = DateTime(2026, 12, 20, 18, 40);
  store.add(s(prev.subtract(const Duration(minutes: 5)), 24, charging: false));
  for (var i = 0; i <= 9; i++) {
    store.add(
      s(
        prev.add(Duration(minutes: i * 10)),
        24 + 7.4 * i * 10 / 60,
        charging: true,
      ),
    );
  }
  store.add(s(DateTime(2026, 12, 20, 20, 15), 35.1, charging: false));
  // Bugün 14:00 → 14:42, 3 dk aralıkla, 11 kW.
  store.add(
    s(_chargeStart.subtract(const Duration(minutes: 2)), 30.4, charging: false),
  );
  // 14:21 STANDBY ve 14:24 ERROR (kısa kesinti, NORMAL): oturum bölünmez.
  for (var i = 0; i <= 14; i++) {
    final gap = i == 7 || i == 8;
    store.add(
      s(
        _chargeStart.add(Duration(minutes: i * 3)),
        30.4 + 11 * i * 3 / 60,
        charging: !gap,
        mode: i == 7
            ? 'CHRGMODE_STANDBY'
            : i == 8
            ? 'CHRGMODE_ERROR'
            : null,
      ),
    );
  }
  return store;
}

VehicleSummary _summary({bool charging = false}) {
  final now = _idleNow;
  TireReading tire(double bar) => TireReading(
    pressure: UnitValue(value: bar, unit: 'bar', raw: bar * 100),
    temperature: const UnitValue(value: 14, unit: '°C', raw: 14),
  );
  return VehicleSummary(
    vehicleKey: vehicleKeyFor(_vin),
    name: 'Test SUV',
    plate: '34TEST123',
    brand: 'Test',
    model: 'MODELX',
    year: '2024',
    batteryPercent: 58,
    range: const UnitValue(value: 170, unit: 'km', raw: 170),
    odometer: const UnitValue(value: 24518, unit: 'km', raw: 24518),
    lowVoltagePercent: 94,
    insideTemp: const UnitValue(value: 17.1, unit: '°C', raw: 17.1),
    outsideTemp: const UnitValue(value: 12.0, unit: '°C', raw: 12.0),
    batteryTemperature: const UnitValue(value: 19.5, unit: '°C', raw: 19.5),
    tires: {
      TirePosition.frontLeft: tire(2.5),
      TirePosition.frontRight: tire(2.5),
      TirePosition.rearLeft: tire(2.6),
      TirePosition.rearRight: tire(2.6),
    },
    driveMode: 'Konfor',
    chargeMode: charging ? 'Şarj oluyor' : 'Beklemede',
    isCharging: charging,
    vehicleStatus: charging ? 'Bilinmiyor' : 'Park halinde',
    locationAvailable: true,
    softwareVersion: '2.2.0',
    lastSyncAt: now
        .subtract(const Duration(minutes: 2, seconds: 20))
        .toIso8601String(),
    fetchedAt: now,
    lastChargeTrip: _trip,
  );
}

const _ota = OtaStatus(
  ok: true,
  vehicleCount: 1,
  totalUpdates: 0,
  vehicles: [
    OtaVehicle(updateCount: 0, serviceRequired: false, ecusNeedUpdate: []),
  ],
);

const _climateOff = ClimateStatus(
  available: true,
  activate: false,
  temperatureC: 22,
);

const _route = CompanionRoute(
  ownerId: 'sentetik-rota',
  arrivalPoint: RoutePoint(
    placeName: 'Örnek Sokak',
    latitude: 39.0,
    longitude: 32.0,
  ),
);

// ---------------------------------------------------------------------------
// Yardımcılar
// ---------------------------------------------------------------------------

Future<void> _loadFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final inter = FontLoader('Inter');
  for (final w in ['400', '500', '600', '700']) {
    inter.addFont(rootBundle.load('assets/fonts/Inter-$w.ttf'));
  }
  await inter.load();

  final icons = FontLoader('packages/cupertino_icons/CupertinoIcons')
    ..addFont(
      rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
    );
  await icons.load();

  final material = FontLoader('MaterialIcons')
    ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await material.load();
}

/// Sabit saat durumu (platform kanalı ve mesaj yok).
class _FixedWatch extends WatchController {
  _FixedWatch(WatchState fixed)
    : super(
        transport: FakeWatchTransport(),
        provisionCertificate: (_) async => null,
        loadSession: () async => null,
        refreshVehicleData: () async {},
        applyClimate: (_) async => const {},
        loadKey: () async => null,
        saveKey: (_) async {},
      ) {
    state = fixed;
  }
}

List<Override> _watch(
  WatchSharePhase phase, {
  WatchCapabilities caps = const WatchCapabilities(
    supported: true,
    paired: true,
    reachable: true,
  ),
  WatchKeyRecord? key,
}) => [
  watchControllerProvider.overrideWith(
    (ref) => _FixedWatch(
      WatchState(
        initialized: true,
        capabilities: caps,
        sharePhase: phase,
        key: key,
      ),
    ),
  ),
];

/// Ekranı alt menüyle birlikte gösterir.
Widget _tabbed(
  int index,
  Widget body, {
  Map<String, Color> badges = const {},
}) => Scaffold(
  extendBody: true,
  body: body,
  bottomNavigationBar: GlassTabBar(
    index: index,
    badges: badges,
    onSelect: (_) {},
  ),
);

/// Sabit bağlantı aşaması (BLE yok).
class _FixedLink extends VehicleLinkController {
  _FixedLink(super.ref, VehicleLinkPhase phase) {
    state = VehicleLinkState(phase: phase);
  }
}

List<Override> _linkOverrides(VehicleLinkPhase phase) => [
  bleTransportProvider.overrideWithValue(FakeBleTransport()),
  vehicleLinkProvider.overrideWith((ref) => _FixedLink(ref, phase)),
];

/// Eşleştirme adımında bekleyen kurulum.
class _PairingSetup extends KeySetupController {
  _PairingSetup(super.ref) {
    state = const KeySetupState(
      running: true,
      stage: KeySetupStage.pair,
      done: {KeySetupStage.prepare, KeySetupStage.register},
    );
  }
}

/// Hedefi bulunmuş veya gönderilmiş rota (sentetik).
class _FixedRoute extends RouteSendController {
  _FixedRoute(super.ref, RouteSendPhase phase) {
    state = RouteSendState(
      phase: phase,
      text: phase == RouteSendPhase.sent ? '' : 'https://maps.app.goo.gl/ornek',
      destination: const MapDestination(
        provider: MapProvider.google,
        sourceUrl: '',
        name: 'Örnek Kafe',
        latitude: 41,
        longitude: 29,
        address: RouteAddress(district: 'Konak', city: 'İzmir'),
      ),
    );
  }
}

/// API dosyası henüz eklenmemiş.
class _NoApi extends ApiProfileController {
  _NoApi() : super(const ApiProfileStore(null)) {
    state = null;
  }
}

class _Case {
  const _Case(
    this.name,
    this.build, {
    this.overrides = const [],
    this.charging = false,
    this.height = 844,
    this.width = 390,
  });

  final String name;
  final Widget Function() build;
  final List<Override> overrides;

  /// Sentetik özet "şarj oluyor" durumunda mı. Doğruysa sabit zaman, şarjdaki
  /// özet ve önceden yüklenmiş sentetik oturumlar kullanılır.
  final bool charging;

  /// Mantıksal ekran yüksekliği (uzun ekranlar için).
  final double height;
  final double width;
}

List<Override> _commonOverrides(
  SharedPreferences prefs, {
  bool charging = false,
}) => [
  sharedPreferencesProvider.overrideWithValue(prefs),
  tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
  selectedVehicleProvider.overrideWith((ref) => _vehicle),
  vehicleSummaryProvider.overrideWith(
    (ref) async => charging ? _chargingSummary() : _summary(),
  ),
  clockProvider.overrideWithValue(() => charging ? _chargeNow : _idleNow),
  if (charging)
    chargeSessionStoreProvider.overrideWith((ref) => _chargingStore(prefs)),
  otaStatusProvider.overrideWith((ref) async => _ota),
  climateStatusProvider.overrideWith((ref) async => _climateOff),
  currentRouteProvider.overrideWith((ref) async => _route),
  vinListsProvider.overrideWith(
    (ref) async => VinLists(ownedVins: [_vehicle], friendVins: const []),
  ),
];

Future<void> _pumpCase(
  WidgetTester tester,
  _Case c,
  ThemeMode mode, {
  Widget Function(Widget screen)? wrap,
}) async {
  // 390×844 mantıksal, DPR 2 + iPhone benzeri güvenli alanlar.
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(c.width * 2, c.height * 2);
  tester.view.padding = const FakeViewPadding(top: 50 * 2, bottom: 34 * 2);
  tester.view.viewPadding = const FakeViewPadding(top: 50 * 2, bottom: 34 * 2);
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();

  // 1) Sahne duruşu anında gelsin; kareler gerçek asenkron IO ile çözülür.
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  // 2) Ekranı kur.
  final screen = ProviderScope(
    key: UniqueKey(),
    overrides: [
      ..._commonOverrides(prefs, charging: c.charging),
      ...c.overrides,
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: mode,
      home: c.build(),
    ),
  );
  await tester.pumpWidget(wrap?.call(screen) ?? screen);
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 120));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
  }
  await tester.pump();
}

Future<void> _shoot(
  WidgetTester tester,
  _Case c,
  ThemeMode mode,
  String suffix,
) async {
  await _pumpCase(tester, c, mode);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/${c.name}_$suffix.png'),
  );
}

/// README'nin başındaki görsel. Bütün telefonlar aynı boyda çizilir.
Future<void> _shootReadme(WidgetTester tester, List<_Case> cases) async {
  _Case named(String name) => cases.singleWhere((c) => c.name == name);

  Future<BannerShot> phone(String caption, _Case c, {bool dark = false}) async {
    final key = GlobalKey();
    await _pumpCase(
      tester,
      c,
      dark ? ThemeMode.dark : ThemeMode.light,
      wrap: (screen) => RepaintBoundary(key: key, child: screen),
    );
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2));
    expect((image!.width, image.height), (780, 1688), reason: caption);
    return BannerShot(
      caption,
      image,
      clock: c.charging ? '14:47' : '11:48',
      dark: dark,
    );
  }

  Future<BannerShot> watch(String caption, String file) async {
    final image = await tester.runAsync(() async {
      final bytes = File('docs/$file.png').readAsBytesSync();
      final codec = await ui.instantiateImageCodec(bytes);
      return (await codec.getNextFrame()).image;
    });
    return BannerShot(caption, image!);
  }

  // Testler gölgeyi sert bir leke olarak çizer; burada gerçek hâli istenir.
  debugDisableShadows = false;
  try {
    final banner = ReadmeBanner(
      phones: [
        await phone('Ana ekran', named('home_connected')),
        await phone(
          'Dijital anahtar',
          named('smart_access_connected'),
          dark: true,
        ),
        await phone('Klima', named('climate'), dark: true),
        await phone(
          'Şarj',
          _Case(
            'charging_tab',
            () => _tabbed(
              1,
              const ChargingScreen(),
              badges: const {'charge': Color(0xFF34C759)},
            ),
            charging: true,
          ),
        ),
      ],
      watches: [
        await watch('Batarya ve menzil', 'saat-ana'),
        await watch('Araç anahtarı', 'saat-anahtar'),
        await watch('Klima', 'saat-klima'),
      ],
    );
    tester.view.physicalSize = ReadmeBanner.size * 2;
    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewPadding = FakeViewPadding.zero;
    await tester.pumpWidget(banner);
    await expectLater(
      find.byType(ReadmeBanner),
      matchesGoldenFile('../../docs/ekranlar.png'),
    );
  } finally {
    debugDisableShadows = true;
  }
}

void main() {
  setUpAll(_loadFonts);

  final cases = <_Case>[
    _Case('vehicle_detail', () => _tabbed(0, const VehicleDetailScreen())),
    // Küçük telefon (360×640): kumanda ilk ekranda görünmeli.
    _Case(
      'home_small',
      () => _tabbed(0, const VehicleDetailScreen()),
      width: 360,
      height: 640,
    ),
    _Case(
      'home_connected',
      () => _tabbed(0, const VehicleDetailScreen()),
      overrides: [
        ..._linkOverrides(VehicleLinkPhase.connected),
        carPoseProvider.overrideWith(
          (ref) => CarPoseNotifier()..applyConfirmed(CarCommand.doorOpen),
        ),
      ],
    ),
    // İnternet yok: son bilinen batarya ve çalışmaya devam eden kumanda.
    _Case(
      'home_offline',
      () => _tabbed(0, const VehicleDetailScreen()),
      overrides: [
        vehicleSummaryProvider.overrideWith(
          (ref) async => throw const ApiNetworkException('yok'),
        ),
        lastKnownSummaryProvider.overrideWith((ref) async => _summary()),
        offlineKeyReadyProvider.overrideWith((ref) async => true),
      ],
    ),
    _Case('more', () => _tabbed(4, const MoreScreen())),
    _Case(
      'watch_connected',
      () => const WatchScreen(),
      overrides: _watch(WatchSharePhase.awaitingWatchKey),
    ),
    _Case(
      'watch_shared',
      () => const WatchScreen(),
      overrides: _watch(
        WatchSharePhase.awaitingWatchKey,
        key: WatchKeyRecord(
          CertificateDates(
            issuedAt: DateTime.utc(2026, 12, 1, 12),
            expiresAt: DateTime.utc(2027, 12, 1, 12),
          ),
          seenAt: _idleNow.subtract(const Duration(minutes: 3)),
        ),
      ),
    ),
    _Case(
      'watch_unpaired',
      () => const WatchScreen(),
      overrides: _watch(
        WatchSharePhase.idle,
        caps: const WatchCapabilities(supported: true),
      ),
    ),
    // Şarj oluyor: yeşil şimşek, yeşil durum satırı, nabız atan parça.
    _Case(
      'vehicle_detail_charging',
      () => _tabbed(
        0,
        const VehicleDetailScreen(),
        badges: const {'charge': Color(0xFF34C759)},
      ),
      charging: true,
    ),
    // Şarj ekranı: sentetik oturum ~45 dk, %38 → %48, ~11 kW AC.
    _Case(
      'charging',
      () => const ChargingScreen(),
      charging: true,
      height: 1750,
    ),
    _Case(
      'smart_access',
      () => const SmartAccessScreen(),
      overrides: [bleTransportProvider.overrideWithValue(FakeBleTransport())],
    ),
    // Araç kodu bekliyor: eşleştirme kodu öne çıkar.
    _Case(
      'smart_access_pairing',
      () => const SmartAccessScreen(),
      overrides: _linkOverrides(VehicleLinkPhase.pairing),
      height: 1000,
    ),
    // Bağlı: komutlar açık, kapılar ve bagaj açık çizilir.
    _Case(
      'smart_access_connected',
      () => const SmartAccessScreen(),
      overrides: [
        keyDatesProvider.overrideWith(
          (ref) async => CertificateDates(
            issuedAt: DateTime.utc(2026, 12, 1, 12),
            expiresAt: DateTime.utc(2027, 12, 1, 12),
          ),
        ),
        ..._linkOverrides(VehicleLinkPhase.connected),
        carPoseProvider.overrideWith(
          (ref) => CarPoseNotifier()
            ..applyConfirmed(CarCommand.doorOpen)
            ..applyConfirmed(CarCommand.etgOpen),
        ),
      ],
    ),
    _Case(
      'digital_key_setup',
      () => const DigitalKeyScreen(),
      overrides: [
        ..._linkOverrides(VehicleLinkPhase.pairing),
        accountIdProvider.overrideWithValue('sentetik'),
        keySetupProvider.overrideWith(_PairingSetup.new),
      ],
      height: 940,
    ),
    _Case('climate', () => const ClimateScreen()),
    _Case('settings', () => const SettingsScreen()),
    _Case('vehicles', () => const VehiclesScreen(manual: true)),
    _Case('login', () => const LoginScreen()),
    _Case(
      'login_no_api',
      () => const LoginScreen(),
      overrides: [apiProfileProvider.overrideWith((ref) => _NoApi())],
    ),
    _Case('api', () => const ApiScreen()),
    _Case('ota', () => const OtaScreen()),
    _Case('route_share', () => _tabbed(2, const RouteShareScreen())),
    for (final phase in [RouteSendPhase.found, RouteSendPhase.sent])
      _Case(
        'route_${phase.name}',
        () => _tabbed(2, const RouteShareScreen()),
        overrides: [
          routeSendProvider.overrideWith((ref) => _FixedRoute(ref, phase)),
        ],
      ),
  ];

  for (final c in cases) {
    for (final (mode, suffix) in [
      (ThemeMode.light, 'light'),
      (ThemeMode.dark, 'dark'),
    ]) {
      testWidgets(
        '${c.name} · $suffix',
        (tester) => _shoot(tester, c, mode, suffix),
        tags: ['screenshot'],
      );
    }
  }

  testWidgets(
    'README görseli',
    (tester) => _shootReadme(tester, cases),
    tags: ['screenshot'],
  );
}
