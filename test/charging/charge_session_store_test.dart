// ChargeSessionStore: ekleme, yinelenen zaman damgası, oturum başlangıç/bitiş,
// budama (48 saat / 400 örnek) ve shared_preferences ile kalıcılık.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/charging/charge_models.dart';
import 'package:opento66/src/charging/charge_session_store.dart';
import 'package:opento66/src/cloud/models.dart';

import 'support/charge_fixtures.dart';

void main() {
  group('ekleme / yinelenen zaman damgası', () {
    test('aynı zaman damgası ikinci kez eklenmez', () {
      final store = ChargeSessionStore();
      expect(store.add(sample(0, soc: 40, kwh: 32)), isTrue);
      expect(store.add(sample(0, soc: 41, kwh: 33)), isFalse);
      expect(store.samples, hasLength(1));
      expect(store.samples.single.soc, 40);
    });

    test('daha eski zaman damgası reddedilir', () {
      final store = ChargeSessionStore();
      store.add(sample(10, soc: 40));
      expect(store.add(sample(5, soc: 39)), isFalse);
      expect(store.samples, hasLength(1));
    });

    test('ekleme dinleyicilere bildirir; yinelenen bildirmez', () {
      final store = ChargeSessionStore();
      var n = 0;
      store.addListener(() => n++);
      store.add(sample(0, soc: 40));
      store.add(sample(0, soc: 40));
      store.add(sample(1, soc: 41));
      expect(n, 2);
    });
  });

  group('oturum başlangıcı', () {
    test('şarj-dışı → şarj geçişi: yeni oturum, başlangıç bilinir', () {
      final store = ChargeSessionStore();
      store.add(sample(0, soc: 40, charging: false));
      store.add(sample(2, soc: 40, charging: true));
      store.add(sample(5, soc: 41, charging: true));
      final run = store.currentRun;
      expect(run.samples, hasLength(2));
      expect(run.startKnown, isTrue);
    });

    test(
      'uygulama şarjdayken ilk açıldı: ilk örnek başlangıç, startKnown=false',
      () {
        final store = ChargeSessionStore();
        store.add(sample(0, soc: 40, charging: true));
        store.add(sample(3, soc: 40, charging: true));
        final run = store.currentRun;
        expect(run.samples, hasLength(2));
        expect(run.startKnown, isFalse);
      },
    );

    test('önceki şarj-dışı örnek çok eskiyse başlangıç bilinmez sayılır', () {
      final store = ChargeSessionStore();
      store.add(sample(0, soc: 40, charging: false));
      store.add(sample(31, soc: 40, charging: true)); // > 30 dk sonra
      expect(store.currentRun.startKnown, isFalse);
    });

    test('kısa kesintide (≤ 20 dk) oturum SÜRER; kesinti örneği dahil', () {
      final store = ChargeSessionStore();
      store.add(sample(0, soc: 40, charging: true));
      store.add(sample(3, soc: 41, charging: false));
      expect(store.currentRun.samples, hasLength(2));
      store.add(sample(10, soc: 41, charging: true));
      expect(store.currentRun.samples, hasLength(3));
      expect(store.sessions, isEmpty);
    });

    test('son şarj örneğinden 20 dk sonra şarj yoksa oturum biter', () {
      final store = ChargeSessionStore();
      store.add(sample(0, soc: 40, charging: true));
      store.add(sample(21, soc: 41, charging: false));
      expect(store.currentRun.isEmpty, isTrue);
    });
  });

  group('oturum bitişi', () {
    test('şarj → şarj-dışı: özet saklanır', () {
      final store = ChargeSessionStore();
      store.add(sample(0, soc: 38, kwh: 30.4, km: 91, charging: false));
      for (final s in linearCharge(kw: 11, count: 10, startMin: 3)) {
        store.add(s);
      }
      expect(store.sessions, isEmpty, reason: 'henüz bitmedi');
      // Kısa kesinti (10 dk): oturum henüz bitmedi.
      store.add(sample(40, soc: 45, kwh: 36, km: 108, charging: false));
      expect(store.sessions, isEmpty);
      expect(store.currentRun.isEmpty, isFalse);
      // Son şarj örneğinden (30. dk) 20 dk'dan fazla sonra: oturum biter.
      store.add(sample(55, soc: 45, kwh: 36, km: 108, charging: false));

      expect(store.sessions, hasLength(1));
      final e = store.sessions.single;
      expect(e.startAt, t0.add(const Duration(minutes: 3)));
      expect(e.endAt, t0.add(const Duration(minutes: 30)));
      expect(e.startSoc, isNotNull);
      expect(e.endSoc, greaterThan(e.startSoc!));
      expect(e.addedKwh, closeTo(11 * 27 / 60, 0.05));
      expect(e.avgKw, closeTo(11, 0.2));
      expect(e.type, ChargeType.ac);
      expect(e.startKnown, isTrue);
      expect(store.currentRun.isEmpty, isTrue);
    });

    test('tek şarj örneği olan oturum saklanmaz', () {
      final store = ChargeSessionStore();
      store.add(sample(0, soc: 40, charging: false));
      store.add(sample(2, soc: 40, charging: true));
      store.add(sample(30, soc: 40, charging: false));
      expect(store.sessions, isEmpty);
    });

    test(
      'sonradan başlayan oturum başlangıcı bilinmiyor olarak işaretlenir',
      () {
        final store = ChargeSessionStore();
        for (final s in linearCharge(kw: 11, count: 6)) {
          store.add(s);
        }
        store.add(sample(40, soc: 45, charging: false));
        expect(store.sessions.single.startKnown, isFalse);
      },
    );

    test('en fazla 20 oturum tutulur; en yeni başta', () {
      final store = ChargeSessionStore();
      var m = 0;
      for (var i = 0; i < 25; i++) {
        store.add(sample(m, soc: 40, kwh: 32, charging: true));
        m += 10;
        store.add(sample(m, soc: 42, kwh: 33.6, charging: true));
        m += 10;
        store.add(sample(m, soc: 42, kwh: 33.6, charging: false));
        m += 30; // 20 dk'dan uzun ara → sonraki şarj yeni oturum
      }
      expect(store.sessions, hasLength(ChargeSessionStore.maxSessions));
      expect(
        store.sessions.first.startAt.isAfter(store.sessions.last.startAt),
        isTrue,
      );
    });
  });

  group('budama', () {
    test('48 saatten eski örnekler (en yeniye göre) atılır', () {
      final store = ChargeSessionStore();
      store.add(sample(0, soc: 40, charging: false));
      store.add(sample(60 * 24, soc: 41, charging: false)); // +1 gün
      store.add(sample(60 * 49, soc: 42, charging: false)); // +49 sa
      // 0. dakikadaki örnek 49 saat eski → atılır; +1 gün (25 sa eski) kalır.
      expect(store.samples.map((s) => s.soc), [41, 42]);
    });

    test('en çok 400 örnek; en eskiler atılır', () {
      final store = ChargeSessionStore();
      for (var i = 0; i < 450; i++) {
        store.add(sample(i, soc: i % 100, charging: false));
      }
      expect(store.samples, hasLength(ChargeSessionStore.maxSamples));
      expect(store.samples.last.at, t0.add(const Duration(minutes: 449)));
      expect(store.samples.first.at, t0.add(const Duration(minutes: 50)));
    });

    test('uzun şarj oturumunun başlangıç dayanağı 400 sınırında korunur', () {
      final store = ChargeSessionStore();
      store.add(sample(0, soc: 10, charging: false));
      for (var i = 1; i <= 450; i++) {
        store.add(sample(i, soc: 10 + i ~/ 10, charging: true));
      }
      expect(store.samples, hasLength(ChargeSessionStore.maxSamples));
      expect(store.samples.first.at, t0, reason: 'önceki şarj-dışı örnek');
      expect(store.samples[1].at, t0.add(const Duration(minutes: 1)));
      expect(store.currentRun.startKnown, isTrue);
      expect(store.samples.last.at, t0.add(const Duration(minutes: 450)));
    });
  });

  group('kalıcılık (shared_preferences)', () {
    test('örnekler ve oturumlar yeniden açılışta geri gelir', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final a = ChargeSessionStore(prefs: prefs);
      a.add(sample(0, soc: 38, kwh: 30.4, km: 91.2, charging: false));
      for (final s in linearCharge(kw: 11, count: 6, startMin: 3)) {
        a.add(s);
      }
      a.add(sample(40, soc: 45, kwh: 36, km: 108, charging: false));
      await pumpEventQueue();

      final b = ChargeSessionStore(prefs: prefs);
      expect(b.samples, hasLength(a.samples.length));
      expect(b.samples.first.at, a.samples.first.at);
      expect(b.samples.last.soc, a.samples.last.soc);
      expect(b.samples[1].energyKwh, a.samples[1].energyKwh);
      expect(b.samples[1].rangeKm, a.samples[1].rangeKm);
      expect(b.samples[1].charging, isTrue);
      expect(b.samples[1].chargeModeRaw, 'CHRGMODE_CHARGE');
      expect(b.sessions, hasLength(1));
      expect(b.sessions.single.startSoc, a.sessions.single.startSoc);
      expect(b.sessions.single.addedKwh, a.sessions.single.addedKwh);
      expect(b.sessions.single.type, a.sessions.single.type);
    });

    test('önceden kayıtlı veri (mock başlangıç değeri) okunur', () async {
      SharedPreferences.setMockInitialValues({
        ChargePrefKeys.samples: jsonEncode([
          sample(0, soc: 40, kwh: 32).toJson(),
          sample(3, soc: 41, kwh: 32.8).toJson(),
        ]),
      });
      final prefs = await SharedPreferences.getInstance();
      final store = ChargeSessionStore(prefs: prefs);
      expect(store.samples, hasLength(2));
      expect(store.currentRun.samples, hasLength(2));
    });

    test('bozuk kayıt: boş başlar, hata fırlatmaz', () async {
      SharedPreferences.setMockInitialValues({
        ChargePrefKeys.samples: '{bozuk json',
        ChargePrefKeys.sessions: 'xx',
      });
      final prefs = await SharedPreferences.getInstance();
      final store = ChargeSessionStore(prefs: prefs);
      expect(store.samples, isEmpty);
      expect(store.sessions, isEmpty);
      // Bozuk girdiler tek tek atlanır.
      SharedPreferences.setMockInitialValues({
        ChargePrefKeys.samples: jsonEncode([
          {'t': 'yanlış'},
          5,
          sample(0, soc: 40).toJson(),
        ]),
      });
      final p2 = await SharedPreferences.getInstance();
      expect(ChargeSessionStore(prefs: p2).samples, hasLength(1));
    });

    test(
      'saklanan JSON\'da VIN / plaka / araç anahtarı / konum / token YOK',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final store = ChargeSessionStore(prefs: prefs);

        const vin = 'TESTVIN0000000001';
        final summary = VehicleSummary(
          vehicleKey: vehicleKeyFor(vin),
          name: 'Test SUV',
          plate: '34TEST123',
          model: 'MODELX',
          batteryPercent: 48,
          batteryEnergyKwh: 38.4,
          range: const UnitValue(value: 115, unit: 'km', raw: 115),
          isCharging: true,
          locationAvailable: true,
          chargeModeRaw: 'CHRGMODE_CHARGE',
          lastSyncAt: t0.toIso8601String(),
        );
        store.add(ChargeSample.fromSummary(summary));
        store.add(
          ChargeSample.fromSummary(
            VehicleSummary(
              vehicleKey: vehicleKeyFor(vin),
              name: 'Test SUV',
              plate: '34TEST123',
              batteryPercent: 49,
              batteryEnergyKwh: 39,
              isCharging: false,
              lastSyncAt: t0.add(const Duration(minutes: 5)).toIso8601String(),
            ),
          ),
        );
        await pumpEventQueue();

        final stored = [for (final k in prefs.getKeys()) '$k=${prefs.get(k)}']
            .join('\n')
            .toLowerCase();
        expect(stored, isNot(contains(vin.toLowerCase())));
        expect(stored, isNot(contains('34test123')));
        expect(stored, isNot(contains(vehicleKeyFor(vin))));
        for (final bad in [
          'vin',
          'plate',
          'plaka',
          'token',
          'lat',
          'lon',
          'location',
        ]) {
          expect(stored, isNot(contains(bad)), reason: bad);
        }
      },
    );
  });

  group('ChargeSample.fromSummary', () {
    test('zaman damgası: lastSyncAt → fetchedAt → fallbackNow', () {
      final a = ChargeSample.fromSummary(
        VehicleSummary(
          vehicleKey: 'k',
          name: 'n',
          lastSyncAt: '2026-12-21T11:00:00Z',
          fetchedAt: DateTime(2020),
        ),
      );
      expect(a.at.toUtc(), DateTime.utc(2026, 12, 21, 11));

      final b = ChargeSample.fromSummary(
        VehicleSummary(
          vehicleKey: 'k',
          name: 'n',
          fetchedAt: DateTime(2026, 1, 2),
        ),
      );
      expect(b.at, DateTime(2026, 1, 2));

      final c = ChargeSample.fromSummary(
        const VehicleSummary(vehicleKey: 'k', name: 'n'),
        fallbackNow: DateTime(2026, 5, 6),
      );
      expect(c.at, DateTime(2026, 5, 6));
    });

    test('alanlar özetten gelir', () {
      final s = ChargeSample.fromSummary(
        VehicleSummary(
          vehicleKey: 'k',
          name: 'n',
          batteryPercent: 48,
          batteryEnergyKwh: 38.4,
          range: const UnitValue(value: 71, unit: 'mi', raw: 115),
          isCharging: true,
          chargeModeRaw: 'CHRGMODE_PRECHARGE',
          lastSyncAt: t0.toIso8601String(),
        ),
      );
      expect(s.soc, 48);
      expect(s.energyKwh, 38.4);
      expect(s.rangeKm, 115, reason: 'ham km saklanır (birim tercihi değil)');
      expect(s.charging, isTrue);
      expect(s.chargeModeRaw, 'CHRGMODE_PRECHARGE');
    });
  });
}
