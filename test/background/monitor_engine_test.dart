// Olay motoru testleri: her olay için tetik / tekrar önleme / ilk çalışma /
// sessiz saat; gerçek şarj dizisi fixture'ı (kesintiler bildirim üretmez).

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/background/monitor_engine.dart';
import 'package:opento66/src/charging/charge_models.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/notifications/notification_prefs.dart';

import '../charging/support/charge_fixtures.dart';

/// Motoru adım adım süren küçük simülatör: her adım bir telemetri örneğidir.
class Sim {
  Sim({this.target = 100});

  int target;
  MonitorState state = const MonitorState();
  final List<ChargeSample> samples = [];
  List<VehicleEvent> last = const [];

  List<VehicleEventType> get types => [for (final e in last) e.type];

  /// [min] dakikada yeni örnek; [charging] true ise CHRGMODE_CHARGE.
  List<VehicleEventType> step(
    num min, {
    int? soc = 50,
    bool charging = false,
    String? mode,
    int? lv,
    int? ota,
    DateTime? now,
    double? kwh,
  }) {
    final m = mode ?? (charging ? 'CHRGMODE_CHARGE' : 'CHRGMODE_STANDBY');
    final at = t0.add(Duration(seconds: (min * 60).round()));
    final summary = VehicleSummary(
      vehicleKey: 'abc123',
      name: 'Test',
      batteryPercent: soc,
      batteryEnergyKwhRaw: kwh ?? (soc == null ? null : soc * 0.8),
      lowVoltagePercent: lv,
      chargeModeRaw: m,
      isCharging: m == 'CHRGMODE_CHARGE' || m == 'CHRGMODE_PRECHARGE',
      lastSyncAt: at.toIso8601String(),
    );
    final out = MonitorEngine.evaluate(
      state,
      MonitorInput(
        summary: summary,
        samples: List.of(samples),
        now: now ?? at,
        targetPercent: target,
        otaCount: ota,
      ),
    );
    state = out.state;
    last = out.events;
    samples.add(ChargeSample.fromSummary(summary, fallbackNow: at));
    return types;
  }
}

void main() {
  group('ilk çalıştırma', () {
    test('geçmiş durumdan olay üretmez (temel durum alınır)', () {
      final s = Sim();
      // Şarjda %90, 12V düşük, OTA bekliyor: hepsi "zaten biliniyor".
      expect(s.step(0, soc: 90, charging: true, lv: 40, ota: 2), isEmpty);
      expect(s.state.initialized, isTrue);
      // Aynı durum sürerken de tekrar bildirilmez.
      expect(s.step(3, soc: 91, charging: true, lv: 40, ota: 2), isEmpty);
    });

    test('ilk çalışmada düşük HV batarya da sessiz temel olur', () {
      final s = Sim();
      expect(s.step(0, soc: 10), isEmpty);
      expect(s.step(30, soc: 10), isEmpty); // 12 saat dolmadan yine yok
    });
  });

  group('şarj oturumu', () {
    test('chargeStarted bir kez; sonraki turlarda tekrar yok', () {
      final s = Sim()..step(-5, soc: 40);
      expect(s.step(0, soc: 41, charging: true), [
        VehicleEventType.chargeStarted,
      ]);
      expect(s.last.single.soc, 41);
      expect(s.step(3, soc: 42, charging: true), isEmpty);
      expect(s.step(6, soc: 43, charging: true), isEmpty);
    });

    test('chargeTargetReached: hedef %80, oturum başına bir kez', () {
      final s = Sim(target: 80)..step(-5, soc: 40);
      s.step(0, soc: 70, charging: true);
      expect(s.step(3, soc: 79, charging: true), isEmpty);
      expect(s.step(6, soc: 80, charging: true), [
        VehicleEventType.chargeTargetReached,
      ]);
      expect(s.step(9, soc: 82, charging: true), isEmpty);
    });

    test('hedef %100 iken chargeTargetReached üretilmez', () {
      final s = Sim(target: 100)..step(-5, soc: 40);
      s.step(0, soc: 90, charging: true);
      expect(s.step(3, soc: 100, charging: true), isEmpty);
    });

    test('chargeCompleted: oturum 20 dk sonra biter; yüzde ve kWh ile', () {
      final s = Sim()..step(-5, soc: 40);
      s.step(0, soc: 41, charging: true, kwh: 30);
      for (var m = 3; m <= 60; m += 3) {
        s.step(m, soc: 41 + m ~/ 1, charging: true, kwh: 30 + m * 0.6);
      }
      // Son şarj örneği 60. dk'da %100'e dayanır.
      s.step(60.5, soc: 100, charging: true, kwh: 68.3);
      // 70. dk: hâlâ 20 dk dolmadı → oturum sürüyor, olay yok.
      expect(s.step(70, soc: 100, mode: 'CHRGMODE_STANDBY'), isEmpty);
      // 85. dk: 20 dk geçti → bitti.
      expect(s.step(85, soc: 100, mode: 'CHRGMODE_STANDBY'), [
        VehicleEventType.chargeCompleted,
      ]);
      final e = s.last.single;
      expect(e.soc, 100);
      expect(e.addedKwh, greaterThan(30));
      // Tekrar önleme.
      expect(s.step(100, soc: 100, mode: 'CHRGMODE_STANDBY'), isEmpty);
      expect(s.state.sessionId, isNull);
    });

    test('chargeStoppedEarly: hedefe ulaşmadan hatasız bitti', () {
      final s = Sim()..step(-5, soc: 40);
      for (var m = 0; m <= 15; m += 3) {
        s.step(m, soc: 50 + m ~/ 3, charging: true);
      }
      expect(s.step(25, soc: 55, mode: 'CHRGMODE_STANDBY'), isEmpty);
      expect(s.step(40, soc: 55, mode: 'CHRGMODE_STANDBY'), [
        VehicleEventType.chargeStoppedEarly,
      ]);
      expect(s.last.single.soc, 55);
      expect(s.step(60, soc: 55, mode: 'CHRGMODE_STANDBY'), isEmpty);
    });

    test('hedef %80 iken %82 ile biten oturum "erken durdu" sayılmaz', () {
      final s = Sim(target: 80)..step(-5, soc: 40);
      s.step(0, soc: 70, charging: true);
      s.step(3, soc: 82, charging: true); // hedef bildirildi
      s.step(30, soc: 82, mode: 'CHRGMODE_STANDBY');
      expect(s.types, isEmpty);
      expect(s.state.sessionId, isNull);
    });

    test(
      'hata ile biten oturumda stoppedEarly yok; ERROR ≥ 10 dk → chargeError',
      () {
        final s = Sim()..step(-5, soc: 40);
        s.step(0, soc: 57, charging: true);
        s.step(3, soc: 57, charging: true);
        // Kesinti ERROR'a döner ve sürer.
        expect(s.step(6, soc: 57, mode: 'CHRGMODE_ERROR'), isEmpty);
        expect(s.step(20, soc: 57, mode: 'CHRGMODE_ERROR'), isEmpty);
        // 25. dk: oturum bitti (20 dk) ve ERROR 19 dk sürdü → yalnızca chargeError.
        expect(s.step(25, soc: 57, mode: 'CHRGMODE_ERROR'), [
          VehicleEventType.chargeError,
        ]);
        expect(s.last.single.soc, 57);
        // Aynı hata dönemi bir daha bildirilmez.
        expect(s.step(40, soc: 57, mode: 'CHRGMODE_ERROR'), isEmpty);
      },
    );

    test('oturum yokken ERROR 10 dk dolmadan bildirilmez', () {
      final s = Sim()..step(0, soc: 60, mode: 'CHRGMODE_STANDBY');
      expect(s.step(5, soc: 60, mode: 'CHRGMODE_ERROR'), isEmpty);
      expect(s.step(12, soc: 60, mode: 'CHRGMODE_ERROR'), isEmpty);
      expect(s.step(16, soc: 60, mode: 'CHRGMODE_ERROR'), [
        VehicleEventType.chargeError,
      ]);
    });

    test('GERÇEK kesintili dizi: yalnızca başlangıç; kesinti olay üretmez', () {
      final s = Sim(target: 100);
      s.step(-10, soc: 40);
      final all = <VehicleEventType>[];
      for (final x in realInterrupted()) {
        // Fixture'daki örnekleri adım olarak oynat.
        final min = x.at.difference(t0).inSeconds / 60;
        all.addAll(
          s.step(
            min,
            soc: x.soc,
            mode: x.chargeModeRaw,
            charging: x.charging,
            kwh: x.energyKwh,
          ),
        );
      }
      expect(all, [VehicleEventType.chargeStarted]);
      expect(s.state.sessionId, isNotNull);
    });

    test('chargeInterruptions: ≥3 kesintide oturum başına bir kez', () {
      final s = Sim()..step(-5, soc: 50);
      var m = 0.0;
      s.step(m, soc: 50, charging: true);
      final got = <VehicleEventType>[];
      for (var i = 0; i < 4; i++) {
        m += 2;
        got.addAll(s.step(m, soc: 50, mode: 'CHRGMODE_STANDBY'));
        m += 2;
        got.addAll(s.step(m, soc: 51, charging: true));
      }
      expect(got, [VehicleEventType.chargeInterruptions]);
      expect(s.state.interruptionsFor, isNotNull);
    });

    test('iki turda tüm oturum kaçırıldıysa yalnızca bitiş olayı', () {
      final s = Sim()..step(-5, soc: 40);
      // Başka yoldan (ör. arka plan olmadan) örnekler depoya yazıldı.
      for (var m = 5; m <= 30; m += 5) {
        s.samples.add(sample(m, soc: 50 + m ~/ 5, charging: true));
      }
      expect(s.step(90, soc: 56, mode: 'CHRGMODE_STANDBY'), [
        VehicleEventType.chargeStoppedEarly,
      ]);
    });
  });

  group('fiş takılı, şarj yok', () {
    test('READY2CHARGE ≥ 10 dk → bir kez', () {
      final s = Sim()..step(0, soc: 50);
      expect(s.step(2, mode: 'CHRGMODE_READY2CHARGE'), isEmpty);
      expect(s.step(8, mode: 'CHRGMODE_READY2CHARGE'), isEmpty);
      expect(s.step(13, mode: 'CHRGMODE_READY2CHARGE'), [
        VehicleEventType.pluggedNotCharging,
      ]);
      expect(s.step(30, mode: 'CHRGMODE_READY2CHARGE'), isEmpty);
    });

    test('şarj başlarsa uyarı çıkmaz', () {
      final s = Sim()..step(0, soc: 50);
      s.step(2, mode: 'CHRGMODE_READY2CHARGE');
      expect(s.step(6, charging: true), [VehicleEventType.chargeStarted]);
    });
  });

  group('aküler ve OTA', () {
    test('12V ≤ %60: 24 saatte en fazla bir kez', () {
      final s = Sim()..step(0, soc: 50, lv: 90);
      expect(s.step(10, lv: 58), [VehicleEventType.lowBattery12v]);
      expect(s.last.single.percent12v, 58);
      expect(s.step(60, lv: 57), isEmpty);
      expect(s.step(60 * 23, lv: 50), isEmpty);
      expect(s.step(60 * 25, lv: 50), [VehicleEventType.lowBattery12v]);
    });

    test('12V yüksekse olay yok', () {
      final s = Sim()..step(0, soc: 50, lv: 90);
      expect(s.step(10, lv: 61), isEmpty);
    });

    test('HV ≤ %15 şarj dışında: 12 saatte en fazla bir kez', () {
      final s = Sim()..step(0, soc: 50);
      expect(s.step(10, soc: 14), [VehicleEventType.lowHvBattery]);
      expect(s.last.single.soc, 14);
      expect(s.step(100, soc: 13), isEmpty);
      expect(s.step(60 * 13, soc: 12), [VehicleEventType.lowHvBattery]);
    });

    test('şarjdayken düşük HV bildirilmez', () {
      final s = Sim()..step(0, soc: 50);
      expect(s.step(10, soc: 10, charging: true), [
        VehicleEventType.chargeStarted,
      ]);
    });

    test('OTA yalnızca 0 → >0 geçişinde', () {
      final s = Sim()..step(0, ota: 0);
      expect(s.step(5, ota: 0), isEmpty);
      expect(s.step(10, ota: 1), [VehicleEventType.otaAvailable]);
      expect(s.step(15, ota: 1), isEmpty);
      expect(s.step(20, ota: 3), isEmpty);
      expect(s.step(25), isEmpty); // alınamadı: durum korunur
      expect(s.state.otaCount, 3);
    });

    test('ilk çalışmada bekleyen OTA bildirilmez', () {
      final s = Sim();
      expect(s.step(0, ota: 2), isEmpty);
      expect(s.step(5, ota: 2), isEmpty);
    });
  });

  group('oturum yenilenmeli', () {
    test('tek seferlik; başarılı turdan sonra yeniden', () {
      var st = MonitorEngine.evaluate(
        const MonitorState(),
        MonitorInput(
          summary: const VehicleSummary(vehicleKey: 'k', name: 'T'),
          samples: const [],
          now: t0,
        ),
      ).state;
      var out = MonitorEngine.sessionExpired(st);
      expect(out.events.single.type, VehicleEventType.sessionExpired);
      st = out.state;
      expect(MonitorEngine.sessionExpired(st).events, isEmpty);
      st = MonitorEngine.clearNeedsLogin(st);
      expect(MonitorEngine.sessionExpired(st).events, hasLength(1));
    });
  });

  group('kalıcılık ve sessiz saatler', () {
    test('MonitorState JSON gidiş-dönüş; bozuk girdi temiz durum', () {
      const s = MonitorState(
        initialized: true,
        watermarkMs: 5,
        sessionId: 7,
        startedFor: 7,
        otaCount: 2,
        needsLogin: true,
        lastRunResult: 'ok',
      );
      final r = MonitorState.fromJson(s.toJson());
      expect(r.sessionId, 7);
      expect(r.needsLogin, isTrue);
      expect(r.otaCount, 2);
      expect(r.lastRunResult, 'ok');
      expect(MonitorState.fromJson('bozuk').initialized, isFalse);
    });

    test('QuietHours: gece aşan aralık; yalnızca alwaysLoud sesli', () {
      const q = QuietHours(enabled: true);
      expect(q.isQuietAt(DateTime(2026, 1, 1, 23, 30)), isTrue);
      expect(q.isQuietAt(DateTime(2026, 1, 1, 6, 59)), isTrue);
      expect(q.isQuietAt(DateTime(2026, 1, 1, 7, 0)), isFalse);
      expect(q.isQuietAt(DateTime(2026, 1, 1, 12)), isFalse);
      final night = DateTime(2026, 1, 1, 2);
      expect(q.silentFor(VehicleEventType.chargeCompleted, night), isTrue);
      expect(q.silentFor(VehicleEventType.chargeError, night), isFalse);
      expect(q.silentFor(VehicleEventType.sessionExpired, night), isFalse);
      expect(
        const QuietHours().silentFor(VehicleEventType.chargeStarted, night),
        isFalse,
      );
    });

    test('varsayılanlar: yalnızca chargeInterruptions kapalı', () {
      final off = [
        for (final t in VehicleEventType.values)
          if (!t.defaultEnabled) t,
      ];
      expect(off, [VehicleEventType.chargeInterruptions]);
      expect(VehicleEventType.sessionExpired.canDisable, isFalse);
      const p = NotificationPrefs();
      expect(p.enabled, isFalse); // izinsiz ilk açılış: ana anahtar kapalı
      expect(p.isOn(VehicleEventType.sessionExpired), isTrue);
    });
  });
}
