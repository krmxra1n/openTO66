import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/climate_proto.dart';

Uint8List hex(String s) {
  final out = <int>[];
  for (var i = 0; i < s.length; i += 2) {
    out.add(int.parse(s.substring(i, i + 2), radix: 16));
  }
  return Uint8List.fromList(out);
}

String toHex(List<int> b) =>
    b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('encode', () {
    test('GetClimateControlRequest{vin=1}', () {
      expect(toHex(encodeGetClimateControlRequest('ABC')), '0a03414243');
    });

    test('HvacInfo activate=true, 24 °C', () {
      expect(
        toHex(encodeHvacInfo(activate: true, temperatureC: 24)),
        '08011205'
        '0d0000c041',
      );
    });

    test('HvacInfo activate=false alanı yazılmaz (proto3 varsayılan)', () {
      expect(
        toHex(encodeHvacInfo(activate: false, temperatureC: 24)),
        '12050d0000c041',
      );
    });

    test('ClimateControlCommandRequest{vin, HvacInfo}', () {
      expect(
        toHex(
          encodeClimateControlCommandRequest(
            vin: 'ABC',
            activate: true,
            temperatureC: 24,
          ),
        ),
        '0a03414243'
        '1209'
        '0801'
        '1205'
        '0d0000c041',
      );
      expect(
        toHex(
          encodeClimateControlCommandRequest(
            vin: 'ABC',
            activate: false,
            temperatureC: 24,
          ),
        ),
        '0a03414243'
        '1207'
        '1205'
        '0d0000c041',
      );
    });

    test('float32 küçük-endian: 21.5 → 0000ac41', () {
      expect(
        toHex(encodeHvacInfo(activate: false, temperatureC: 21.5)),
        '12050d0000ac41',
      );
    });

    test('uzun VIN için uzunluk varint', () {
      final vin = 'A' * 200; // 200 > 127 → 2 baytlık varint (c8 01)
      final bytes = encodeGetClimateControlRequest(vin);
      expect(bytes.sublist(0, 3), [0x0a, 0xc8, 0x01]);
      expect(bytes.length, 3 + 200);
    });
  });

  group('decode', () {
    test('status yanıtı 0a0712050d0000c041 → activate=false temp=24', () {
      final s = decodeClimateStatus(hex('0a0712050d0000c041'));
      expect(s.available, isTrue);
      expect(s.activate, isFalse);
      expect(s.temperatureC, 24.0);
    });

    test('activate=true ve 21.5', () {
      final s = decodeClimateStatus(
        hex(
          '0a0908011205'
          '0d0000ac41',
        ),
      );
      expect(s.activate, isTrue);
      expect(s.temperatureC, 21.5);
    });

    test('HvacInfo yok → available=false', () {
      final s = decodeClimateStatus(Uint8List(0));
      expect(s.available, isFalse);
      expect(s.reason, 'NO_HVAC_INFO');
      expect(s.activate, isNull);
      expect(s.temperatureC, isNull);
    });

    test('sıcaklık alanı yoksa temperatureC=null', () {
      final s = decodeClimateStatus(hex('0a020801'));
      expect(s.available, isTrue);
      expect(s.activate, isTrue);
      expect(s.temperatureC, isNull);
    });

    test('sonlu olmayan float → null', () {
      // 0x7fc00000 = NaN (LE: 0000c07f)
      final s = decodeClimateStatus(hex('0a0712050d0000c07f'));
      expect(s.temperatureC, isNull);
    });

    test('bilinmeyen alanlar atlanır', () {
      // field 3 varint=5 + normal yanıt
      final s = decodeClimateStatus(
        hex(
          '1805'
          '0a0712050d0000c041',
        ),
      );
      expect(s.temperatureC, 24.0);
    });

    test('kesik veri → ClimateProtoException', () {
      expect(
        () => decodeClimateStatus(hex('0a0712050d0000')),
        throwsA(isA<ClimateProtoException>()),
      );
      expect(
        () => decodeClimateStatus(hex('0a')),
        throwsA(isA<ClimateProtoException>()),
      );
    });

    test('desteklenmeyen wire type → ClimateProtoException', () {
      // tag 0x0b = field 1, wire type 3 (start group)
      expect(
        () => decodeClimateStatus(hex('0b')),
        throwsA(isA<ClimateProtoException>()),
      );
    });

    test('encode → decode gidiş-dönüş', () {
      final hvac = encodeHvacInfo(activate: true, temperatureC: 27.5);
      final wrapper = Uint8List.fromList([0x0a, hvac.length, ...hvac]);
      final s = decodeClimateStatus(wrapper);
      expect(s.activate, isTrue);
      expect(s.temperatureC, 27.5);
    });
  });

  group('gRPC çerçeve', () {
    test('grpcFrame: 1 bayt 0 + 4 bayt BE uzunluk + yük', () {
      expect(
        toHex(grpcFrame([1, 2, 3])),
        '00'
        '00000003'
        '010203',
      );
      expect(toHex(grpcFrame(const [])), '0000000000');
    });

    test('decoder parça parça gelen mesajı birleştirir', () {
      final frame = grpcFrame(hex('0a0712050d0000c041'));
      final d = GrpcFrameDecoder();
      expect(d.add(frame.sublist(0, 3)), isEmpty);
      expect(d.add(frame.sublist(3, 8)), isEmpty);
      final out = d.add(frame.sublist(8));
      expect(out, hasLength(1));
      expect(toHex(out.single), '0a0712050d0000c041');
    });

    test('decoder tek parçada iki mesaj', () {
      final two = Uint8List.fromList([
        ...grpcFrame([1]),
        ...grpcFrame([2, 3]),
      ]);
      final out = GrpcFrameDecoder().add(two);
      expect(out.map(toHex), ['01', '0203']);
    });

    test('sıkıştırılmış çerçeve reddedilir', () {
      final bad = Uint8List.fromList([1, 0, 0, 0, 1, 9]);
      expect(
        () => GrpcFrameDecoder().add(bad),
        throwsA(isA<ClimateProtoException>()),
      );
    });
  });
}
