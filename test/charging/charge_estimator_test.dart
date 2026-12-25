// ChargeEstimator: güç / tür / ETA / kapasite / toplamlar / oturum özeti.
// Tüm veri sentetiktir.

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/charging/charge_estimator.dart';
import 'package:opento66/src/charging/charge_models.dart';
import 'package:opento66/src/cloud/models.dart';

import 'support/charge_fixtures.dart';

void main() {
  group('kapasite', () {
    test('enerji/% medyanı (% ≥ 10 olanlar)', () {
      final cap = ChargeEstimator.capacityKwh([
        sample(0, soc: 50, kwh: 40), // 80
        sample(3, soc: 60, kwh: 48.6), // 81
        sample(6, soc: 70, kwh: 56), // 80
        sample(9, soc: 5, kwh: 9), // % < 10 → yok sayılır (180 olurdu)
        sample(12, soc: 55), // enerji yok
      ]);
      expect(cap, 80);
    });

    test('çift sayıda örnekte iki ortanın ortalaması', () {
      final cap = ChargeEstimator.capacityKwh([
        sample(0, soc: 50, kwh: 40), // 80
        sample(3, soc: 50, kwh: 41), // 82
      ]);
      expect(cap, 81);
    });

    test(
      'örnek yoksa nav kapasitesi, o da yoksa model varsayılanı, yoksa null',
      () {
        expect(ChargeEstimator.capacityKwh([], navCapacityKwh: 52.4), 52.4);
        expect(ChargeEstimator.capacityKwh([], model: 'MODELX'), 88.5);
        expect(ChargeEstimator.capacityKwh([], model: 'Test MODELS'), 88.5);
        expect(ChargeEstimator.capacityKwh([], model: 'Başka'), isNull);
        expect(ChargeEstimator.capacityKwh([]), isNull);
      },
    );
  });

  group('güç (kW)', () {
    test('AC: sabit 11 kW → doğrusal regresyon 11 kW, tür AC', () {
      final p = ChargeEstimator.powerKw(linearCharge(kw: 11));
      expect(p, closeTo(11.0, 0.05));
      expect(ChargeEstimator.chargeType(p), ChargeType.ac);
    });

    test('DC: 60 kW → tür DC', () {
      final p = ChargeEstimator.powerKw(
        linearCharge(kw: 60, count: 8, stepMin: 2),
      );
      expect(p, closeTo(60, 0.5));
      expect(ChargeEstimator.chargeType(p), ChargeType.dc);
    });

    test('tür eşiği: 11.5 AC, üstü DC, null bilinmiyor', () {
      expect(ChargeEstimator.chargeType(11.5), ChargeType.ac);
      expect(ChargeEstimator.chargeType(11.6), ChargeType.dc);
      expect(ChargeEstimator.chargeType(null), ChargeType.unknown);
    });

    test('yalnızca son 30 dk penceresi: eski yavaş dönem etkilemez', () {
      // İlk 60 dk 3 kW, son 30 dk 11 kW (60. dakikadaki örnek geçiş noktası).
      final slow = linearCharge(kw: 3, count: 13, stepMin: 5, e0: 20);
      final e60 = 20 + 3.0;
      final fast = linearCharge(
        kw: 11,
        count: 7,
        stepMin: 5,
        e0: e60,
        startMin: 60,
      );
      final all = [...slow, ...fast.skip(1)];
      expect(ChargeEstimator.powerKw(all), closeTo(11, 0.1));
    });

    test('tek örnek → null (ölçülüyor)', () {
      expect(ChargeEstimator.powerKw([sample(0, soc: 40, kwh: 32)]), isNull);
      expect(ChargeEstimator.powerKw(const []), isNull);
    });

    test('aralık 3 dk altındaysa → null', () {
      final s = [sample(0, soc: 40, kwh: 32.0), sample(2, soc: 41, kwh: 32.8)];
      expect(ChargeEstimator.powerKw(s), isNull);
    });

    test('Δenerji 0.2 kWh altındaysa → null (kapasite yoksa)', () {
      final s = [
        sample(0, soc: 40, kwh: 32.00),
        sample(10, soc: 40, kwh: 32.15),
      ];
      expect(ChargeEstimator.powerKw(s), isNull);
    });

    test('negatif eğim reddedilir (enerji düşüyor)', () {
      final s = [
        sample(0, soc: 40, kwh: 32.0),
        sample(5, soc: 39, kwh: 31.2),
        sample(10, soc: 38, kwh: 30.4),
      ];
      expect(ChargeEstimator.powerKw(s), isNull);
      expect(ChargeEstimator.powerKw(s, capacityKwh: 80), isNull);
    });

    test('aykırı (veri sıçraması) eğim reddedilir', () {
      // 5 dakikada +60 kWh = 720 kW.
      final s = [sample(0, soc: 10, kwh: 8.0), sample(5, soc: 85, kwh: 68.0)];
      expect(ChargeEstimator.powerKw(s), isNull);
    });

    test('enerji yoksa yüzde × kapasite ile aynı hesap (Δ% ≥ 1)', () {
      // Her 5 dk'da +%1 → 12 %/sa × 80 kWh = 9.6 kW.
      final s = [for (var i = 0; i < 5; i++) sample(i * 5, soc: 40 + i)];
      expect(ChargeEstimator.powerKw(s), isNull, reason: 'kapasite yok');
      expect(ChargeEstimator.powerKw(s, capacityKwh: 80), closeTo(9.6, 0.01));
    });

    test('yüzde yolu: Δ% < 1 ise null', () {
      final s = [sample(0, soc: 40), sample(10, soc: 40)];
      expect(ChargeEstimator.powerKw(s, capacityKwh: 80), isNull);
    });

    test('kısa kesinti (şarj-dışı) örnekleri pencereye DAHİL: efektif güç', () {
      // Gerçek örüntü: araya STANDBY/ERROR girse de enerji–zaman eğimi ≈ 8,3 kW.
      final p = ChargeEstimator.powerKw(realInterrupted());
      expect(p, closeTo(8.3, 1.0));
      expect(ChargeEstimator.chargeType(p), ChargeType.ac);
    });

    test('enerji yolu aykırıysa yüzde yoluna düşer', () {
      // Enerji sıçraması (aykırı) ama yüzde tutarlı: 12 %/sa × 80 = 9.6 kW.
      final s = [
        sample(0, soc: 40, kwh: 10),
        sample(5, soc: 41, kwh: 80),
        sample(10, soc: 42, kwh: 150),
        sample(15, soc: 43, kwh: 220),
        sample(20, soc: 44, kwh: 290),
      ];
      expect(ChargeEstimator.powerKw(s, capacityKwh: 80), closeTo(9.6, 0.01));
    });
  });

  group('menzil hızı', () {
    test('doğrusal menzil eğimi (km/sa)', () {
      // 11 kW / 80 kWh = 13.75 %/sa × 2.4 km/% = 33 km/sa.
      final r = ChargeEstimator.rangeRateKmPerHour(linearCharge(kw: 11));
      expect(r, closeTo(33, 0.7));
    });

    test('menzil yok / kısa aralık / negatif → null', () {
      expect(
        ChargeEstimator.rangeRateKmPerHour(linearCharge(withRange: false)),
        isNull,
      );
      expect(
        ChargeEstimator.rangeRateKmPerHour([
          sample(0, km: 100),
          sample(1, km: 102),
        ]),
        isNull,
      );
      expect(
        ChargeEstimator.rangeRateKmPerHour([
          sample(0, km: 100),
          sample(10, km: 95),
        ]),
        isNull,
      );
    });
  });

  group('ETA', () {
    final now = DateTime(2026, 12, 21, 15, 0);

    test('AC: doğrusal; kalan enerji / güç', () {
      final eta = ChargeEstimator.eta(
        soc: 48,
        energyKwh: 38.4,
        capacityKwh: 80,
        powerKw: 11,
        targetPercent: 100,
        now: now,
      )!;
      // (80 − 38.4) / 11 = 3.7818 sa ≈ 3 sa 47 dk
      expect(eta.remaining.inMinutes, inInclusiveRange(226, 228));
      expect(eta.finishAt, now.add(eta.remaining));
      expect(eta.to80, isNull);
    });

    test('AC: hedef %80 daha erken biter', () {
      final eta100 = ChargeEstimator.eta(
        soc: 48,
        energyKwh: 38.4,
        capacityKwh: 80,
        powerKw: 11,
        targetPercent: 100,
        now: now,
      )!;
      final eta80 = ChargeEstimator.eta(
        soc: 48,
        energyKwh: 38.4,
        capacityKwh: 80,
        powerKw: 11,
        targetPercent: 80,
        now: now,
      )!;
      expect(eta80.remaining, lessThan(eta100.remaining));
      // (64 − 38.4) / 11 = 2.327 sa ≈ 2 sa 20 dk
      expect(eta80.remaining.inMinutes, inInclusiveRange(139, 141));
    });

    test('DC: %80 üstü güç ×0.35 (taper)', () {
      final eta = ChargeEstimator.eta(
        soc: 50,
        energyKwh: 40,
        capacityKwh: 80,
        powerKw: 100,
        targetPercent: 100,
        now: now,
      )!;
      // %50→%80: 24 kWh / 100 = 14.4 dk; %80→%100: 16 kWh / 35 = 27.43 sa-dk=27.4 dk... 0.457 sa
      expect(eta.to80!.inSeconds, closeTo(14.4 * 60, 2));
      expect(eta.remaining.inSeconds, closeTo((0.24 + 16 / 35) * 3600, 3));
    });

    test('DC: hedef %80 ise taper yok, to80 = kalan', () {
      final eta = ChargeEstimator.eta(
        soc: 50,
        energyKwh: 40,
        capacityKwh: 80,
        powerKw: 100,
        targetPercent: 80,
        now: now,
      )!;
      expect(eta.remaining.inSeconds, closeTo(14.4 * 60, 2));
      expect(eta.to80, eta.remaining);
    });

    test('DC: ölçüm zaten %80 üstündeyse güç olduğu gibi', () {
      final eta = ChargeEstimator.eta(
        soc: 85,
        energyKwh: 68,
        capacityKwh: 80,
        powerKw: 60,
        targetPercent: 100,
        now: now,
      )!;
      // 12 kWh / 60 kW = 12 dk (taper uygulanmaz)
      expect(eta.remaining.inMinutes, 12);
      expect(eta.to80, isNull);
    });

    test('güç null → ETA null; kapasite/yüzde yoksa null', () {
      expect(
        ChargeEstimator.eta(
          soc: 48,
          energyKwh: 38,
          capacityKwh: 80,
          powerKw: null,
          targetPercent: 100,
          now: now,
        ),
        isNull,
      );
      expect(
        ChargeEstimator.eta(
          soc: 48,
          energyKwh: null,
          capacityKwh: null,
          powerKw: 11,
          targetPercent: 100,
          now: now,
        ),
        isNull,
      );
      expect(
        ChargeEstimator.eta(
          soc: null,
          energyKwh: null,
          capacityKwh: 80,
          powerKw: 11,
          targetPercent: 100,
          now: now,
        ),
        isNull,
      );
    });

    test('hedefe ulaşıldıysa kalan süre sıfır', () {
      final eta = ChargeEstimator.eta(
        soc: 82,
        energyKwh: 65.6,
        capacityKwh: 80,
        powerKw: 11,
        targetPercent: 80,
        now: now,
      )!;
      expect(eta.remaining, Duration.zero);
      expect(eta.finishAt, now);
    });
  });

  group('oturum toplamları ve maliyet', () {
    test('eklenen kWh / km / % / süre', () {
      final run = linearCharge(kw: 11, count: 16); // 45 dk
      final t = ChargeEstimator.totals(run);
      expect(t.addedKwh, closeTo(8.25, 0.02));
      expect(t.addedKm, isNotNull);
      expect(t.addedKm!, closeTo(8.25 / 80 * 100 * 2.4, 1.0));
      expect(t.addedPercent, 10);
      expect(t.elapsed, const Duration(minutes: 45));
      expect(t.cost, isNull, reason: 'fiyat girilmedi');
    });

    test('fiyat girildiyse maliyet = kWh × fiyat', () {
      final run = linearCharge(kw: 11, count: 16);
      final t = ChargeEstimator.totals(run, pricePerKwh: 4.5);
      expect(t.cost, closeTo(t.addedKwh! * 4.5, 1e-9));
      expect(t.cost, closeTo(37.1, 0.2));
    });

    test('enerji yoksa % × kapasite ile eklenen kWh', () {
      final run = [sample(0, soc: 40), sample(30, soc: 50)];
      final t = ChargeEstimator.totals(run, capacityKwh: 80);
      expect(t.addedKwh, closeTo(8, 1e-9));
    });

    test('negatif fark null olur; tek örnek boş', () {
      final t = ChargeEstimator.totals([
        sample(0, soc: 50, kwh: 40),
        sample(10, soc: 49, kwh: 39),
      ]);
      expect(t.addedKwh, isNull);
      expect(t.addedPercent, isNull);
      expect(ChargeEstimator.totals([sample(0, soc: 50)]).elapsed, isNull);
    });
  });

  group('oturum özeti', () {
    test('summarize: başlangıç/bitiş, ortalama kW, tür', () {
      final run = ChargeRun(linearCharge(kw: 11, count: 16), startKnown: true);
      final s = ChargeEstimator.summarize(run)!;
      expect(s.startAt, t0);
      expect(s.endAt, t0.add(const Duration(minutes: 45)));
      expect(s.startSoc, 38);
      expect(s.endSoc, 48);
      expect(s.addedKwh, closeTo(8.25, 0.02));
      expect(s.avgKw, closeTo(11, 0.1));
      expect(s.type, ChargeType.ac);
      expect(s.startKnown, isTrue);
    });

    test('2 örnekten azsa null', () {
      expect(
        ChargeEstimator.summarize(
          ChargeRun([sample(0, soc: 40)], startKnown: true),
        ),
        isNull,
      );
    });
  });

  group('analyze + chargePhaseOf', () {
    VehicleSummary summary({
      String? raw,
      bool charging = false,
      int soc = 48,
      double? energy = 38.4,
      String? model = 'MODELX',
    }) => VehicleSummary(
      vehicleKey: 'k',
      name: 'Test',
      model: model,
      batteryPercent: soc,
      batteryEnergyKwh: energy,
      range: const UnitValue(value: 115, unit: 'km', raw: 115),
      chargeModeRaw: raw,
      isCharging: charging,
      lastSyncAt: t0.add(const Duration(minutes: 45)).toIso8601String(),
    );

    test('chargePhaseOf', () {
      expect(
        chargePhaseOf(summary(raw: 'CHRGMODE_CHARGE', charging: true)),
        ChargePhase.charging,
      );
      expect(
        chargePhaseOf(summary(raw: 'CHRGMODE_PRECHARGE', charging: true)),
        ChargePhase.charging,
      );
      expect(
        chargePhaseOf(summary(raw: 'CHRGMODE_READY2CHARGE')),
        ChargePhase.ready,
      );
      expect(chargePhaseOf(summary(raw: 'chrgmode_init')), ChargePhase.ready);
      expect(chargePhaseOf(summary(raw: 'CHRGMODE_ERROR')), ChargePhase.error);
      expect(chargePhaseOf(summary(raw: 'CHRGMODE_STANDBY')), ChargePhase.none);
      expect(chargePhaseOf(summary()), ChargePhase.none);
    });

    test('şarjda: güç, tür, ETA ve toplamlar çıkar', () {
      final snap = ChargeEstimator.analyze(
        summary: summary(raw: 'CHRGMODE_CHARGE', charging: true),
        samples: linearCharge(kw: 11),
        now: t0.add(const Duration(minutes: 46)),
      );
      expect(snap.isCharging, isTrue);
      expect(snap.measuring, isFalse);
      expect(snap.powerKw, closeTo(11, 0.05));
      expect(snap.type, ChargeType.ac);
      expect(snap.rangeRateKmPerHour, isNotNull);
      expect(snap.eta, isNotNull);
      expect(snap.totals.addedKwh, closeTo(8.25, 0.02));
      expect(snap.capacityKwh, closeTo(80, 0.8));
      expect(snap.run.samples, hasLength(16));
    });

    test('şarjda ama veri yok → ölçülüyor', () {
      final snap = ChargeEstimator.analyze(
        summary: summary(raw: 'CHRGMODE_CHARGE', charging: true),
        samples: [sample(0, soc: 48, kwh: 38.4)],
        now: t0,
      );
      expect(snap.measuring, isTrue);
      expect(snap.powerKw, isNull);
      expect(snap.eta, isNull);
      expect(snap.type, ChargeType.unknown);
    });

    test('süren oturumda son örnek READY2CHARGE olsa da şarj sürüyor sayılır', () {
      // linearCharge 45. dk'da biter; özet de 45. dk (READY2CHARGE, şarj yok).
      final snap = ChargeEstimator.analyze(
        summary: summary(raw: 'CHRGMODE_READY2CHARGE'),
        samples: linearCharge(),
        now: t0.add(const Duration(minutes: 46)),
      );
      expect(snap.phase, ChargePhase.charging);
      expect(snap.powerKw, closeTo(11, 0.2));
      expect(snap.eta, isNotNull);
    });

    test('oturum yokken (20 dk geçti) READY2CHARGE → ready, güç/ETA yok', () {
      final snap = ChargeEstimator.analyze(
        summary: summary(raw: 'CHRGMODE_READY2CHARGE'),
        samples: [sample(0, soc: 40, charging: false)],
        now: t0,
      );
      expect(snap.phase, ChargePhase.ready);
      expect(snap.powerKw, isNull);
      expect(snap.eta, isNull);
      expect(snap.run.isEmpty, isTrue);
    });

    test('oturum 20 dk sonra biter: son örnek STANDBY → none', () {
      // Son şarj 45. dk; özet 70. dk (25 dk sonra) STANDBY.
      final snap = ChargeEstimator.analyze(
        summary: VehicleSummary(
          vehicleKey: 'k',
          name: 'n',
          chargeModeRaw: 'CHRGMODE_STANDBY',
          batteryPercent: 48,
          lastSyncAt: t0.add(const Duration(minutes: 70)).toIso8601String(),
        ),
        samples: linearCharge(),
        now: t0.add(const Duration(minutes: 71)),
      );
      expect(snap.phase, ChargePhase.none);
      expect(snap.run.isEmpty, isTrue);
    });
  });
}
