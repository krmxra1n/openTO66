// Bildirim metni, payload güvenliği ve canlı şarj metni.

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/background/monitor_engine.dart';
import 'package:opento66/src/notifications/notification_content.dart';

void main() {
  const events = [
    VehicleEvent(VehicleEventType.chargeStarted, soc: 42),
    VehicleEvent(VehicleEventType.pluggedNotCharging),
    VehicleEvent(VehicleEventType.chargeTargetReached, soc: 80),
    VehicleEvent(VehicleEventType.chargeCompleted, soc: 100, addedKwh: 38.2),
    VehicleEvent(VehicleEventType.chargeStoppedEarly, soc: 63),
    VehicleEvent(VehicleEventType.chargeError, soc: 57),
    VehicleEvent(VehicleEventType.chargeInterruptions, count: 3),
    VehicleEvent(VehicleEventType.lowBattery12v, percent12v: 58),
    VehicleEvent(VehicleEventType.lowHvBattery, soc: 14, rangeKm: 52),
    VehicleEvent(VehicleEventType.otaAvailable),
    VehicleEvent(VehicleEventType.sessionExpired),
  ];

  test('spec §5 metinleri', () {
    String t(VehicleEvent e) => contentFor(e).title;
    expect(t(events[0]), 'Şarj başladı · %42');
    expect(t(events[1]), 'Fiş takılı ama şarj başlamadı');
    expect(t(events[2]), 'Hedefe ulaşıldı · %80');
    expect(t(events[3]), 'Şarj tamamlandı · %100 · +38,2 kWh');
    expect(t(events[4]), "Şarj durdu · %63'te");
    expect(t(events[5]), 'Şarj hatası · %57');
    expect(t(events[6]), 'Bu şarjda 3 kesinti oldu');
    expect(t(events[7]), '12V akü düşük · %58');
    expect(t(events[8]), 'Batarya düşük · %14 · 52 km');
    expect(t(events[9]), 'Yazılım güncellemesi var');
    expect(t(events[10]), 'Oturum yenilenmeli');
  });

  test('kanallar: hata/uyarılar yüksek öncelikli "Uyarılar"', () {
    expect(contentFor(events[5]).channel, NotifyChannel.alerts);
    expect(contentFor(events[7]).channel, NotifyChannel.alerts);
    expect(contentFor(events[10]).channel, NotifyChannel.alerts);
    expect(contentFor(events[0]).channel, NotifyChannel.charge);
  });

  test('bildirim kimlikleri benzersiz ve canlı bildirimle çakışmaz', () {
    final ids = {for (final e in events) contentFor(e).id};
    expect(ids.length, events.length);
    expect(ids.contains(kLiveNotificationId), isFalse);
  });

  test(
    'payload güvenli: yalnızca sabit anahtarlar; bozuk/sorgulu yok sayılır',
    () {
      for (final e in events) {
        expect(NotifyTarget.parse(contentFor(e).payload), isNotNull);
      }
      expect(NotifyTarget.parse('opento66:charging?vin=WXYZ'), isNull);
      expect(NotifyTarget.parse('/vehicle/charging'), isNull);
      expect(NotifyTarget.parse(null), isNull);
      expect(NotifyTarget.parse(''), isNull);
    },
  );

  test('TARAMA: hiçbir metin VIN/plaka/token/koordinat deseni içermez', () {
    final vin = RegExp(r'\b[A-HJ-NPR-Z0-9]{17}\b');
    final coord = RegExp(r'\d{1,3}\.\d{4,}');
    for (final e in events) {
      final c = contentFor(e);
      final text = '${c.title}|${c.body}|${c.payload}';
      expect(vin.hasMatch(text), isFalse, reason: text);
      expect(coord.hasMatch(text), isFalse, reason: text);
      expect(text.toLowerCase().contains('bearer'), isFalse);
      expect(text.toLowerCase().contains('plaka'), isFalse);
    }
  });

  test('canlı şarj metni', () {
    expect(
      liveChargeText(
        soc: 54,
        powerKw: 8.3,
        finishAt: DateTime(2026, 12, 21, 15, 5),
      ),
      "Şarj oluyor · %54 · 8,3 kW · ~15:05'te %100",
    );
    expect(liveChargeText(soc: 54), 'Şarj oluyor · %54');
  });

  test('sessiz teslim bayrağı taşınır', () {
    expect(contentFor(events[0], silent: true).silent, isTrue);
    expect(contentFor(events[0]).silent, isFalse);
  });
}
