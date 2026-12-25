// HLc çerçeveleme vektör testleri (SENTETİK veri; canlı BLE YOK).
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/ble_errors.dart';
import 'package:opento66/src/ble/hlc.dart';

import 'support/protocol_vectors.dart';

Uint8List _seq(int n) =>
    Uint8List.fromList(List<int>.generate(n, (i) => (i * 7 + 3) & 0xFF));

Matcher _hlcError(String fragment) => throwsA(
  isA<HlcException>().having((e) => e.message, 'message', contains(fragment)),
);

void main() {
  group('HlcCodec.encode — tek blok', () {
    test('0x22 74 bayt: başlık [cmd, 1, len LE, total LE, blocks LE]', () {
      final payload = _seq(74);
      final packets = HlcCodec.encode(0x22, payload);
      expect(packets, hasLength(1));
      expect(packets.single, hasLength(82));
      expect(packets.single.sublist(0, 8), <int>[0x22, 1, 74, 0, 74, 0, 1, 0]);
      expect(packets.single.sublist(8), payload);
    });

    test('0x27 10 bayt challenge', () {
      final p = HlcCodec.encode(0x27, _seq(10)).single;
      expect(p.sublist(0, 8), <int>[0x27, 1, 10, 0, 10, 0, 1, 0]);
    });

    test('0x23 82 bayt komut tek blok', () {
      final p = HlcCodec.encode(0x23, _seq(82)).single;
      expect(p, hasLength(90));
      expect(p.sublist(0, 8), <int>[0x23, 1, 82, 0, 82, 0, 1, 0]);
    });

    test('tam 239 bayt tek blok, 240 bayt iki blok (239 + 1)', () {
      expect(HlcCodec.encode(0x21, _seq(239)), hasLength(1));
      final two = HlcCodec.encode(0x21, _seq(240));
      expect(two, hasLength(2));
      expect(two[0], hasLength(8 + 239));
      expect(two[1], hasLength(8 + 1));
    });
  });

  group('HlcCodec.encode — çok blok', () {
    test('0x21 247 bayt → 2 blok: 239 + 8 (canlı HCI düzeni)', () {
      final payload = _seq(247);
      final packets = HlcCodec.encode(0x21, payload);
      expect(packets, hasLength(2));

      // Blok 1: currentBlock=1, dataLength=239 (0xEF), totalLength=247 (0xF7), blocks=2
      expect(packets[0], hasLength(247)); // 8 + 239 = tam GATT değeri 247
      expect(packets[0].sublist(0, 8), <int>[
        0x21,
        1,
        0xEF,
        0x00,
        0xF7,
        0x00,
        2,
        0,
      ]);
      // Blok 2: currentBlock=2, dataLength=8, totalLength=247, blocks=2
      expect(packets[1], hasLength(16)); // 8 + 8 = ikinci 16 baytlık değer
      expect(packets[1].sublist(0, 8), <int>[
        0x21,
        2,
        0x08,
        0x00,
        0xF7,
        0x00,
        2,
        0,
      ]);

      final joined = <int>[...packets[0].sublist(8), ...packets[1].sublist(8)];
      expect(joined, payload);
    });

    test('özel MTU: mtu=100 → blok 92; 200 bayt → 92 + 92 + 16', () {
      final packets = HlcCodec.encode(0x21, _seq(200), mtu: 100);
      expect(packets.map((p) => p.length - 8), <int>[92, 92, 16]);
      for (var i = 0; i < packets.length; i++) {
        expect(packets[i][1], i + 1); // currentBlock
        expect(packets[i][6], 3); // totalBlocks
        expect(packets[i][4], 200); // totalLength LE16
      }
    });

    test('LE16: 300 baytlık totalLength = 0x012C → [0x2C, 0x01]', () {
      final p = HlcCodec.encode(0x21, _seq(300)).first;
      expect(p.sublist(4, 6), <int>[0x2C, 0x01]);
      expect(p.sublist(2, 4), <int>[0xEF, 0x00]);
    });
  });

  group('HlcCodec.encode — hatalar', () {
    test('boş payload reddedilir', () {
      expect(
        () => HlcCodec.encode(0x21, Uint8List(0)),
        throwsA(isA<HlcException>()),
      );
    });

    test(
      'HLc aralığı dışındaki komutlar reddedilir (ILc 0x13, 0x20, 0x30)',
      () {
        for (final c in <int>[0x00, 0x13, 0x20, 0x30, 0xFF]) {
          expect(
            () => HlcCodec.encode(c, _seq(5)),
            throwsA(isA<HlcException>()),
            reason: 'komut 0x${c.toRadixString(16)}',
          );
        }
      },
    );

    test('MTU < 23 reddedilir', () {
      expect(
        () => HlcCodec.encode(0x21, _seq(5), mtu: 22),
        throwsA(isA<HlcException>()),
      );
    });

    test('255 bloktan fazla reddedilir', () {
      // mtu=23 → blok 15 bayt; 15*255 = 3825 sınırda geçerli, 3826 → 256 blok.
      expect(HlcCodec.encode(0x21, _seq(3825), mtu: 23), hasLength(255));
      expect(
        () => HlcCodec.encode(0x21, _seq(3826), mtu: 23),
        throwsA(isA<HlcException>()),
      );
    });

    test('65535 bayttan büyük payload reddedilir', () {
      expect(
        () => HlcCodec.encode(0x21, Uint8List(65536)),
        throwsA(isA<HlcException>()),
      );
    });
  });

  group('Başlık: giden (encodeHeader) vs gelen (parseHeader) ASİMETRİSİ', () {
    const h = HlcHeader(
      command: 0x21,
      currentBlock: 1,
      dataLength: 239,
      totalLength: 247,
      totalBlocks: 2,
    );

    test('encodeHeader: offset 2-3 dataLength, 4-5 totalLength', () {
      expect(HlcCodec.encodeHeader(h), <int>[
        0x21,
        1,
        0xEF,
        0x00,
        0xF7,
        0x00,
        2,
        0,
      ]);
    });

    test('parseOutgoingHeader encodeHeader ile gidiş-dönüş yapar', () {
      expect(HlcCodec.parseOutgoingHeader(HlcCodec.encodeHeader(h)), h);
    });

    test('parseHeader (gelen): offset 2-3 totalLength, 4-5 dataLength', () {
      // Aynı baytlar GELEN yönde farklı okunur: totalLength=239, dataLength=247.
      final parsed = HlcCodec.parseHeader(HlcCodec.encodeHeader(h));
      expect(parsed.totalLength, 239);
      expect(parsed.dataLength, 247);
      expect(parsed.currentBlock, 1);
      expect(parsed.totalBlocks, 2);
    });

    test(
      'gelen düzen baytları: [cmd, blk, totalLen LE, dataLen LE, blocks LE]',
      () {
        final raw = Uint8List.fromList(<int>[0x21, 1, 0xF7, 0, 0xEF, 0, 2, 0]);
        final parsed = HlcCodec.parseHeader(raw);
        expect(parsed.totalLength, 247);
        expect(parsed.dataLength, 239);
      },
    );

    test('symmetricLikeOutgoing seçeneği giden sırayı okur', () {
      final raw = Uint8List.fromList(<int>[0x21, 1, 0xEF, 0, 0xF7, 0, 2, 0]);
      final parsed = HlcCodec.parseHeader(
        raw,
        order: HlcIncomingFieldOrder.symmetricLikeOutgoing,
      );
      expect(parsed.dataLength, 239);
      expect(parsed.totalLength, 247);
    });

    test('tek blokta iki düzen aynı sonucu verir', () {
      final raw = Uint8List.fromList(<int>[0x22, 1, 80, 0, 80, 0, 1, 0]);
      expect(
        HlcCodec.parseHeader(raw),
        HlcCodec.parseHeader(
          raw,
          order: HlcIncomingFieldOrder.symmetricLikeOutgoing,
        ),
      );
    });

    test('8 bayttan kısa başlık hata verir', () {
      expect(
        () => HlcCodec.parseHeader(Uint8List(7)),
        throwsA(isA<HlcException>()),
      );
    });

    test('encodeHeader alan aralıklarını denetler', () {
      expect(
        () => HlcCodec.encodeHeader(
          const HlcHeader(
            command: 0x21,
            currentBlock: 256,
            dataLength: 1,
            totalLength: 1,
            totalBlocks: 1,
          ),
        ),
        throwsA(isA<HlcException>()),
      );
      expect(
        () => HlcCodec.encodeHeader(
          const HlcHeader(
            command: 0x21,
            currentBlock: 1,
            dataLength: 0x10000,
            totalLength: 1,
            totalBlocks: 1,
          ),
        ),
        throwsA(isA<HlcException>()),
      );
    });
  });

  group('HlcCodec.validatePacket — kural ihlalleri', () {
    HlcHeader hdr({
      int command = 0x21,
      int cur = 1,
      int data = 10,
      int total = 10,
      int blocks = 1,
    }) => HlcHeader(
      command: command,
      currentBlock: cur,
      dataLength: data,
      totalLength: total,
      totalBlocks: blocks,
    );

    test('geçerli tek blok', () {
      expect(() => HlcCodec.validatePacket(hdr(), 10), returnsNormally);
    });

    test('geçerli çok blok (ilk, orta, son)', () {
      expect(
        () => HlcCodec.validatePacket(
          hdr(cur: 1, data: 10, total: 30, blocks: 3),
          10,
        ),
        returnsNormally,
      );
      expect(
        () => HlcCodec.validatePacket(
          hdr(cur: 2, data: 10, total: 30, blocks: 3),
          10,
        ),
        returnsNormally,
      );
      expect(
        () => HlcCodec.validatePacket(
          hdr(cur: 3, data: 10, total: 30, blocks: 3),
          10,
        ),
        returnsNormally,
      );
    });

    test('0x21 canlı ikinci blok (8 / 247, blok 2/2) geçerlidir', () {
      expect(
        () => HlcCodec.validatePacket(
          hdr(cur: 2, data: 8, total: 247, blocks: 2),
          8,
        ),
        returnsNormally,
      );
    });

    test('değerler çok düşük (0)', () {
      expect(
        () => HlcCodec.validatePacket(hdr(cur: 0), 10),
        _hlcError('Some values cant be so low'),
      );
      expect(
        () => HlcCodec.validatePacket(hdr(blocks: 0), 10),
        _hlcError('Some values cant be so low'),
      );
      expect(
        () => HlcCodec.validatePacket(hdr(data: 0, total: 0), 0),
        _hlcError('Some values cant be so low'),
      );
    });

    test('dataLength != gerçek veri uzunluğu', () {
      expect(
        () => HlcCodec.validatePacket(hdr(data: 10), 9),
        _hlcError("Length of claimed Data and actual data don't match"),
      );
    });

    test('totalLength < dataLength', () {
      expect(
        () => HlcCodec.validatePacket(hdr(data: 10, total: 5), 10),
        _hlcError('Total Length is below packet length'),
      );
    });

    test('totalBlocks < currentBlock', () {
      expect(
        () => HlcCodec.validatePacket(
          hdr(cur: 3, data: 10, total: 30, blocks: 2),
          10,
        ),
        _hlcError('Total Blocks is below current block'),
      );
    });

    test('totalBlocks == 1 ⇒ dataLength == totalLength', () {
      expect(
        () => HlcCodec.validatePacket(
          hdr(cur: 1, data: 10, total: 20, blocks: 1),
          10,
        ),
        _hlcError("can't be only block with uncompleted data"),
      );
    });

    test('dataLength == totalLength ama son blok değil', () {
      expect(
        () => HlcCodec.validatePacket(
          hdr(cur: 1, data: 10, total: 10, blocks: 2),
          10,
        ),
        _hlcError('without this being the last packet'),
      );
    });

    test('HLc aralığı dışındaki komut', () {
      expect(
        () => HlcCodec.validatePacket(hdr(command: 0x13), 10),
        _hlcError('wrong Ble Message class'),
      );
    });
  });

  group('HlcCodec.parsePacket (gelen)', () {
    test('tek blok 0x22 80 bayt', () {
      final payload = _seq(80);
      final raw = Uint8List.fromList(<int>[
        0x22,
        1,
        80,
        0,
        80,
        0,
        1,
        0,
        ...payload,
      ]);
      final p = HlcCodec.parsePacket(raw);
      expect(p.header.command, 0x22);
      expect(p.header.dataLength, 80);
      expect(p.data, payload);
    });

    test('payload uzunluğu başlıkla uyuşmazsa açık hata', () {
      final raw = Uint8List.fromList(<int>[
        0x22,
        1,
        80,
        0,
        80,
        0,
        1,
        0,
        ..._seq(79),
      ]);
      expect(
        () => HlcCodec.parsePacket(raw),
        _hlcError("Length of claimed Data and actual data don't match"),
      );
    });
  });

  group('HlcReassembler', () {
    test('tek blokluk mesaj hemen tamamlanır', () {
      final r = HlcReassembler();
      final msg = r.addRaw(
        toIncomingOrder(HlcCodec.encode(0x22, _seq(80))).single,
      );
      expect(msg, isNotNull);
      expect(msg!.command, 0x22);
      expect(msg.payload, _seq(80));
      expect(r.inProgress, isFalse);
    });

    test('0x21 247 bayt (239 + 8) GELEN düzende birleştirilir', () {
      final payload = _seq(247);
      final blocks = toIncomingOrder(HlcCodec.encode(0x21, payload));
      final r = HlcReassembler();
      expect(r.addRaw(blocks[0]), isNull);
      expect(r.inProgress, isTrue);
      final msg = r.addRaw(blocks[1]);
      expect(msg, isNotNull);
      expect(msg!.command, 0x21);
      expect(msg.payload, payload);
      expect(r.inProgress, isFalse);
    });

    test('symmetricLikeOutgoing sırasıyla GİDEN düzen de birleştirilir', () {
      final payload = _seq(600);
      final blocks = HlcCodec.encode(0x21, payload);
      final r = HlcReassembler(
        order: HlcIncomingFieldOrder.symmetricLikeOutgoing,
      );
      HlcMessage? msg;
      for (final b in blocks) {
        msg = r.addRaw(b);
      }
      expect(msg!.payload, payload);
    });

    test('yanlış (asimetrik) sıra çoklu blokta AÇIK hata verir, sessiz bozulma yok', () {
      // Giden düzendeki blok, varsayılan GELEN ayrıştırıcıya verilirse
      // dataLength okuması (247) gerçek veri (239) ile uyuşmaz.
      final blocks = HlcCodec.encode(0x21, _seq(247));
      final r = HlcReassembler();
      expect(
        () => r.addRaw(blocks[0]),
        _hlcError("Length of claimed Data and actual data don't match"),
      );
      expect(r.inProgress, isFalse);
    });

    test(
      'uzunluklar tablosu: gidiş-dönüş (encode → incoming → reassemble)',
      () {
        for (final n in <int>[
          1,
          2,
          10,
          238,
          239,
          240,
          241,
          478,
          479,
          480,
          717,
          718,
          1000,
          4000,
        ]) {
          final payload = _seq(n);
          final blocks = toIncomingOrder(HlcCodec.encode(0x21, payload));
          final r = HlcReassembler();
          HlcMessage? msg;
          for (final b in blocks) {
            msg = r.addRaw(b);
          }
          expect(msg, isNotNull, reason: 'n=$n');
          expect(msg!.payload, payload, reason: 'n=$n');
          expect(r.inProgress, isFalse, reason: 'n=$n');
        }
      },
    );

    test('ilk blok eksik: blok 2 ile başlamak "missing Packet" hatası', () {
      final blocks = toIncomingOrder(HlcCodec.encode(0x21, _seq(247)));
      final r = HlcReassembler();
      expect(() => r.addRaw(blocks[1]), _hlcError('missing Packet before'));
      expect(r.inProgress, isFalse);
    });

    test('ortadaki blok atlanırsa (1 sonra 3) hata ve sıfırlanma', () {
      final blocks = toIncomingOrder(HlcCodec.encode(0x21, _seq(600)));
      expect(blocks, hasLength(3));
      final r = HlcReassembler();
      expect(r.addRaw(blocks[0]), isNull);
      expect(() => r.addRaw(blocks[2]), _hlcError('missing Packet before'));
      expect(r.inProgress, isFalse);
    });

    test('aynı blok iki kez gelirse hata', () {
      final blocks = toIncomingOrder(HlcCodec.encode(0x21, _seq(600)));
      final r = HlcReassembler();
      r.addRaw(blocks[0]);
      expect(() => r.addRaw(blocks[0]), _hlcError('Packets are incompatible'));
    });

    test('bloklar arası komut/uzunluk uyumsuzluğu hata', () {
      final a = toIncomingOrder(HlcCodec.encode(0x21, _seq(600)));
      final b = toIncomingOrder(HlcCodec.encode(0x22, _seq(600)));
      final r = HlcReassembler();
      r.addRaw(a[0]);
      expect(() => r.addRaw(b[1]), _hlcError('Packets are incompatible'));

      final c = toIncomingOrder(HlcCodec.encode(0x21, _seq(700)));
      r.addRaw(a[0]);
      expect(() => r.addRaw(c[1]), _hlcError('Packets are incompatible'));
    });

    test('son blok ama toplam tamamlanmadı → hata', () {
      final r = HlcReassembler();
      HlcPacket p(int cur, int data) => HlcPacket(
        HlcHeader(
          command: 0x21,
          currentBlock: cur,
          dataLength: data,
          totalLength: 30,
          totalBlocks: 3,
        ),
        Uint8List(data),
      );
      r.addPacket(p(1, 10));
      r.addPacket(p(2, 10));
      expect(
        () => r.addPacket(p(3, 5)),
        _hlcError('last Block but not completed'),
      );
      expect(r.inProgress, isFalse);
    });

    test('toplam son bloktan önce tamamlandı → hata', () {
      final r = HlcReassembler();
      HlcPacket p(int cur, int data) => HlcPacket(
        HlcHeader(
          command: 0x21,
          currentBlock: cur,
          dataLength: data,
          totalLength: 20,
          totalBlocks: 3,
        ),
        Uint8List(data),
      );
      r.addPacket(p(1, 10));
      expect(
        () => r.addPacket(p(2, 10)),
        _hlcError('without this being the last packet'),
      );
    });

    test('toplam aşılırsa hata', () {
      final r = HlcReassembler();
      HlcPacket p(int cur) => HlcPacket(
        HlcHeader(
          command: 0x21,
          currentBlock: cur,
          dataLength: 20,
          totalLength: 30,
          totalBlocks: 2,
        ),
        Uint8List(20),
      );
      r.addPacket(p(1));
      expect(
        () => r.addPacket(p(2)),
        _hlcError('Total Length is below packet length'),
      );
    });

    test('hata sonrası birleştirici yeniden kullanılabilir', () {
      final r = HlcReassembler();
      final blocks = toIncomingOrder(HlcCodec.encode(0x21, _seq(600)));
      r.addRaw(blocks[0]);
      expect(() => r.addRaw(blocks[2]), throwsA(isA<HlcException>()));
      final fresh = toIncomingOrder(HlcCodec.encode(0x22, _seq(80))).single;
      expect(r.addRaw(fresh)!.command, 0x22);
    });

    test('tamamlanan mesajdan sonra yeni mesaj başlatılabilir', () {
      final r = HlcReassembler();
      for (var i = 0; i < 3; i++) {
        final blocks = toIncomingOrder(HlcCodec.encode(0x21, _seq(247)));
        expect(r.addRaw(blocks[0]), isNull);
        expect(r.addRaw(blocks[1])!.payload, _seq(247));
      }
    });

    test('reset yarım mesajı atar', () {
      final r = HlcReassembler();
      r.addRaw(toIncomingOrder(HlcCodec.encode(0x21, _seq(247)))[0]);
      expect(r.inProgress, isTrue);
      r.reset();
      expect(r.inProgress, isFalse);
    });
  });
}
