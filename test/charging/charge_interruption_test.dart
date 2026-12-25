// Şarj kesintileri: gerçek araç örüntüsü (kesintisiz şarj ederken kısa
// STANDBY/ERROR bildirimi). Tek oturum, kesinti kaydı, efektif güç, ERROR
// kuralı ve eski parça oturumların birleştirilmesi. Tüm veri sentetiktir.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/charging/charge_estimator.dart';
import 'package:opento66/src/charging/charge_models.dart';
import 'package:opento66/src/charging/charge_session_store.dart';
import 'package:opento66/src/cloud/models.dart';

import 'support/charge_fixtures.dart';

VehicleSummary _summaryAt(
  double minute, {
  required String raw,
  bool charging = false,
  int soc = 54,
  double energy = 41.92,
}) => VehicleSummary(
  vehicleKey: 'k',
  name: 'Test',
  model: 'MODELX',
  batteryPercent: soc,
  batteryEnergyKwh: double.parse(energy.toStringAsFixed(1)),
  batteryEnergyKwhRaw: energy,
  chargeModeRaw: raw,
  isCharging: charging,
  lastSyncAt: t0
      .add(Duration(seconds: (minute * 60).round()))
      .toIso8601String(),
);

void main() {
  group('gerçek dizi: tek oturum, tek kesinti', () {
    test('oturum bölünmez; kesinti sırasında da oturum SÜRER', () {
      final store = ChargeSessionStore();
      for (final s in realInterrupted()) {
        store.add(s);
      }
      expect(store.sessions, isEmpty, reason: 'oturum henüz bitmedi');
      final run = store.currentRun;
      expect(run.samples, hasLength(realInterrupted().length));
      expect(run.startKnown, isFalse, reason: 'ilk örnek zaten şarjdaydı');
      expect(ChargeRun.clusters(store.samples), hasLength(1));
    });

    test('20 dk sonra biter: TEK oturum, ~4,5 kWh, ~8 kW, 1 kesinti', () {
      final store = ChargeSessionStore();
      for (final s in realInterrupted()) {
        store.add(s);
      }
      // Son şarj örneği 32,5. dk; 53. dk'da hâlâ şarj yok → oturum biter.
      store.add(sample(53, soc: 54, kwh: 41.92, charging: false));

      expect(store.sessions, hasLength(1), reason: '0 kWh parça oturum yok');
      final e = store.sessions.single;
      expect(e.startAt, t0);
      expect(
        e.endAt,
        t0.add(const Duration(seconds: 1950)),
        reason: 'bitiş = son şarj örneği',
      );
      expect(e.addedKwh, closeTo(4.48, 0.03));
      expect(e.avgKw, closeTo(8.3, 1.0));
      expect(e.type, ChargeType.ac);
      expect(e.interruptions, hasLength(1));
      final i = e.interruptions.single;
      expect(i.start, t0.add(const Duration(minutes: 18)));
      expect(i.end, t0.add(const Duration(minutes: 22)));
      expect(i.durationMin, inInclusiveRange(3, 4));
      expect(i.mode, 'ERROR', reason: 'en kötü mod: ERROR > STANDBY');
      expect(i.label, 'Hata');
      expect(e.interruptedFor, const Duration(minutes: 4));
    });

    test('kesinti kaydı kalıcıdır (yeniden açılışta aynı)', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final a = ChargeSessionStore(prefs: prefs);
      for (final s in realInterrupted()) {
        a.add(s);
      }
      a.add(sample(53, soc: 54, kwh: 41.92, charging: false));
      await pumpEventQueue();

      final b = ChargeSessionStore(prefs: prefs);
      expect(b.sessions, hasLength(1));
      final i = b.sessions.single.interruptions.single;
      expect(i.mode, 'ERROR');
      expect(i.start, t0.add(const Duration(minutes: 18)));
      expect(i.durationMin, inInclusiveRange(3, 4));
      // Kayıtlı JSON'da yalnızca zaman + mod var.
      final raw = prefs.getString(ChargePrefKeys.sessions)!;
      expect(raw, contains('"i":[{'));
      expect(raw.toLowerCase(), isNot(contains('vin')));
    });

    test('analyze: kesinti anında da "Şarj oluyor", efektif güç ≈ 8 kW', () {
      final all = realInterrupted();
      for (final (idx, mode) in [
        (7, 'CHRGMODE_STANDBY'), // 19,5. dk
        (8, 'CHRGMODE_ERROR'), // 21. dk
      ]) {
        final upTo = all.sublist(0, idx); // özet kendi örneğini ekler
        final at = all[idx];
        final snap = ChargeEstimator.analyze(
          summary: _summaryAt(
            at.at.difference(t0).inSeconds / 60,
            raw: mode,
            soc: at.soc!,
            energy: at.energyKwh!,
          ),
          samples: upTo,
          now: at.at,
        );
        expect(snap.phase, ChargePhase.charging, reason: mode);
        expect(snap.powerKw, closeTo(8.3, 1.0), reason: mode);
        expect(snap.type, ChargeType.ac);
        expect(snap.eta, isNotNull);
        expect(snap.interruptions, hasLength(1), reason: 'süren kesinti');
        expect(snap.interruptions.single.mode, idx == 7 ? 'STANDBY' : 'ERROR');
      }
    });

    test('analyze: oturum sonunda güç/ETA var, kesinti 1', () {
      final all = realInterrupted();
      final snap = ChargeEstimator.analyze(
        summary: _summaryAt(
          32.5,
          raw: 'CHRGMODE_CHARGE',
          charging: true,
          soc: 54,
          energy: 41.92,
        ),
        samples: all,
        now: t0.add(const Duration(minutes: 33)),
      );
      expect(snap.phase, ChargePhase.charging);
      expect(snap.powerKw, closeTo(8.3, 1.0));
      expect(snap.interruptions, hasLength(1));
      expect(snap.interruptions.single.durationMin, inInclusiveRange(3, 4));
      expect(snap.totals.addedKwh, closeTo(4.48, 0.03));
    });

    test('ham enerji: örnek yuvarlanmamış değeri kullanır', () {
      final s = ChargeSample.fromSummary(
        _summaryAt(1, raw: 'CHRGMODE_CHARGE', charging: true, energy: 37.44),
      );
      expect(s.energyKwh, 37.44, reason: '1 ondalığa yuvarlanmış 37,4 değil');
      expect(s.toJson()['e'], 37.44);
      // JSON'da en çok 2 ondalık.
      final long = ChargeSample(at: t0, energyKwh: 37.4412345, charging: true);
      expect(long.toJson()['e'], 37.44);
    });

    test('yuvarlak (0,1) enerji tekrarına rağmen güç ölçülür', () {
      // 0,1 kWh'e yuvarlanmış örnekler: 37,4 37,4 37,5 ... eğim yine ~8 kW.
      final rounded = [
        for (final s in realInterrupted())
          ChargeSample(
            at: s.at,
            soc: s.soc,
            energyKwh: double.parse(s.energyKwh!.toStringAsFixed(1)),
            charging: s.charging,
            chargeModeRaw: s.chargeModeRaw,
          ),
      ];
      expect(ChargeEstimator.powerKw(rounded), closeTo(8.3, 1.2));
    });
  });

  group('kesinti çıkarımı', () {
    test('mod önceliği: ERROR > STANDBY (sıradan bağımsız)', () {
      List<ChargeInterruption> run(List<String> modes) =>
          ChargeEstimator.interruptions([
            sample(0, charging: true),
            for (var i = 0; i < modes.length; i++)
              sample(1 + i, charging: false, mode: modes[i]),
            sample(10, charging: true),
          ]);
      expect(run(['CHRGMODE_STANDBY', 'CHRGMODE_ERROR']).single.mode, 'ERROR');
      expect(run(['CHRGMODE_ERROR', 'CHRGMODE_STANDBY']).single.mode, 'ERROR');
      expect(run(['CHRGMODE_STANDBY']).single.mode, 'STANDBY');
      expect(run(['CHRGMODE_STANDBY']).single.label, 'Beklemede');
      expect(
        run(['CHRGMODE_READY2CHARGE', 'CHRGMODE_STANDBY']).single.mode,
        'STANDBY',
      );
      expect(run(['CHRGMODE_INIT']).single.mode, 'INIT');
    });

    test('birden çok kesinti ayrı sayılır; kesintisiz oturumda boş', () {
      final list = ChargeEstimator.interruptions([
        sample(0, charging: true),
        sample(2, charging: false, mode: 'CHRGMODE_STANDBY'),
        sample(4, charging: true),
        sample(6, charging: true),
        sample(8, charging: false, mode: 'CHRGMODE_ERROR'),
        sample(11, charging: true),
      ]);
      expect(list.map((i) => i.mode), ['STANDBY', 'ERROR']);
      expect(list.map((i) => i.durationMin), [4, 5]);
      expect(
        ChargeEstimator.interruptions([
          sample(0, charging: true),
          sample(3, charging: true),
        ]),
        isEmpty,
      );
    });

    test('sonda süren kesinti yalnızca includeOngoing ile eklenir', () {
      final run = [
        sample(0, charging: true),
        sample(5, charging: false, mode: 'CHRGMODE_STANDBY'),
      ];
      expect(ChargeEstimator.interruptions(run), hasLength(1));
      expect(
        ChargeEstimator.interruptions(run).single.end,
        t0.add(const Duration(minutes: 5)),
      );
      expect(
        ChargeEstimator.interruptions(run, includeOngoing: false),
        isEmpty,
      );
    });
  });

  group('Şarj hatası kuralı', () {
    VehicleSummary err(double minute) =>
        _summaryAt(minute, raw: 'CHRGMODE_ERROR', soc: 54, energy: 41.9);

    List<ChargeSample> chargeUntil10() =>
        linearCharge(kw: 8, count: 4, stepMin: 3, e0: 40); // 0..9. dk

    test('aktif oturumda ERROR ≥ 10 dk bile olsa "Şarj oluyor" kalır', () {
      // Son şarj 9. dk; ERROR 12, 18 → 18. dk'da hâlâ 20 dk dolmadı.
      final snap = ChargeEstimator.analyze(
        summary: err(18),
        samples: [
          ...chargeUntil10(),
          sample(12, charging: false, mode: 'CHRGMODE_ERROR'),
        ],
        now: t0.add(const Duration(minutes: 19)),
      );
      expect(snap.phase, ChargePhase.charging);
    });

    test('oturum bittikten sonra ERROR ≥ 10 dk sürdüyse → error', () {
      final snap = ChargeEstimator.analyze(
        summary: err(41), // son şarj 9. dk → 32 dk geçti, oturum bitti
        samples: [
          ...chargeUntil10(),
          sample(29, charging: false, mode: 'CHRGMODE_ERROR'),
          sample(35, charging: false, mode: 'CHRGMODE_ERROR'),
        ],
        now: t0.add(const Duration(minutes: 42)),
      );
      expect(snap.phase, ChargePhase.error);
      expect(snap.run.isEmpty, isTrue);
    });

    test(
      'oturum bittikten sonra ERROR < 10 dk (tek örnek dahil) → error DEĞİL',
      () {
        final short = ChargeEstimator.analyze(
          summary: err(35),
          samples: [
            ...chargeUntil10(),
            sample(31, charging: false, mode: 'CHRGMODE_ERROR'),
          ],
          now: t0.add(const Duration(minutes: 36)),
        );
        expect(short.phase, ChargePhase.none);
        final single = ChargeEstimator.analyze(
          summary: err(35),
          samples: const [],
          now: t0.add(const Duration(minutes: 36)),
        );
        expect(single.phase, ChargePhase.none);
      },
    );

    test('ERROR, STANDBY ile kesilirse "kesintisiz ERROR" sayılmaz', () {
      expect(
        ChargeEstimator.errorLasted([
          sample(0, charging: false, mode: 'CHRGMODE_ERROR'),
          sample(8, charging: false, mode: 'CHRGMODE_STANDBY'),
          sample(14, charging: false, mode: 'CHRGMODE_ERROR'),
          sample(20, charging: false, mode: 'CHRGMODE_ERROR'),
        ]),
        const Duration(minutes: 6),
      );
      expect(
        ChargeEstimator.errorLasted([
          sample(0, charging: false, mode: 'CHRGMODE_ERROR'),
          sample(5, charging: false, mode: 'CHRGMODE_STANDBY'),
        ]),
        Duration.zero,
      );
    });

    test('son mod STANDBY ve oturum bitti → none (error/paused yok)', () {
      final snap = ChargeEstimator.analyze(
        summary: _summaryAt(60, raw: 'CHRGMODE_STANDBY'),
        samples: chargeUntil10(),
        now: t0.add(const Duration(minutes: 61)),
      );
      expect(snap.phase, ChargePhase.none);
    });
  });

  group('eski parça oturumların birleştirilmesi (yükleme)', () {
    ChargeSession frag(
      double startMin,
      double endMin, {
      double? kwh,
      int ss = 50,
      int es = 50,
    }) => ChargeSession(
      startAt: t0.add(Duration(seconds: (startMin * 60).round())),
      endAt: t0.add(Duration(seconds: (endMin * 60).round())),
      startSoc: ss,
      endSoc: es,
      addedKwh: kwh,
      startKnown: false,
    );

    Future<SharedPreferences> prefsWith({
      List<ChargeSample> samples = const [],
      required List<ChargeSession> sessions,
    }) async {
      SharedPreferences.setMockInitialValues({
        if (samples.isNotEmpty)
          ChargePrefKeys.samples: jsonEncode([
            for (final s in samples) s.toJson(),
          ]),
        ChargePrefKeys.sessions: jsonEncode([
          for (final s in sessions) s.toJson(),
        ]),
      });
      return SharedPreferences.getInstance();
    }

    test('örnekler varsa: 0 kWh parçalar atılıp oturum örneklerden yeniden kurulur', () async {
      final prefs = await prefsWith(
        samples: [
          ...realInterrupted(),
          sample(60, soc: 54, kwh: 41.92, charging: false),
        ],
        sessions: [
          frag(0, 18, kwh: 0),
          frag(22, 32.5, kwh: 0),
          frag(5, 6, kwh: 0),
        ],
      );
      final store = ChargeSessionStore(prefs: prefs);
      expect(store.sessions, hasLength(1));
      final e = store.sessions.single;
      expect(e.addedKwh, closeTo(4.48, 0.03));
      expect(e.interruptions, hasLength(1));
      expect(e.interruptions.single.durationMin, inInclusiveRange(3, 4));
    });

    test(
      'örnek kalmadıysa: ≤ 20 dk aralıklı parçalar birleşir, 0 kWh/0 dk elenir',
      () async {
        final prefs = await prefsWith(
          sessions: [
            frag(0, 10, kwh: 1.0, ss: 40, es: 42),
            frag(14, 25, kwh: 0.5, ss: 42, es: 43), // 4 dk ara → aynı oturum
            frag(300, 310, kwh: 0), // 0 kWh → elenir
            frag(500, 500, kwh: 0.3), // 0 dk → elenir
          ],
        );
        final store = ChargeSessionStore(prefs: prefs);
        expect(store.sessions, hasLength(1));
        final e = store.sessions.single;
        expect(e.startAt, t0);
        expect(e.endAt, t0.add(const Duration(minutes: 25)));
        expect(e.startSoc, 40);
        expect(e.endSoc, 43);
        expect(e.addedKwh, closeTo(1.5, 1e-9));
        expect(e.interruptions, hasLength(1));
        expect(e.interruptions.single.durationMin, 4);
        for (final s in store.sessions) {
          expect(s.addedKwh, greaterThan(0));
          expect(s.duration, greaterThan(Duration.zero));
        }
      },
    );

    test('geçerli kayıtlı oturum (bitişi örneklerle uyumlu) korunur', () async {
      final good = ChargeEstimator.summarize(
        ChargeRun(realInterrupted(), startKnown: false),
      )!;
      final prefs = await prefsWith(
        samples: [
          ...realInterrupted(),
          sample(60, soc: 54, kwh: 41.92, charging: false),
        ],
        sessions: [good],
      );
      final store = ChargeSessionStore(prefs: prefs);
      expect(store.sessions, hasLength(1));
      expect(store.sessions.single.addedKwh, good.addedKwh);
    });
  });

  group('uzun oturum seyreltme', () {
    test('450 dk şarj: 400 örnek, tek küme, başlangıç dayanağı korunur', () {
      final store = ChargeSessionStore();
      store.add(sample(0, soc: 10, charging: false));
      for (var i = 1; i <= 450; i++) {
        // Her 15. dk'da kısa STANDBY kesintisi (NORMAL).
        store.add(sample(i, soc: 10 + i ~/ 10, charging: i % 15 != 0));
      }
      expect(store.samples, hasLength(ChargeSessionStore.maxSamples));
      expect(
        ChargeRun.clusters(store.samples),
        hasLength(1),
        reason: 'seyreltme oturumu 20 dk kuralıyla bölmemeli',
      );
      expect(store.currentRun.startKnown, isTrue);
      expect(store.samples.first.at, t0);
    });
  });
}
