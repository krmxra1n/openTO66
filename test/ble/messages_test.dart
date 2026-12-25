// 0x21–0x27 payload dilimleri / bayt ofsetleri — SENTETİK veri, canlı BLE YOK.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/ble/ble_errors.dart';
import 'package:opento66/src/ble/ecdsa.dart';
import 'package:opento66/src/ble/messages.dart';

import 'support/protocol_vectors.dart';
import 'support/synthetic_keys.dart';

Uint8List _seq(int n, [int start = 0]) =>
    Uint8List.fromList(List<int>.generate(n, (i) => (start + i) & 0xFF));

void main() {
  late SyntheticKeyPair sam; // araç (SAM) anahtarı — sentetik
  late SyntheticKeyPair app; // uygulama anahtarı — sentetik

  setUpAll(() {
    sam = SyntheticKeyPair.fromLabel('sam');
    app = SyntheticKeyPair.fromLabel('app');
  });

  group('boyut sabitleri', () {
    test('payload uzunlukları', () {
      expect(BleMessageSizes.signedChallengeToCar, 74);
      expect(BleMessageSizes.signedChallengeFromCar, 80);
      expect(BleMessageSizes.command, 82);
      expect(BleMessageSizes.commandSignedData, 18);
      expect(BleMessageSizes.carStatusMsg, 85);
      expect(BleMessageSizes.carStatusSignedData, 21);
      expect(BleMessageSizes.publicKey, 65);
    });
  });

  group('0x21 car→app public key', () {
    test('65 bayt 0x04-önekli anahtar kabul edilir ve kopyalanır', () {
      final k = parseCarPublicKey(sam.publicKey65);
      expect(k, sam.publicKey65);
      expect(identical(k, sam.publicKey65), isFalse);
    });

    test('uzunluk/önek hataları', () {
      expect(
        () => parseCarPublicKey(sam.publicKey64),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => parseCarPublicKey(Uint8List(66)..[0] = 0x04),
        throwsA(isA<BleMessageException>()),
      );
      final bad = Uint8List.fromList(sam.publicKey65)..[0] = 0x03;
      expect(() => parseCarPublicKey(bad), throwsA(isA<BleMessageException>()));
    });
  });

  group('0x22 app→car (74 bayt)', () {
    test('düzen: [0:10] challenge, [10:74] imza; imzalanan = challenge', () {
      final challenge = _seq(10, 0xA0);
      final sig = app.sign(challenge);
      final payload = buildSignedChallenge(challenge, sig);
      expect(payload, hasLength(74));
      expect(payload.sublist(0, 10), challenge);
      expect(payload.sublist(10), sig);
      // imza payload[10:] ile challenge (payload[0:10]) üzerinde doğrulanır
      expect(
        EcdsaP256.verify(
          payload.sublist(0, 10),
          payload.sublist(10),
          app.publicKey65,
        ),
        isTrue,
      );
    });

    test('yanlış challenge/imza uzunluğu', () {
      expect(
        () => buildSignedChallenge(_seq(9), _seq(64)),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => buildSignedChallenge(_seq(11), _seq(64)),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => buildSignedChallenge(_seq(10), _seq(63)),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => buildSignedChallenge(_seq(10), _seq(128)),
        throwsA(isA<BleMessageException>()),
      );
    });
  });

  group('0x22 car→app (80 bayt)', () {
    test('dilimler: signed=[0:16], sig=[0x10:0x50], challenge=[0:10], sayaç=[10:16]', () {
      final challenge = _seq(10, 1);
      final payload = buildCarSignedChallengePayload(
        sam,
        appChallenge: challenge,
        counter: 0x060504030201,
      );
      expect(payload, hasLength(80));

      final msg = parseCarSignedChallenge(payload);
      expect(msg.signedData, payload.sublist(0, 16));
      expect(msg.signature, payload.sublist(0x10, 0x50));
      expect(msg.challenge, challenge);
      expect(msg.counter, 0x060504030201); // 6 bayt LE: 01 02 03 04 05 06
      expect(payload.sublist(10, 16), <int>[1, 2, 3, 4, 5, 6]);
      expect(
        EcdsaP256.verify(msg.signedData, msg.signature, sam.publicKey65),
        isTrue,
      );
    });

    test('imzalı bölgede bir bit değişirse doğrulama başarısız', () {
      final payload = buildCarSignedChallengePayload(
        sam,
        appChallenge: _seq(10),
        counter: 5,
      );
      for (final i in <int>[0, 9, 10, 15]) {
        final bad = Uint8List.fromList(payload)..[i] ^= 1;
        final msg = parseCarSignedChallenge(bad);
        expect(
          EcdsaP256.verify(msg.signedData, msg.signature, sam.publicKey65),
          isFalse,
          reason: 'bayt $i',
        );
      }
    });

    test('79 veya 81 bayt hata', () {
      expect(
        () => parseCarSignedChallenge(Uint8List(79)),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => parseCarSignedChallenge(Uint8List(81)),
        throwsA(isA<BleMessageException>()),
      );
    });
  });

  group('0x26 car→app (85 bayt)', () {
    test(
      'dilimler: status=[0:15], sayaç=[15:21], signed=[0:21], sig=[0x15:0x55]',
      () {
        final payload = buildCarStatusPayload(sam, counter: 0x0000_0001_0203);
        expect(payload, hasLength(85));
        final msg = parseCarStatusMsg(payload);
        expect(msg.statusBytes, payload.sublist(0, 15));
        expect(msg.statusBytes, sequentialStatus());
        expect(msg.counter, 0x0000_0001_0203);
        expect(msg.signedData, payload.sublist(0, 21));
        expect(msg.signature, payload.sublist(0x15, 0x55));
        expect(msg.signature, hasLength(64));
        expect(
          EcdsaP256.verify(msg.signedData, msg.signature, sam.publicKey65),
          isTrue,
        );
        expect(msg.unverifiedStatus.canStart, 1);
      },
    );

    test('sayaç 6 bayt küçük-endian (en büyük değer 2^48-1)', () {
      final payload = buildCarStatusPayload(sam, counter: 0xFFFFFFFFFFFF);
      expect(parseCarStatusMsg(payload).counter, 0xFFFFFFFFFFFF);
      expect(payload.sublist(15, 21), <int>[255, 255, 255, 255, 255, 255]);
    });

    test('durum baytı değişirse imza geçersiz olur', () {
      final payload = buildCarStatusPayload(sam, counter: 9);
      final bad = Uint8List.fromList(payload)..[3] ^= 0x01;
      final msg = parseCarStatusMsg(bad);
      expect(
        EcdsaP256.verify(msg.signedData, msg.signature, sam.publicKey65),
        isFalse,
      );
    });

    test('84 veya 86 bayt hata', () {
      expect(
        () => parseCarStatusMsg(Uint8List(84)),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => parseCarStatusMsg(Uint8List(86)),
        throwsA(isA<BleMessageException>()),
      );
    });
  });

  group('0x23 cmdTime (UTC, yıl big-endian)', () {
    test('2026-01-15 10:30:04 UTC, komut 0x01', () {
      final t = DateTime.utc(2026, 1, 15, 10, 30, 4);
      expect(buildCmdTime(CarCommand.doorClose, t), <int>[
        0x01,
        0x07,
        0xEA,
        1,
        15,
        10,
        30,
        4,
      ]);
    });

    test('yıl BIG-endian: 2300 = 0x08FC → [0x08, 0xFC]', () {
      final t = DateTime.utc(2300, 1, 2, 3, 4, 5);
      expect(buildCmdTime(CarCommand.doorOpen, t), <int>[
        0x02,
        0x08,
        0xFC,
        1,
        2,
        3,
        4,
        5,
      ]);
    });

    test('yerel saat verilse bile UTC yazılır (TZ bağımsız)', () {
      final utc = DateTime.utc(2026, 1, 15, 10, 30, 4);
      final local = utc.toLocal(); // aynı an, yerel gösterim (örn. +03 → 13:30)
      expect(
        buildCmdTime(CarCommand.etgOpen, local),
        buildCmdTime(CarCommand.etgOpen, utc),
      );
      expect(buildCmdTime(CarCommand.etgOpen, local).sublist(5, 8), <int>[
        10,
        30,
        4,
      ]);
    });

    test('komut baytı ilk bayttır; 5 komutun hepsi üretilir', () {
      final t = DateTime.utc(2026, 1, 1, 0, 0, 0);
      for (final c in CarCommand.supported) {
        final b = buildCmdTime(c, t);
        expect(b, hasLength(8));
        expect(b[0], c);
      }
    });

    test('desteklenmeyen TÜM baytlar reddedilir (stop komutu yok)', () {
      final t = DateTime.utc(2026, 1, 1);
      for (var c = 0; c < 256; c++) {
        if (CarCommand.supported.contains(c)) continue;
        expect(
          () => buildCmdTime(c, t),
          throwsA(isA<BleMessageException>()),
          reason: 'komut 0x${c.toRadixString(16)}',
        );
      }
    });
  });

  group('0x23 komut mesajı (82 bayt)', () {
    final challenge = _seq(10, 0x40);
    final t = DateTime.utc(2026, 1, 15, 10, 30, 4);

    test('imzalanan 18 bayt = cmdTime ‖ challenge', () {
      final signed = buildCommandSignedData(CarCommand.doorClose, t, challenge);
      expect(signed, hasLength(18));
      expect(signed.sublist(0, 8), buildCmdTime(CarCommand.doorClose, t));
      expect(signed.sublist(8), challenge);
    });

    test(
      'düzen: [0:8] cmdTime, [8:18] challenge, [18:82] imza; imza doğrulanır',
      () {
        final signed = buildCommandSignedData(
          CarCommand.doorOpen,
          t,
          challenge,
        );
        final sig = app.sign(signed);
        final payload = buildCommand(
          command: CarCommand.doorOpen,
          time: t,
          carChallenge: challenge,
          signature: sig,
        );
        expect(payload, hasLength(82));
        expect(payload.sublist(0, 8), <int>[
          0x02,
          0x07,
          0xEA,
          1,
          15,
          10,
          30,
          4,
        ]);
        expect(payload.sublist(8, 18), challenge);
        expect(payload.sublist(18, 82), sig);
        // imzalı bölge = payload[0:18]
        expect(
          EcdsaP256.verify(
            payload.sublist(0, 18),
            payload.sublist(18),
            app.publicKey65,
          ),
          isTrue,
        );
      },
    );

    test('bütün desteklenen komutlar için imza doğrulanır', () {
      for (final c in CarCommand.supported) {
        final signed = buildCommandSignedData(c, t, challenge);
        final payload = buildCommand(
          command: c,
          time: t,
          carChallenge: challenge,
          signature: app.sign(signed),
        );
        expect(payload[0], c);
        expect(
          EcdsaP256.verify(
            payload.sublist(0, 18),
            payload.sublist(18),
            app.publicKey65,
          ),
          isTrue,
          reason: 'komut 0x${c.toRadixString(16)}',
        );
      }
    });

    test(
      'farklı challenge ile imza geçersiz olur (yeniden oynatma koruması)',
      () {
        final signed = buildCommandSignedData(
          CarCommand.doorOpen,
          t,
          challenge,
        );
        final payload = buildCommand(
          command: CarCommand.doorOpen,
          time: t,
          carChallenge: challenge,
          signature: app.sign(signed),
        );
        final replayed = Uint8List.fromList(payload)
          ..[8] ^= 1; // challenge değişti
        expect(
          EcdsaP256.verify(
            replayed.sublist(0, 18),
            replayed.sublist(18),
            app.publicKey65,
          ),
          isFalse,
        );
      },
    );

    test(
      'imza hex (signMsg) yolu: decode edilmeden yazılmaz, edilince 82 bayt',
      () {
        final signed = buildCommandSignedData(
          CarCommand.etgClose,
          t,
          challenge,
        );
        final hex = app.signHex(signed); // 128 karakter
        final payload = buildCommand(
          command: CarCommand.etgClose,
          time: t,
          carChallenge: challenge,
          signature: hexDecodeSignature(hex),
        );
        expect(payload, hasLength(82));
      },
    );

    test('hatalı uzunluklar ve komut reddedilir', () {
      expect(
        () => buildCommand(
          command: CarCommand.doorOpen,
          time: t,
          carChallenge: _seq(9),
          signature: _seq(64),
        ),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => buildCommand(
          command: CarCommand.doorOpen,
          time: t,
          carChallenge: challenge,
          signature: _seq(63),
        ),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => buildCommand(
          command: 0x03,
          time: t,
          carChallenge: challenge,
          signature: _seq(64),
        ),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => buildCommandSignedData(CarCommand.doorOpen, t, _seq(11)),
        throwsA(isA<BleMessageException>()),
      );
    });
  });

  group('0x27 challenge', () {
    test(
      'randomChallenge10: 10 bayt, deterministik Random ile tekrarlanabilir',
      () {
        final a = randomChallenge10(Random(1));
        final b = randomChallenge10(Random(1));
        expect(a, hasLength(10));
        expect(a, b);
        expect(randomChallenge10(Random(2)), isNot(a));
      },
    );

    test('varsayılan kaynak: 10 bayt, art arda çağrılar farklı', () {
      final a = randomChallenge10();
      final b = randomChallenge10();
      expect(a, hasLength(10));
      expect(a, isNot(b));
    });

    test('parseCarChallenge 10 bayt ister', () {
      expect(parseCarChallenge(_seq(10)), _seq(10));
      expect(
        () => parseCarChallenge(_seq(20)),
        throwsA(isA<BleMessageException>()),
      ); // eski statik not: 20 bayt değil
      expect(
        () => parseCarChallenge(_seq(9)),
        throwsA(isA<BleMessageException>()),
      );
    });
  });
}
