// ChargingPrefs (hedef %, elektrik fiyatı) + salt okunur güvenlik taraması.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/charging/charge_format.dart';
import 'package:opento66/src/charging/charge_session_store.dart';
import 'package:opento66/src/charging/charging_prefs.dart';

void main() {
  group('ChargingPrefs', () {
    test('varsayılan: hedef %100, fiyat yok', () {
      final n = ChargingPrefsNotifier(null);
      expect(n.state.targetPercent, 100);
      expect(n.state.pricePerKwh, isNull);
    });

    test('hedef yalnızca 80/90/100; kalıcı', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final n = ChargingPrefsNotifier(prefs);
      await n.setTarget(80);
      expect(n.state.targetPercent, 80);
      await n.setTarget(55); // geçersiz → yok sayılır
      expect(n.state.targetPercent, 80);
      expect(ChargingPrefsNotifier(prefs).state.targetPercent, 80);
    });

    test('fiyat kaydedilir, geçersiz/0 temizler', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final n = ChargingPrefsNotifier(prefs);
      await n.setPrice(4.5);
      expect(n.state.pricePerKwh, 4.5);
      expect(ChargingPrefsNotifier(prefs).state.pricePerKwh, 4.5);
      await n.setTarget(90);
      expect(n.state.pricePerKwh, 4.5, reason: 'hedef değişimi fiyatı silmez');
      await n.setPrice(0);
      expect(n.state.pricePerKwh, isNull);
      expect(ChargingPrefsNotifier(prefs).state.pricePerKwh, isNull);
      await n.setPrice(double.nan);
      expect(n.state.pricePerKwh, isNull);
    });

    test('parsePrice: virgül/nokta, geçersiz → null', () {
      expect(parsePrice('4,50'), 4.5);
      expect(parsePrice(' 4.5 '), 4.5);
      expect(parsePrice(''), isNull);
      expect(parsePrice('abc'), isNull);
      expect(parsePrice('-3'), isNull);
      expect(parsePrice('0'), isNull);
      expect(parsePrice('5000'), isNull);
    });
  });

  group('biçimleme', () {
    test('süre / kW / kWh / km', () {
      expect(fmtDuration(const Duration(hours: 3, minutes: 40)), '3 sa 40 dk');
      expect(fmtDuration(const Duration(hours: 2)), '2 sa');
      expect(fmtDuration(const Duration(minutes: 46)), '46 dk');
      expect(fmtDuration(const Duration(seconds: 20)), '1 dk');
      expect(fmtDuration(Duration.zero), '0 dk');
      expect(fmtDuration(null), '—');
      expect(fmtKw(11.24), '11,2 kW');
      expect(fmtKwh(8.4, signed: true), '+8,4 kWh');
      expect(fmtKmDelta(26.6), '+27 km');
      expect(fmtClock(DateTime(2026, 1, 1, 9, 5)), '09:05');
    });

    test('gün + saat', () {
      final now = DateTime(2026, 12, 21, 20);
      expect(
        fmtDayTime(DateTime(2026, 12, 21, 18, 40), now: now),
        'bugün 18:40',
      );
      expect(fmtDayTime(DateTime(2026, 12, 20, 18, 40), now: now), 'dün 18:40');
      expect(
        fmtDayTime(DateTime(2026, 12, 14, 7, 5), now: now),
        '14 Ara 07:05',
      );
    });
  });

  group('SALT OKUNUR: şarj kodunda komut/POST/ağ yazma yok', () {
    final files = <File>[
      ...Directory('lib/src/charging')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')),
      File('lib/src/ui/charging_screen.dart'),
      File('lib/src/ui/charging_card.dart'),
      File('lib/src/ui/charging_refresh_host.dart'),
      File('lib/src/widgets/charge_ring.dart'),
      File('lib/src/widgets/charge_chart.dart'),
    ];

    test('dosyalar bulundu', () {
      expect(files.length, greaterThanOrEqualTo(10));
      for (final f in files) {
        expect(f.existsSync(), isTrue, reason: f.path);
      }
    });

    test('POST/PUT/komut/BLE/bayrak/ağ istemcisi referansı yok', () {
      final banned = RegExp(
        r'postJson|\.post\(|\.put\(|\.patch\(|\.delete\(|api_client|'
        r'package:http|ble_transport|smart_access|feature_flags|'
        r'sendCommand|ConfirmCommand|\bprint\(|debugPrint|\blog\(|developer\.log',
      );
      for (final f in files) {
        final text = f.readAsStringSync();
        expect(
          banned.hasMatch(text),
          isFalse,
          reason: '${f.path}: ${banned.firstMatch(text)?.group(0)}',
        );
      }
    });

    test('ekran metinlerinde Stop/Durdur/Başlat yok', () {
      final ui = files.where((f) => f.path.contains('ui'));
      final banned = RegExp('Stop|Durdur|durdur|Başlat\\b');
      for (final f in ui) {
        final text = f.readAsStringSync();
        // Yorum satırları hariç tut.
        final code = text
            .split('\n')
            .where((l) => !l.trimLeft().startsWith('//'))
            .join('\n');
        expect(banned.hasMatch(code), isFalse, reason: f.path);
      }
    });

    test('saklama anahtarları hassas alan adı içermez', () {
      for (final k in [
        ChargePrefKeys.samples,
        ChargePrefKeys.sessions,
        ChargePrefKeys.targetPercent,
        ChargePrefKeys.pricePerKwh,
      ]) {
        expect(k, startsWith('charging.'));
        expect(k, isNot(matches(RegExp('vin|plate|token|location'))));
      }
    });
  });
}
