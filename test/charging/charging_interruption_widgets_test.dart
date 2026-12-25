// Şarj kesintisi arayüzü: kart "Şarj oluyor" kalır (duraksadı/uyarı YOK), Şarj
// ekranında kesinti özeti + alt sayfa, geçmişte kesinti sayısı; Aracım başlığında
// "Son veri" satırı. Tüm veri sentetiktir.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/charging/charge_models.dart';
import 'package:opento66/src/charging/charge_session_store.dart';
import 'package:opento66/src/charging/charging_providers.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/charging_card.dart';
import 'package:opento66/src/ui/charging_refresh_host.dart';
import 'package:opento66/src/ui/charging_screen.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/ui/vehicle_detail_screen.dart';

import 'support/charge_fixtures.dart';

final _vehicle = VinEntry(
  vin: 'TESTVIN0000000001',
  plate: '34TEST123',
  name: 'Test SUV',
  model: 'MODELX',
);

/// Gerçek dizinin 21. dk'sı (ERROR) anı: özet o örneği temsil eder.
VehicleSummary _summaryAtSample(ChargeSample s) => VehicleSummary(
  vehicleKey: 'k',
  name: 'Test SUV',
  plate: '34TEST123',
  model: 'MODELX',
  batteryPercent: s.soc,
  batteryEnergyKwh: double.parse(s.energyKwh!.toStringAsFixed(1)),
  batteryEnergyKwhRaw: s.energyKwh,
  range: UnitValue(value: s.rangeKm!, unit: 'km', raw: s.rangeKm!),
  chargeModeRaw: s.chargeModeRaw,
  isCharging: s.charging,
  vehicleStatus: s.charging ? null : 'Park halinde',
  lastSyncAt: s.at.toIso8601String(),
  fetchedAt: s.at,
);

void _big(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 3600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

List<Override> _ov(
  VehicleSummary s,
  ChargeSessionStore store,
  DateTime now,
) => [
  tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
  selectedVehicleProvider.overrideWith((ref) => _vehicle),
  vehicleSummaryProvider.overrideWith((ref) async => s),
  clockProvider.overrideWithValue(() => now),
  chargeSessionStoreProvider.overrideWith((ref) => store),
  otaStatusProvider.overrideWith(
    (ref) async => const OtaStatus(
      ok: true,
      vehicleCount: 1,
      totalUpdates: 0,
      vehicles: [],
    ),
  ),
  climateStatusProvider.overrideWith(
    (ref) async =>
        const ClimateStatus(available: true, activate: false, temperatureC: 22),
  ),
  currentRouteProvider.overrideWith(
    (ref) async => const CompanionRoute(ownerId: 'x'),
  ),
];

Widget _app(Widget home, List<Override> o) => ProviderScope(
  overrides: o,
  child: MaterialApp(theme: AppTheme.light(), home: home),
);

String _txt(WidgetTester t, String key) {
  final w = t.widget<Text>(find.byKey(Key(key)));
  return w.data ?? w.textSpan!.toPlainText();
}

/// Gerçek dizinin [idx]'e kadar olan örneklerini depoya yükler (idx dahil değil).
ChargeSessionStore _storeUpTo(int idx) {
  final store = ChargeSessionStore();
  for (final s in realInterrupted().take(idx)) {
    store.add(s);
  }
  return store;
}

void main() {
  final real = realInterrupted();

  group('kart: kesinti sırasında "Şarj oluyor" kalır', () {
    for (final (idx, mode) in [(7, 'STANDBY'), (8, 'ERROR')]) {
      testWidgets('son örnek $mode: normal başlık, uyarı/duraksadı yok', (
        tester,
      ) async {
        _big(tester);
        final at = real[idx];
        await tester.pumpWidget(
          _app(
            const ChargingRefreshHost(
              child: Scaffold(
                body: SingleChildScrollView(child: ChargingCard()),
              ),
            ),
            _ov(_summaryAtSample(at), _storeUpTo(idx), at.at),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(_txt(tester, 'charging_title'), 'Şarj oluyor');
        final title = tester.widget<Text>(
          find.byKey(const Key('charging_title')),
        );
        expect(
          title.style!.color,
          isNot(AppTheme.light().extension<AppTokens>()!.red),
        );
        expect(find.textContaining('duraksadı'), findsNothing);
        expect(find.textContaining('Şarj hatası'), findsNothing);
        expect(find.textContaining('kendiliğinden'), findsNothing);
        // Güç ölçülmüş (~8 kW), AC, ETA var.
        final kw = double.parse(
          _txt(
            tester,
            'charging_power',
          ).replaceAll(RegExp(r'[^0-9,]'), '').replaceAll(',', '.'),
        );
        expect(kw, closeTo(8.3, 1.0));
        expect(find.text('AC · yavaş'), findsOneWidget);
        expect(find.byKey(const Key('charging_eta')), findsOneWidget);
        expect(find.byKey(const Key('charging_measuring')), findsNothing);
      });
    }

    testWidgets('Aracım: kesintide de şimşek + kart, uyarı yok', (
      tester,
    ) async {
      _big(tester);
      final at = real[8]; // ERROR
      await tester.pumpWidget(
        _app(
          const VehicleDetailScreen(),
          _ov(_summaryAtSample(at), _storeUpTo(8), at.at),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('charging_card')), findsOneWidget);
      expect(find.byKey(const Key('charging_bolt')), findsOneWidget);
      expect(find.textContaining('Şarj hatası'), findsNothing);
      expect(find.textContaining('duraksadı'), findsNothing);
    });
  });

  group('Şarj ekranı: kesinti özeti ve alt sayfa', () {
    Future<void> pumpScreen(
      WidgetTester tester,
      VehicleSummary s,
      ChargeSessionStore store,
      DateTime now,
    ) async {
      _big(tester);
      await tester.pumpWidget(_app(const ChargingScreen(), _ov(s, store, now)));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('kesintisiz oturum: "Kesintisiz"', (tester) async {
      final store = ChargeSessionStore();
      for (final s in linearCharge(kw: 11, count: 15)) {
        store.add(s);
      }
      final last = linearCharge(kw: 11, count: 16).last;
      await pumpScreen(
        tester,
        _summaryAtSample(
          ChargeSample(
            at: last.at,
            soc: last.soc,
            energyKwh: last.energyKwh,
            rangeKm: last.rangeKm,
            charging: true,
            chargeModeRaw: 'CHRGMODE_CHARGE',
          ),
        ),
        store,
        last.at,
      );
      expect(_txt(tester, 'charge_interruptions_text'), 'Kesintisiz');
    });

    testWidgets('1 kesinti: "1 kesinti · toplam 4 dk"; dokununca alt sayfa', (
      tester,
    ) async {
      final at = real.last;
      await pumpScreen(
        tester,
        _summaryAtSample(at),
        _storeUpTo(real.length - 1),
        at.at,
      );
      expect(
        _txt(tester, 'charge_interruptions_text'),
        '1 kesinti · toplam 4 dk',
      );
      // Chip'lerde duraksadı/hata yok; "Şarj oluyor".
      expect(find.text('Şarj oluyor'), findsOneWidget);
      expect(find.textContaining('duraksadı'), findsNothing);

      await tester.ensureVisible(
        find.byKey(const Key('charge_interruptions_row')),
      );
      await tester.tap(find.byKey(const Key('charge_interruptions_row')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Kesintiler'), findsOneWidget);
      expect(find.text('14:18 – 14:22'), findsOneWidget);
      expect(find.text('4 dk'), findsOneWidget);
      expect(find.text('Hata'), findsOneWidget, reason: 'en kötü mod ERROR');
      expect(find.text('Beklemede'), findsNothing);
      expect(
        find.text('Bu liste servise göstermek için kullanılabilir.'),
        findsOneWidget,
      );
    });

    testWidgets('STANDBY-only kesinti "Beklemede" etiketi', (tester) async {
      final store = ChargeSessionStore()
        ..add(sample(0, soc: 50, kwh: 40, charging: true))
        ..add(sample(3, soc: 50, kwh: 40.3, charging: true))
        ..add(
          sample(
            5,
            soc: 50,
            kwh: 40.4,
            charging: false,
            mode: 'CHRGMODE_STANDBY',
          ),
        )
        ..add(sample(8, soc: 51, kwh: 40.7, charging: true));
      final at = sample(10, soc: 51, kwh: 40.9, km: 110, charging: true);
      await pumpScreen(tester, _summaryAtSample(at), store, at.at);
      await tester.ensureVisible(
        find.byKey(const Key('charge_interruptions_row')),
      );
      await tester.tap(find.byKey(const Key('charge_interruptions_row')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Beklemede'), findsOneWidget);
      expect(find.text('Hata'), findsNothing);
      expect(find.text('14:03 – 14:08'), findsOneWidget);
    });

    testWidgets('geçmiş oturum: kesinti sayısı + dokununca aynı sayfa', (
      tester,
    ) async {
      final store = ChargeSessionStore();
      for (final s in real) {
        store.add(s);
      }
      store.add(sample(60, soc: 54, kwh: 41.92, charging: false));
      expect(store.sessions, hasLength(1));
      final at = sample(60, soc: 54, kwh: 41.9, km: 120, charging: false);
      await pumpScreen(
        tester,
        VehicleSummary(
          vehicleKey: 'k',
          name: 'n',
          batteryPercent: 54,
          chargeModeRaw: 'CHRGMODE_STANDBY',
          lastSyncAt: at.at.toIso8601String(),
          fetchedAt: at.at,
        ),
        store,
        at.at,
      );
      await tester.ensureVisible(find.byKey(const Key('charge_history')));
      expect(find.textContaining('1 kesinti'), findsOneWidget);
      expect(
        find.byKey(const Key('charge_interruptions_row')),
        findsNothing,
        reason: 'oturum yokken canlı satır yok',
      );

      await tester.tap(find.textContaining('1 kesinti'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Kesintiler'), findsOneWidget);
      expect(find.text('14:18 – 14:22'), findsOneWidget);
      expect(find.text('Hata'), findsOneWidget);
    });

    testWidgets('kesintisiz geçmiş satırı "kesintisiz" + boş sayfa', (
      tester,
    ) async {
      final store = ChargeSessionStore();
      for (final s in linearCharge(kw: 11, count: 16)) {
        store.add(s);
      }
      store.add(sample(70, soc: 48, kwh: 38.65, charging: false));
      final at = sample(70, soc: 48, kwh: 38.65, charging: false);
      await pumpScreen(
        tester,
        VehicleSummary(
          vehicleKey: 'k',
          name: 'n',
          batteryPercent: 48,
          chargeModeRaw: 'CHRGMODE_STANDBY',
          lastSyncAt: at.at.toIso8601String(),
          fetchedAt: at.at,
        ),
        store,
        at.at,
      );
      await tester.ensureVisible(find.byKey(const Key('charge_history')));
      expect(find.textContaining('kesintisiz'), findsOneWidget);
      await tester.tap(find.textContaining('kesintisiz'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('interruptions_empty')), findsOneWidget);
      expect(find.byKey(const Key('interruptions_note')), findsOneWidget);
    });
  });

  group('otomatik yenileme: kesinti sırasında da sürer', () {
    testWidgets('STANDBY bildirilse de aktif oturumda 60 sn timer çalışır', (
      tester,
    ) async {
      var fetches = 0;
      final store = ChargeSessionStore()
        ..add(sample(0, soc: 50, kwh: 40, charging: true));
      await tester.pumpWidget(
        _app(const ChargingRefreshHost(child: SizedBox()), [
          tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
          selectedVehicleProvider.overrideWith((ref) => _vehicle),
          clockProvider.overrideWithValue(() => t0),
          chargeSessionStoreProvider.overrideWith((ref) => store),
          vehicleSummaryProvider.overrideWith((ref) async {
            fetches++;
            return _summaryAtSample(
              sample(
                fetches * 1.0,
                soc: 50,
                kwh: 40,
                km: 100,
                charging: false,
                mode: 'CHRGMODE_STANDBY',
              ),
            );
          }),
        ]),
      );
      await tester.pump();
      await tester.pump();
      expect(fetches, 1);
      await tester.pump(const Duration(seconds: 61));
      await tester.pump();
      expect(fetches, 2, reason: 'kesintide de yenilemeye devam');
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Aracım başlığı: Son veri satırı', () {
    Future<void> pumpHeader(
      WidgetTester tester,
      DateTime when,
      DateTime now,
    ) async {
      _big(tester);
      final s = VehicleSummary(
        vehicleKey: 'k',
        name: 'Test SUV',
        plate: '34TEST123',
        model: 'MODELX',
        batteryPercent: 58,
        vehicleStatus: 'Park halinde',
        lastSyncAt: when.toIso8601String(),
        fetchedAt: now,
      );
      await tester.pumpWidget(
        _app(const VehicleDetailScreen(), _ov(s, ChargeSessionStore(), now)),
      );
      await tester.pump();
      await tester.pump();
    }

    Color dot(WidgetTester t) {
      final box = t.widget<Container>(find.byKey(const Key('last_data_dot')));
      return (box.decoration! as BoxDecoration).color!;
    }

    String line(WidgetTester t) => t
        .widget<Text>(
          find.descendant(
            of: find.byKey(const Key('vehicle_last_data_line')),
            matching: find.byType(Text),
          ),
        )
        .data!;

    final tokens = AppTheme.light().extension<AppTokens>()!;
    final now = DateTime(2026, 12, 21, 11, 48);

    testWidgets('bugün ≤5 dk: "Bugün 11:46 · 2 dk önce", yeşil', (
      tester,
    ) async {
      await pumpHeader(tester, DateTime(2026, 12, 21, 11, 46), now);
      expect(line(tester), '11:46 · 2 dk önce');
      expect(dot(tester), tokens.green);
    });

    testWidgets('≤60 dk turuncu', (tester) async {
      await pumpHeader(tester, DateTime(2026, 12, 21, 11, 10), now);
      expect(line(tester), '11:10 · 38 dk önce');
      expect(dot(tester), tokens.orange);
    });

    testWidgets('dün: "Dün 18:40"; eski → label3', (tester) async {
      await pumpHeader(tester, DateTime(2026, 12, 20, 18, 40), now);
      expect(line(tester), 'Dün 18:40 · 17 sa önce');
      expect(dot(tester), tokens.label3);
    });

    testWidgets('daha eski: "14 Ara 07:05"', (tester) async {
      await pumpHeader(tester, DateTime(2026, 12, 14, 7, 5), now);
      expect(line(tester), startsWith('14 Ara 07:05 · '));
      expect(dot(tester), tokens.label3);
    });

    testWidgets(
      'tek satır: ellipsis ile taşar, zaman meta satırında tekrar etmez',
      (tester) async {
        await pumpHeader(tester, DateTime(2026, 12, 21, 11, 46), now);
        final t = tester.widget<Text>(
          find.descendant(
            of: find.byKey(const Key('vehicle_last_data_line')),
            matching: find.byType(Text),
          ),
        );
        expect(t.maxLines, 1);
        expect(t.overflow, TextOverflow.ellipsis);
        expect(find.byKey(const Key('vehicle_meta_line')), findsOneWidget);
        expect(_txt(tester, 'vehicle_meta_line'), 'Park halinde');
        expect(find.textContaining('güncellendi'), findsNothing);
      },
    );

    testWidgets('lastSyncAt yoksa fetchedAt kullanılır', (tester) async {
      _big(tester);
      final s = VehicleSummary(
        vehicleKey: 'k',
        name: 'n',
        fetchedAt: DateTime(2026, 12, 21, 11, 45),
      );
      await tester.pumpWidget(
        _app(const VehicleDetailScreen(), _ov(s, ChargeSessionStore(), now)),
      );
      await tester.pump();
      await tester.pump();
      expect(line(tester), '11:45 · 3 dk önce');
    });
  });
}
