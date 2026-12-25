// CarStatus (15 bayt) testleri — SENTETİK veri.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/ble_errors.dart';
import 'package:opento66/src/ble/car_status.dart';

import 'support/protocol_vectors.dart';

void main() {
  group('CarStatus.fromBytes', () {
    test('15 bayt ham saklanır; her alan sıradaki bayttır (en-iyi-yorum)', () {
      final s = CarStatus.fromBytes(sequentialStatus()); // 1..15
      expect(s.raw, sequentialStatus());
      expect(s.canStart, 1);
      expect(s.isInRange, 2);
      expect(s.vehLockState, 3);
      expect(s.ajarDriver, 4);
      expect(s.ajarCoDriver, 5);
      expect(s.ajarRearLeft, 6);
      expect(s.ajarRearRight, 7);
      expect(s.ajarTrunkLid, 8);
      expect(s.windowFrontLeft, 9);
      expect(s.windowFrontRight, 10);
      expect(s.windowRearLeft, 11);
      expect(s.windowRearRight, 12);
      expect(s.canETGOpen, 13);
      expect(s.canWindowOpenClose, 14);
      expect(s.vehStat, 15);
    });

    test('fields haritası 15 alanı sırasıyla verir', () {
      final s = CarStatus.fromBytes(sequentialStatus());
      expect(s.fields.keys.toList(), <String>[
        'canStart',
        'isInRange',
        'vehLockState',
        'ajarDriver',
        'ajarCoDriver',
        'ajarRearLeft',
        'ajarRearRight',
        'ajarTrunkLid',
        'windowFrontLeft',
        'windowFrontRight',
        'windowRearLeft',
        'windowRearRight',
        'canETGOpen',
        'canWindowOpenClose',
        'vehStat',
      ]);
      expect(s.fields.values.toList(), List<int>.generate(15, (i) => i + 1));
    });

    test('girdi kopyalanır (sonradan değişiklik etkilemez)', () {
      final input = sequentialStatus();
      final s = CarStatus.fromBytes(input);
      input[0] = 0xEE;
      expect(s.canStart, 1);
    });

    test('0x00 ve 0xFF sınır baytları', () {
      final zeros = CarStatus.fromBytes(Uint8List(15));
      expect(zeros.fields.values.every((v) => v == 0), isTrue);
      final ff = CarStatus.fromBytes(
        Uint8List.fromList(List<int>.filled(15, 0xFF)),
      );
      expect(ff.fields.values.every((v) => v == 0xFF), isTrue);
    });

    test('14 veya 16 bayt hata', () {
      expect(
        () => CarStatus.fromBytes(Uint8List(14)),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => CarStatus.fromBytes(Uint8List(16)),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => CarStatus.fromBytes(Uint8List(0)),
        throwsA(isA<BleMessageException>()),
      );
    });
  });

  group('eşitlik ve gizlilik', () {
    test('aynı baytlar eşit, farklı bayt farklı', () {
      final a = CarStatus.fromBytes(sequentialStatus());
      final b = CarStatus.fromBytes(sequentialStatus());
      final other = sequentialStatus()..[14] = 0;
      final c = CarStatus.fromBytes(other);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == c, isFalse);
    });

    test('toString ham baytları AÇMAZ', () {
      final s = CarStatus.fromBytes(
        Uint8List.fromList(List<int>.generate(15, (i) => 0xA0 + i)),
      );
      expect(s.toString(), 'CarStatus(len=15)');
      expect(s.toString().toLowerCase(), isNot(contains('a0')));
    });
  });
}
