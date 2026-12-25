// Şarj arayüzü: Aracım şarj kartı (ölçülüyor / ölçüldü / READY2CHARGE / hata),
// Şarj ekranı (hedef yalnızca tahmin, fiyat, son şarj, geçmiş) ve 60 sn otomatik
// yenileme (yalnızca şarjda + ön planda + ekran üstteyken). Tüm veri sentetiktir.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/charging/charge_session_store.dart';
import 'package:opento66/src/charging/charging_providers.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/router/app_router.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/charging_card.dart';
import 'package:opento66/src/ui/charging_refresh_host.dart';
import 'package:opento66/src/ui/charging_screen.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/ui/vehicle_detail_screen.dart';

import 'support/charge_fixtures.dart';

const _vin = 'TESTVIN0000000001';
final _vehicle = VinEntry(
  vin: _vin,
  plate: '34TEST123',
  name: 'Test SUV',
  brand: 'Test',
  model: 'MODELX',
);

/// Sahte "şimdi": oturumun 46. dakikası.
final DateTime _now = t0.add(const Duration(minutes: 46));

VehicleSummary _summary({
  String? raw = 'CHRGMODE_CHARGE',
  bool charging = true,
  int soc = 48,
  double? energy = 38.65,
  int atMinute = 45,
  TripInfo? trip,
}) => VehicleSummary(
  vehicleKey: vehicleKeyFor(_vin),
  name: 'Test SUV',
  plate: '34TEST123',
  model: 'MODELX',
  batteryPercent: soc,
  batteryEnergyKwh: energy,
  range: const UnitValue(value: 115, unit: 'km', raw: 115),
  chargeModeRaw: raw,
  isCharging: charging,
  chargeMode: charging ? 'Şarj oluyor' : null,
  vehicleStatus: charging ? null : 'Park halinde',
  lastSyncAt: t0.add(Duration(minutes: atMinute)).toIso8601String(),
  fetchedAt: t0.add(Duration(minutes: atMinute)),
  lastChargeTrip: trip,
);

const _trip = TripInfo(
  distanceKm: 163.864,
  duration: Duration(hours: 10, minutes: 21),
  avgSpeedKmh: 15,
  avgConsumptionRaw: 33,
);

void _bigScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 3600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Ortak override'lar (ağ/BLE/native YOK).
List<Override> _overrides({
  required VehicleSummary summary,
  ChargeSessionStore? store,
  SharedPreferences? prefs,
}) => [
  tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
  selectedVehicleProvider.overrideWith((ref) => _vehicle),
  vehicleSummaryProvider.overrideWith((ref) async => summary),
  clockProvider.overrideWithValue(() => _now),
  if (prefs != null) sharedPreferencesProvider.overrideWithValue(prefs),
  if (store != null) chargeSessionStoreProvider.overrideWith((ref) => store),
];

Widget _app(Widget home, List<Override> overrides) => ProviderScope(
  overrides: overrides,
  child: MaterialApp(
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    home: home,
  ),
);

/// Kartı (host ile birlikte) tek başına gösterir.
Widget _cardHost() => const ChargingRefreshHost(
  child: Scaffold(body: SingleChildScrollView(child: ChargingCard())),
);

String _textOf(WidgetTester tester, String key) {
  final w = tester.widget<Text>(find.byKey(Key(key)));
  return w.data ?? w.textSpan!.toPlainText();
}

double _num(String text) =>
    double.parse(text.replaceAll(RegExp(r'[^0-9,]'), '').replaceAll(',', '.'));

void main() {
  group('şarj kartı', () {
    testWidgets('ölçülüyor: güç yok → açıklama + "Ölçülüyor" hapı', (
      tester,
    ) async {
      _bigScreen(tester);
      final store = ChargeSessionStore()
        ..add(sample(44, soc: 48, kwh: 38.5, km: 115));
      await tester.pumpWidget(
        _app(_cardHost(), _overrides(summary: _summary(), store: store)),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('charging_card')), findsOneWidget);
      expect(_textOf(tester, 'charging_title'), 'Şarj oluyor');
      expect(
        find.text('Hız ölçülüyor — araç birkaç veri gönderince hesaplanır'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('charging_power')), findsNothing);
      expect(find.byKey(const Key('charging_eta')), findsNothing);
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(const Key('charging_type_chip')),
                matching: find.byType(Text),
              ),
            )
            .data,
        'Ölçülüyor',
      );
      expect(
        _textOf(tester, 'charging_footer'),
        startsWith('Tahmini · araç verisi'),
      );
      // Host özet örneğini depoya ekledi.
      expect(store.samples, hasLength(2));
    });

    testWidgets('ölçüldü (AC): kW, km/sa, ETA, mini istatistik, "AC · yavaş"', (
      tester,
    ) async {
      _bigScreen(tester);
      final store = ChargeSessionStore();
      for (final s in linearCharge(kw: 11, count: 15)) {
        store.add(s);
      }
      await tester.pumpWidget(
        _app(_cardHost(), _overrides(summary: _summary(), store: store)),
      );
      await tester.pump();
      await tester.pump();

      expect(_num(_textOf(tester, 'charging_power')), closeTo(11, 0.1));
      expect(_textOf(tester, 'charging_power'), endsWith(' kW'));
      expect(
        _textOf(tester, 'charging_rate'),
        matches(RegExp(r'^\+\d+ km/sa$')),
      );
      final eta = _textOf(tester, 'charging_eta');
      expect(eta, startsWith("%100'e "));
      expect(eta, contains(' sa '));
      expect(eta, contains('~'));
      expect(_textOf(tester, 'charging_mini'), contains('kWh'));
      expect(_textOf(tester, 'charging_mini'), contains('km'));
      expect(_textOf(tester, 'charging_mini'), contains('dk'));
      expect(
        find.descendant(
          of: find.byKey(const Key('charging_type_chip')),
          matching: find.text('AC · yavaş'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('charging_measuring')), findsNothing);
      // AC'de "%80'e" satırı yok.
      expect(find.byKey(const Key('charging_eta80')), findsNothing);
    });

    testWidgets('ölçüldü (DC): "DC · hızlı" + %80 satırı', (tester) async {
      _bigScreen(tester);
      final store = ChargeSessionStore();
      for (final s in linearCharge(kw: 60, count: 8, stepMin: 2)) {
        store.add(s); // 0..14 dk, 30,4 → 44,4 kWh
      }
      await tester.pumpWidget(
        _app(
          _cardHost(),
          _overrides(
            summary: _summary(soc: 55, energy: 44.4, atMinute: 15),
            store: store,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(
        find.descendant(
          of: find.byKey(const Key('charging_type_chip')),
          matching: find.text('DC · hızlı'),
        ),
        findsOneWidget,
      );
      expect(_num(_textOf(tester, 'charging_power')), greaterThan(50));
      expect(_textOf(tester, 'charging_eta80'), startsWith("%80'e "));
    });

    testWidgets('READY2CHARGE: "Fiş takılı · şarja hazır", güç alanı yok', (
      tester,
    ) async {
      _bigScreen(tester);
      await tester.pumpWidget(
        _app(
          _cardHost(),
          _overrides(
            summary: _summary(raw: 'CHRGMODE_READY2CHARGE', charging: false),
            store: ChargeSessionStore(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(_textOf(tester, 'charging_title'), 'Fiş takılı · şarja hazır');
      expect(find.byKey(const Key('charging_power')), findsNothing);
      expect(find.byKey(const Key('charging_measuring')), findsNothing);
      expect(find.byKey(const Key('charging_type_chip')), findsNothing);
      expect(_textOf(tester, 'charging_footer'), startsWith('Araç verisi'));
    });

    testWidgets('uzun ERROR (≥ 10 dk, oturum yok): kırmızı "Şarj hatası"', (
      tester,
    ) async {
      _bigScreen(tester);
      final store = ChargeSessionStore()
        ..add(sample(33, soc: 48, charging: false, mode: 'CHRGMODE_ERROR'))
        ..add(sample(39, soc: 48, charging: false, mode: 'CHRGMODE_ERROR'));
      await tester.pumpWidget(
        _app(
          _cardHost(),
          _overrides(
            summary: _summary(raw: 'CHRGMODE_ERROR', charging: false),
            store: store,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final title = tester.widget<Text>(
        find.byKey(const Key('charging_title')),
      );
      expect(title.data, 'Şarj hatası');
      expect(title.style!.color, AppTheme.light().extension<AppTokens>()!.red);
    });

    testWidgets('şarjla ilgisiz durumda kart hiç çizilmez', (tester) async {
      _bigScreen(tester);
      await tester.pumpWidget(
        _app(
          _cardHost(),
          _overrides(
            summary: _summary(raw: 'CHRGMODE_STANDBY', charging: false),
            store: ChargeSessionStore(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('charging_card')), findsNothing);
    });

    testWidgets('dokununca /vehicle/charging açılır', (tester) async {
      _bigScreen(tester);
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => _cardHost()),
          GoRoute(
            path: AppRoutes.charging,
            builder: (_, _) => const Scaffold(body: Text('SARJ-EKRANI')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(
            summary: _summary(),
            store: ChargeSessionStore(),
          ),
          child: MaterialApp.router(
            theme: AppTheme.light(),
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(AppRoutes.charging, '/vehicle/charging');
      await tester.tap(find.byKey(const Key('charging_card')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('SARJ-EKRANI'), findsOneWidget);
    });
  });

  group('Aracım ekranı entegrasyonu', () {
    List<Override> detailOverrides(
      VehicleSummary s,
      ChargeSessionStore store,
    ) => [
      ..._overrides(summary: s, store: store),
      otaStatusProvider.overrideWith(
        (ref) async => const OtaStatus(
          ok: true,
          vehicleCount: 1,
          totalUpdates: 0,
          vehicles: [],
        ),
      ),
      climateStatusProvider.overrideWith(
        (ref) async => const ClimateStatus(
          available: true,
          activate: false,
          temperatureC: 22,
        ),
      ),
      currentRouteProvider.overrideWith(
        (ref) async => const CompanionRoute(ownerId: 'x'),
      ),
    ];

    testWidgets('şarjdayken kart var, durum satırı yok', (tester) async {
      _bigScreen(tester);
      await tester.pumpWidget(
        _app(
          const VehicleDetailScreen(),
          detailOverrides(_summary(), ChargeSessionStore()),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('charging_card')), findsOneWidget);
      expect(find.byKey(const Key('vehicle_meta_line')), findsNothing);
    });

    testWidgets('şarj değilken kart yok; son şarjdan beri km gösterilir', (
      tester,
    ) async {
      _bigScreen(tester);
      await tester.pumpWidget(
        _app(
          const VehicleDetailScreen(),
          detailOverrides(
            _summary(raw: 'CHRGMODE_STANDBY', charging: false, trip: _trip),
            ChargeSessionStore(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('charging_card')), findsNothing);
      expect(find.byKey(const Key('vehicle_meta_line')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('tile_trip')),
          matching: find.text('164 km'),
        ),
        findsOneWidget,
      );
    });
  });

  group('Şarj ekranı', () {
    Future<ProviderContainer> pumpScreen(
      WidgetTester tester, {
      VehicleSummary? summary,
      ChargeSessionStore? store,
      SharedPreferences? prefs,
    }) async {
      _bigScreen(tester);
      await tester.pumpWidget(
        _app(
          const ChargingScreen(),
          _overrides(
            summary: summary ?? _summary(trip: _trip),
            store: store ?? ChargeSessionStore(),
            prefs: prefs,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      return ProviderScope.containerOf(
        tester.element(find.byType(ChargingScreen)),
      );
    }

    testWidgets('hedef yalnızca tahmindir: araçtaki limiti değiştirmez notu', (
      tester,
    ) async {
      await pumpScreen(tester);
      expect(
        find.text(
          'Yalnızca tahmin içindir; araçtaki şarj limitini değiştirmez.',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('araçtaki şarj limitini değiştirmez'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('charge_target_segment')), findsOneWidget);
      // Güvenlik: Stop/Durdur/Başlat metni yok.
      expect(find.textContaining('Stop'), findsNothing);
      expect(find.textContaining('Durdur'), findsNothing);
      expect(find.textContaining('durdur'), findsNothing);
      expect(find.textContaining('Başlat'), findsNothing);
      // Bilgi notu.
      expect(
        find.textContaining('Araç servisleri şarj gücü vermez'),
        findsOneWidget,
      );
    });

    testWidgets(
      'hedef seçimi (80/90/100) tahmin hedefini ve kalan süreyi değiştirir',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final store = ChargeSessionStore();
        for (final s in linearCharge(kw: 11, count: 15)) {
          store.add(s);
        }
        final c = await pumpScreen(tester, store: store, prefs: prefs);
        expect(c.read(chargingPrefsProvider).targetPercent, 100);
        expect(find.text('Kalan süre (%100)'), findsOneWidget);
        final before = _textOf(tester, 'charge_stat_remaining');

        await tester.tap(find.text('%80'));
        await tester.pump(const Duration(milliseconds: 400));
        expect(c.read(chargingPrefsProvider).targetPercent, 80);
        expect(prefs.getInt(ChargePrefKeys.targetPercent), 80);
        expect(find.text('Kalan süre (%80)'), findsOneWidget);
        expect(_textOf(tester, 'charge_stat_remaining'), isNot(before));
      },
    );

    testWidgets('şarjda: istatistik ızgarası ve grafik dolu', (tester) async {
      final store = ChargeSessionStore();
      for (final s in linearCharge(kw: 11, count: 15)) {
        store.add(s);
      }
      await pumpScreen(tester, store: store);
      expect(find.byKey(const Key('charge_ring')), findsOneWidget);
      expect(find.text('%'), findsOneWidget);
      expect(find.byKey(const Key('charge_chart')), findsOneWidget);
      expect(find.byKey(const Key('charge_chart_empty')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('charge_stats')),
          matching: find.byType(Text),
        ),
        findsWidgets,
      );
      final power = tester
          .widget<Text>(find.byKey(const Key('charge_stat_power')))
          .textSpan!
          .toPlainText();
      expect(_num(power), closeTo(11, 0.1));
      expect(find.text('Menzil hızı'), findsOneWidget);
      expect(find.text('Bitiş saati'), findsOneWidget);
      expect(find.text('Eklenen enerji'), findsOneWidget);
      expect(find.text('Eklenen menzil'), findsOneWidget);
      // Fiyat girilmediyse maliyet hücresi yok.
      expect(find.text('Maliyet (tahmini)'), findsNothing);
    });

    testWidgets('şarj yokken: "Şarj etmiyor", boş ızgara ve grafik gizli', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        summary: _summary(raw: 'CHRGMODE_STANDBY', charging: false),
      );
      expect(find.text('Şarj etmiyor'), findsOneWidget);
      expect(find.byKey(const Key('charge_stats')), findsNothing);
      expect(find.text('Oturum'), findsNothing);
      expect(find.byKey(const Key('charge_type_chip')), findsNothing);
    });

    testWidgets('elektrik fiyatı: diyalogdan girilir, maliyet hücresi çıkar', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = ChargeSessionStore();
      for (final s in linearCharge(kw: 11, count: 15)) {
        store.add(s);
      }
      final c = await pumpScreen(tester, store: store, prefs: prefs);
      expect(find.text('Ekle'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('charge_price_row')));
      await tester.tap(find.byKey(const Key('charge_price_row')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('charge_price_field')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('charge_price_field')),
        '4,50',
      );
      await tester.tap(find.byKey(const Key('charge_price_save')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(c.read(chargingPrefsProvider).pricePerKwh, 4.5);
      expect(prefs.getDouble(ChargePrefKeys.pricePerKwh), 4.5);
      expect(find.text('4,50 ₺/kWh'), findsOneWidget);
      expect(find.text('Maliyet (tahmini)'), findsOneWidget);
    });

    testWidgets('geçersiz fiyat kaydedilmez', (tester) async {
      final c = await pumpScreen(tester);
      await tester.ensureVisible(find.byKey(const Key('charge_price_row')));
      await tester.tap(find.byKey(const Key('charge_price_row')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(
        find.byKey(const Key('charge_price_field')),
        'abc',
      );
      await tester.tap(find.byKey(const Key('charge_price_save')));
      await tester.pump();
      expect(find.text('Geçerli bir sayı gir (ör. 4,50).'), findsOneWidget);
      expect(c.read(chargingPrefsProvider).pricePerKwh, isNull);
    });

    testWidgets(
      'son şarjdan beri: mesafe km, süre, hız; tüketim birimi doğrulanmadı',
      (tester) async {
        await pumpScreen(tester);
        final card = find.byKey(const Key('charge_last_trip'));
        await tester.ensureVisible(card);
        expect(find.text('Son şarjdan beri'), findsOneWidget);
        expect(find.text('164 km'), findsOneWidget);
        expect(find.text('10 sa 21 dk'), findsOneWidget);
        expect(find.text('15 km/sa'), findsOneWidget);
        // Birimi bilinmeyen ham tüketim değeri kullanıcıya gösterilmez.
        expect(find.text('33,0'), findsNothing);
      },
    );

    testWidgets('lastChargeTrip yoksa kart gösterilmez', (tester) async {
      await pumpScreen(tester, summary: _summary());
      expect(find.byKey(const Key('charge_last_trip')), findsNothing);
      expect(find.text('Son şarjdan beri'), findsNothing);
    });

    testWidgets('geçmiş oturumlar: %a → %b, kWh, kW, tür', (tester) async {
      final store = ChargeSessionStore();
      for (final s in linearCharge(kw: 11, count: 16)) {
        store.add(s);
      }
      store.add(sample(70, soc: 48, kwh: 38.65, charging: false));
      await pumpScreen(
        tester,
        store: store,
        summary: _summary(
          raw: 'CHRGMODE_STANDBY',
          charging: false,
          atMinute: 71,
        ),
      );
      await tester.ensureVisible(find.byKey(const Key('charge_history')));
      expect(find.text('%38 → %48'), findsOneWidget);
      expect(
        find.textContaining(
          RegExp(r'bugün 14:00 · \+\d+,\d kWh · 1[01],\d kW · AC'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('charge_history_empty')), findsNothing);
    });

    testWidgets('geçmiş boşken açıklama gösterilir', (tester) async {
      await pumpScreen(tester);
      await tester.ensureVisible(find.byKey(const Key('charge_history_empty')));
      expect(find.byKey(const Key('charge_history_empty')), findsOneWidget);
    });
  });

  group('otomatik yenileme (60 sn)', () {
    int fetches = 0;
    late ChargeSessionStore store;

    /// Her çağrıda artan zaman damgalı özet üretir (örnekler çoğalır).
    List<Override> counting({required bool charging}) => [
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      selectedVehicleProvider.overrideWith((ref) => _vehicle),
      clockProvider.overrideWithValue(() => _now),
      chargeSessionStoreProvider.overrideWith((ref) => store),
      vehicleSummaryProvider.overrideWith((ref) async {
        fetches++;
        return _summary(
          raw: charging ? 'CHRGMODE_CHARGE' : 'CHRGMODE_STANDBY',
          charging: charging,
          atMinute: fetches,
        );
      }),
    ];

    setUp(() {
      fetches = 0;
      store = ChargeSessionStore();
    });

    testWidgets('şarj DEĞİLKEN Timer kurulmaz: özet yenilenmez', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const ChargingRefreshHost(child: SizedBox()),
          counting(charging: false),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(fetches, 1);
      expect(store.samples, hasLength(1), reason: 'özet yine de örnek olur');

      await tester.pump(const Duration(seconds: 61));
      await tester.pump(const Duration(seconds: 61));
      await tester.pump(const Duration(minutes: 10));
      expect(fetches, 1, reason: 'otomatik yenileme yok');
      expect(store.samples, hasLength(1));
    });

    testWidgets('şarjdayken 60 sn\'de bir yenilenir; her özet örnek olur', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const ChargingRefreshHost(child: SizedBox()),
          counting(charging: true),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(fetches, 1);

      await tester.pump(const Duration(seconds: 59));
      expect(fetches, 1, reason: '60 sn dolmadan yenilenmez');
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(fetches, 2);
      await tester.pump(const Duration(seconds: 60));
      await tester.pump();
      expect(fetches, 3);
      expect(store.samples, hasLength(3));

      // Ekran kaldırılınca Timer iptal olur (bekleyen Timer kalmamalı).
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
      expect(fetches, 3);
    });

    testWidgets('uygulama arka plandayken durur, öne gelince hemen tazeler', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const ChargingRefreshHost(child: SizedBox()),
          counting(charging: true),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(fetches, 1);

      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump(const Duration(minutes: 5));
      expect(fetches, 1, reason: 'arka planda yenileme yok');

      for (final s in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump();
      await tester.pump();
      expect(fetches, 2, reason: 'öne dönünce şarjdaysa hemen tazelenir');
      await tester.pump(const Duration(seconds: 61));
      await tester.pump();
      expect(fetches, 3);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ekran başka ekranın altındayken (ticker kapalı) yenilenmez', (
      tester,
    ) async {
      final overrides = counting(charging: true);
      Widget tree(bool top) => _app(
        TickerMode(
          enabled: top,
          child: const ChargingRefreshHost(child: SizedBox()),
        ),
        overrides,
      );
      await tester.pumpWidget(tree(false));
      await tester.pump();
      await tester.pump();
      expect(fetches, 1);
      await tester.pump(const Duration(minutes: 5));
      expect(fetches, 1, reason: 'örtülü ekran yenilemez');

      await tester.pumpWidget(tree(true));
      await tester.pump(const Duration(seconds: 61));
      await tester.pump();
      expect(fetches, 2);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
