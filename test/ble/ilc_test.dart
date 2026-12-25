// ILc (sabit 8 bayt) vektör testleri — SENTETİK veri, canlı BLE YOK.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/ble_errors.dart';
import 'package:opento66/src/ble/ilc.dart';

Uint8List _b(List<int> v) => Uint8List.fromList(v);

void main() {
  group('IlcCodec.encode', () {
    test('0x13 komut izni isteği: 13 00 00 00 01 00 00 00', () {
      expect(IlcCodec.encode(const IlcMessage.request(0x13)), <int>[
        0x13,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
      ]);
    });

    test(
      '0x12 ACK biçimi: state=2, len=82, u32=1 → 12 02 52 00 01 00 00 00',
      () {
        final bytes = IlcCodec.encode(
          const IlcMessage(command: 0x12, ackState: 2, u16: 82, u32: 1),
        );
        expect(bytes, <int>[0x12, 2, 0x52, 0, 1, 0, 0, 0]);
      },
    );

    test('küçük-endian: u16=0x1234, u32=0x01020304', () {
      final bytes = IlcCodec.encode(
        const IlcMessage(
          command: 0x14,
          ackState: 1,
          u16: 0x1234,
          u32: 0x01020304,
        ),
      );
      expect(bytes, <int>[0x14, 1, 0x34, 0x12, 0x04, 0x03, 0x02, 0x01]);
    });

    test('her zaman tam 8 bayt', () {
      for (final c in <int>[0x10, 0x11, 0x12, 0x13, 0x14, 0x1F]) {
        expect(
          IlcCodec.encode(IlcMessage.complete(c, payloadLength: 1)),
          hasLength(8),
        );
      }
    });

    test('alınan 0x21/0x22/0x26 için resmî app ACK vektörleri (u32=0)', () {
      // Canlı HCI: 0x21 (65 B) → ILc 0x10, 0x22 (80 B) → ILc 0x11,
      // 0x26 (85 B) → ILc 0x14; app→car ACK'lerinde u32=0 gözlendi.
      expect(
        IlcCodec.encode(const IlcMessage.complete(0x10, payloadLength: 65)),
        <int>[0x10, 2, 65, 0, 0, 0, 0, 0],
      );
      expect(
        IlcCodec.encode(const IlcMessage.complete(0x11, payloadLength: 80)),
        <int>[0x11, 2, 80, 0, 0, 0, 0, 0],
      );
      expect(
        IlcCodec.encode(const IlcMessage.complete(0x14, payloadLength: 85)),
        <int>[0x14, 2, 85, 0, 0, 0, 0, 0],
      );
    });

    test('geçersiz alanlar reddedilir', () {
      expect(
        () => IlcCodec.encode(
          const IlcMessage(command: 0x21, ackState: 0, u16: 0, u32: 0),
        ),
        throwsA(isA<IlcException>()),
      );
      expect(
        () => IlcCodec.encode(
          const IlcMessage(command: 0x0F, ackState: 0, u16: 0, u32: 0),
        ),
        throwsA(isA<IlcException>()),
      );
      expect(
        () => IlcCodec.encode(
          const IlcMessage(command: 0x13, ackState: 3, u16: 0, u32: 0),
        ),
        throwsA(isA<IlcException>()),
      );
      expect(
        () => IlcCodec.encode(
          const IlcMessage(command: 0x13, ackState: 0, u16: 0x10000, u32: 0),
        ),
        throwsA(isA<IlcException>()),
      );
      expect(
        () => IlcCodec.encode(
          const IlcMessage(
            command: 0x13,
            ackState: 0,
            u16: 0,
            u32: 0x100000000,
          ),
        ),
        throwsA(isA<IlcException>()),
      );
      expect(
        () => IlcCodec.encode(
          const IlcMessage(command: 0x13, ackState: 0, u16: -1, u32: 0),
        ),
        throwsA(isA<IlcException>()),
      );
    });
  });

  group('IlcCodec.decode', () {
    test('canlı gözlem: car 0x12 ACK', () {
      final m = IlcCodec.decode(_b(<int>[0x12, 2, 0x52, 0, 1, 0, 0, 0]));
      expect(m.command, 0x12);
      expect(m.ackState, IlcAckState.packComplete);
      expect(m.u16, 82);
      expect(m.u32, 1);
    });

    test('car 0x10 state 1 (PRE_PACK_RECEIVED, 239 bayt)', () {
      final m = IlcCodec.decode(_b(<int>[0x10, 1, 0xEF, 0, 1, 0, 0, 0]));
      expect(m.ackState, IlcAckState.prePackReceived);
      expect(m.u16, 239);
    });

    test('ackState 0/1/2 gidiş-dönüş', () {
      for (final s in <int>[0, 1, 2]) {
        final m = IlcMessage(
          command: 0x11,
          ackState: s,
          u16: 777,
          u32: 0xDEADBEEF,
        );
        expect(IlcCodec.decode(IlcCodec.encode(m)), m);
      }
    });

    test('u32 üst sınır (0xFFFFFFFF) gidiş-dönüş', () {
      const m = IlcMessage(
        command: 0x1F,
        ackState: 2,
        u16: 0xFFFF,
        u32: 0xFFFFFFFF,
      );
      expect(IlcCodec.decode(IlcCodec.encode(m)), m);
    });

    test('uzunluk 8 değilse hata (7 ve 9)', () {
      expect(() => IlcCodec.decode(Uint8List(7)), throwsA(isA<IlcException>()));
      expect(() => IlcCodec.decode(Uint8List(9)), throwsA(isA<IlcException>()));
      expect(() => IlcCodec.decode(Uint8List(0)), throwsA(isA<IlcException>()));
    });

    test('komut ILc aralığında değilse hata', () {
      for (final c in <int>[0x00, 0x0F, 0x20, 0x21, 0x26, 0xFF]) {
        expect(
          () => IlcCodec.decode(_b(<int>[c, 0, 0, 0, 0, 0, 0, 0])),
          throwsA(isA<IlcException>()),
          reason: '0x${c.toRadixString(16)}',
        );
      }
    });

    test('bilinmeyen ackState hata', () {
      expect(
        () => IlcCodec.decode(_b(<int>[0x12, 3, 0, 0, 0, 0, 0, 0])),
        throwsA(isA<IlcException>()),
      );
    });
  });

  test('IlcMessage eşitlik/hashCode', () {
    const a = IlcMessage(command: 0x12, ackState: 2, u16: 82, u32: 1);
    const b = IlcMessage(command: 0x12, ackState: 2, u16: 82, u32: 1);
    const c = IlcMessage(command: 0x12, ackState: 2, u16: 83, u32: 1);
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a == c, isFalse);
  });
}
