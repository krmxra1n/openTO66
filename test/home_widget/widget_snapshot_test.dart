// Widget verisi: biçimleme, tazelik ve hassas veri YOKLUĞU.

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/home_widget/widget_snapshot.dart';
import 'package:opento66/src/ui/appearance/car_catalog.dart';

final _now = DateTime(2026, 12, 21, 12, 0);

WidgetSnapshot _charging({int? target = 100, DateTime? dataAt}) =>
    WidgetSnapshot.build(
      model: CarModel.suv,
      color: CarModel.suv.defaultColor,
      now: _now,
      soc: 54,
      rangeKm: 130.6,
      charging: true,
      powerKw: 8.3,
      finishAt: _now.add(const Duration(hours: 3, minutes: 10)),
      targetPercent: target,
      dataAt: dataAt,
    );

void main() {
  test('şarjda: ETA, kalan süre, güç ve km yuvarlama', () {
    final s = _charging();
    final m = s.toStorage(now: _now);
    expect(m[WidgetKeys.soc], 54);
    expect(m[WidgetKeys.rangeKm], 131);
    expect(m[WidgetKeys.charging], isTrue);
    expect(m[WidgetKeys.power], '8,3 kW');
    expect(m[WidgetKeys.eta], '~15:10');
    expect(m[WidgetKeys.remaining], "%100'e 3 sa 10 dk");
    expect(m[WidgetKeys.model], 'SUV');
    expect(m[WidgetKeys.colorId], 'gri');
    expect(s.carId, 'suv_gri');
  });

  test('hedef %90 → yönelme eki "a"', () {
    expect(_charging(target: 90).remainingText, "%90'a 3 sa 10 dk");
    expect(_charging(target: 80).remainingText, "%80'e 3 sa 10 dk");
  });

  test('şarjda değilse güç/ETA/kalan yazılmaz', () {
    final s = WidgetSnapshot.build(
      model: CarModel.sedan,
      color: CarModel.sedan.resolveColor('mavi'),
      now: _now,
      soc: 70,
      rangeKm: 200,
      powerKw: 5,
      finishAt: _now.add(const Duration(hours: 1)),
      targetPercent: 100,
    );
    final m = s.toStorage(now: _now);
    expect(m[WidgetKeys.charging], isFalse);
    expect(m[WidgetKeys.power], isNull);
    expect(m[WidgetKeys.eta], isNull);
    expect(m[WidgetKeys.remaining], isNull);
    expect(m[WidgetKeys.colorId], 'mavi');
  });

  test('değer sınırları: soc 0-100, negatif/NaN menzil yok', () {
    final a = WidgetSnapshot.build(
      model: CarModel.suv,
      color: CarModel.suv.defaultColor,
      now: _now,
      soc: 140,
      rangeKm: -3,
    );
    expect(a.soc, 100);
    expect(a.rangeKm, isNull);
    final b = WidgetSnapshot.build(
      model: CarModel.suv,
      color: CarModel.suv.defaultColor,
      now: _now,
      rangeKm: double.nan,
    );
    expect(b.rangeKm, isNull);
    expect(b.soc, isNull);
  });

  test('tazelik: 2 saatten eski → stale; tam 2 saat değil', () {
    final fresh = _charging(dataAt: _now.subtract(const Duration(hours: 2)));
    expect(fresh.isStale(_now), isFalse);
    final stale = _charging(
      dataAt: _now.subtract(const Duration(hours: 2, minutes: 1)),
    );
    expect(stale.isStale(_now), isTrue);
    expect(stale.isStale(_now.subtract(const Duration(minutes: 30))), isFalse);
  });

  test('"Son veri" metni: bugün saat, dün/tarih biçimi', () {
    expect(fmtUpdatedText(DateTime(2026, 12, 21, 11, 46), now: _now), '11:46');
    expect(
      fmtUpdatedText(DateTime(2026, 12, 20, 18, 40), now: _now),
      'dün 18:40',
    );
    expect(
      fmtUpdatedText(DateTime(2026, 12, 14, 18, 40), now: _now),
      '14 Ara 18:40',
    );
  });

  test(
    'saklanan değerler yalnızca int/String/bool/null ve bilinen anahtarlar',
    () {
      final m = _charging().toStorage(now: _now);
      for (final e in m.entries) {
        expect(WidgetKeys.data.contains(e.key), isTrue, reason: e.key);
        expect(
          e.value == null ||
              e.value is int ||
              e.value is String ||
              e.value is bool,
          isTrue,
          reason: '${e.key}: ${e.value.runtimeType}',
        );
      }
    },
  );

  test(
    'hassas veri YOK: anahtarlar ve değerler VIN/plaka/konum/token içermez',
    () {
      final m = _charging().toStorage(now: _now);
      final text = '${m.keys.join(' ')} ${m.values.join(' ')}'.toLowerCase();
      for (final bad in [
        'vin',
        'plate',
        'plaka',
        'token',
        'lat',
        'lon',
        'location',
        'konum',
        'secret',
      ]) {
        expect(text.contains(bad), isFalse, reason: bad);
      }
      // Hepsi tw_ önekli.
      for (final k in m.keys) {
        expect(k.startsWith(WidgetKeys.prefix), isTrue, reason: k);
      }
    },
  );
}
