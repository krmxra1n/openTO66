// ECDSA P-256 / SHA-256 doğrulama testleri — anahtarlar SENTETİK (pointycastle
// ile üretilmiş) ya da kamuya açık standart test vektörüdür. Gerçek anahtar yok.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/ble_errors.dart';
import 'package:opento66/src/ble/ecdsa.dart';

import 'support/synthetic_keys.dart';

Uint8List _msg([int n = 18]) =>
    Uint8List.fromList(List<int>.generate(n, (i) => (i * 13 + 5) & 0xFF));

void main() {
  late SyntheticKeyPair key;
  late SyntheticKeyPair other;

  setUpAll(() {
    key = SyntheticKeyPair.generate(Random(7)); // ECKeyGenerator ile üretildi
    other = SyntheticKeyPair.fromLabel('baska-anahtar');
  });

  group('imzala → doğrula gidiş-dönüş', () {
    test('imza 64 bayt ham r‖s; 65 bayt 04‖X‖Y ile doğrulanır', () {
      final data = _msg();
      final sig = key.sign(data);
      expect(sig, hasLength(64));
      expect(key.publicKey65, hasLength(65));
      expect(key.publicKey65[0], 0x04);
      expect(EcdsaP256.verify(data, sig, key.publicKey65), isTrue);
    });

    test('64 bayt X‖Y (native biçim) ile de doğrulanır', () {
      final data = _msg(21);
      final sig = key.sign(data);
      expect(key.publicKey64, hasLength(64));
      expect(EcdsaP256.verify(data, sig, key.publicKey64), isTrue);
    });

    test('farklı uzunluklarda mesajlar (10/18/21/74/300 bayt)', () {
      for (final n in <int>[1, 10, 16, 18, 21, 74, 300]) {
        final data = _msg(n);
        expect(
          EcdsaP256.verify(data, key.sign(data), key.publicKey65),
          isTrue,
          reason: 'n=$n',
        );
      }
    });

    test('etiketten türetilen anahtar deterministiktir', () {
      final a = SyntheticKeyPair.fromLabel('x');
      final b = SyntheticKeyPair.fromLabel('x');
      expect(a.publicKey65, b.publicKey65);
      expect(a.sign(_msg()), b.sign(_msg())); // RFC 6979 deterministik imza
    });

    test('mesaj değişirse doğrulama BAŞARISIZ', () {
      final data = _msg();
      final sig = key.sign(data);
      final tampered = Uint8List.fromList(data)..[0] ^= 0x01;
      expect(EcdsaP256.verify(tampered, sig, key.publicKey65), isFalse);
    });

    test('imzanın her bölgesinde tek bit değişimi BAŞARISIZ (r ve s)', () {
      final data = _msg();
      final sig = key.sign(data);
      for (final i in <int>[0, 15, 31, 32, 47, 63]) {
        final bad = Uint8List.fromList(sig)..[i] ^= 0x80;
        expect(
          EcdsaP256.verify(data, bad, key.publicKey65),
          isFalse,
          reason: 'bayt $i',
        );
      }
    });

    test('yanlış anahtar BAŞARISIZ', () {
      final data = _msg();
      expect(
        EcdsaP256.verify(data, key.sign(data), other.publicKey65),
        isFalse,
      );
    });

    test('imza uzunluğu 64 değilse false (istisna sızmaz)', () {
      final data = _msg();
      final sig = key.sign(data);
      expect(
        EcdsaP256.verify(data, sig.sublist(0, 63), key.publicKey65),
        isFalse,
      );
      expect(
        EcdsaP256.verify(
          data,
          Uint8List.fromList(<int>[...sig, 0]),
          key.publicKey65,
        ),
        isFalse,
      );
      expect(EcdsaP256.verify(data, Uint8List(0), key.publicKey65), isFalse);
    });

    test('sıfır imza (r=0,s=0) ve n üstü değerler false', () {
      final data = _msg();
      expect(EcdsaP256.verify(data, Uint8List(64), key.publicKey65), isFalse);
      expect(
        EcdsaP256.verify(
          data,
          Uint8List.fromList(List<int>.filled(64, 0xFF)),
          key.publicKey65,
        ),
        isFalse,
      );
    });

    test('hex imza gidiş-dönüşü: signMsg (128 hex) → decode → doğrula', () {
      final data = _msg();
      final hex = key.signHex(data);
      expect(hex, hasLength(128));
      expect(hex, hex.toLowerCase());
      final sig = EcdsaP256.hexDecodeSignature(hex);
      expect(sig, hasLength(64));
      expect(EcdsaP256.verify(data, sig, key.publicKey65), isTrue);
      // büyük harf de kabul
      expect(EcdsaP256.hexDecodeSignature(hex.toUpperCase()), sig);
      // kısa yol
      expect(hexDecodeSignature(hex), sig);
    });
  });

  group('RFC 6979 A.2.5 (P-256, SHA-256, "sample") — kamuya açık vektör', () {
    // Bağımsız (pointycastle dışı) referans: RFC 6979 Ek A.2.5. Gerçek anahtar DEĞİL.
    final pub = fromHex(
      '04'
      '60FED4BA255A9D31C961EB74C6356D68C049B8923B61FA6CE669622E60F29FB6'
      '7903FE1008B8BC99A41AE9E95628BC64F2F1B20C2D7E9F5177A3C294D4462299',
    );
    final sig = fromHex(
      'EFD48B2AACB6A8FD1140DD9CD45E81D69D2C877B56AAF991C34D0EA84EAF3716'
      'F7CB1C942D657C41D436C7A1B6E29F65F3E900DBB9AFF4064DC4AB2F843ACDA8',
    );
    final message = Uint8List.fromList('sample'.codeUnits);

    test('standart imza kabul edilir', () {
      expect(EcdsaP256.verify(message, sig, pub), isTrue);
    });

    test('mesaj "sampl3" olursa reddedilir', () {
      expect(
        EcdsaP256.verify(Uint8List.fromList('sampl3'.codeUnits), sig, pub),
        isFalse,
      );
    });
  });

  group('public key çözme', () {
    test('geçerli anahtar çözülür', () {
      expect(() => EcdsaP256.decodePublicKey(key.publicKey65), returnsNormally);
      expect(() => EcdsaP256.decodePublicKey(key.publicKey64), returnsNormally);
    });

    test('toRawPublicKey 0x04 önekini atar, 64 baytı korur', () {
      expect(EcdsaP256.toRawPublicKey(key.publicKey65), key.publicKey64);
      expect(EcdsaP256.toRawPublicKey(key.publicKey64), key.publicKey64);
    });

    test('yanlış uzunluk/önek reddedilir', () {
      expect(
        () => EcdsaP256.decodePublicKey(Uint8List(63)),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => EcdsaP256.decodePublicKey(Uint8List(66)),
        throwsA(isA<BleMessageException>()),
      );
      final compressedLike = Uint8List.fromList(key.publicKey65)..[0] = 0x02;
      expect(
        () => EcdsaP256.decodePublicKey(compressedLike),
        throwsA(isA<BleMessageException>()),
      );
    });

    test('eğri üzerinde olmayan nokta reddedilir; verify false döner', () {
      final bad = Uint8List.fromList(key.publicKey65)
        ..[64] ^= 0x01; // Y değişti
      expect(
        () => EcdsaP256.decodePublicKey(bad),
        throwsA(isA<BleMessageException>()),
      );
      final data = _msg();
      expect(EcdsaP256.verify(data, key.sign(data), bad), isFalse);
    });

    test('alan dışı koordinat (X = 0xFF…FF ≥ p) reddedilir', () {
      final bad = Uint8List(65)..[0] = 0x04;
      for (var i = 1; i <= 32; i++) {
        bad[i] = 0xFF;
      }
      expect(
        () => EcdsaP256.decodePublicKey(bad),
        throwsA(isA<BleMessageException>()),
      );
    });

    test('tümü sıfır nokta (0,0) eğri üzerinde değil', () {
      final bad = Uint8List(65)..[0] = 0x04;
      expect(
        () => EcdsaP256.decodePublicKey(bad),
        throwsA(isA<BleMessageException>()),
      );
    });
  });

  group('hex yardımcıları', () {
    test('hexDecodeSignature: yanlış uzunluk ve geçersiz karakter', () {
      final ok = key.signHex(_msg());
      expect(
        () => EcdsaP256.hexDecodeSignature(ok.substring(0, 126)),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => EcdsaP256.hexDecodeSignature('${ok}00'),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => EcdsaP256.hexDecodeSignature('${ok.substring(0, 126)}zz'),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => EcdsaP256.hexDecodeSignature('0x${ok.substring(2)}'),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => EcdsaP256.hexDecodeSignature(''),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => EcdsaP256.hexDecodeSignature('abc'),
        throwsA(isA<BleMessageException>()),
      );
      // "+1"/"-1" gibi int.parse'ın kabul edeceği çiftler reddedilmeli
      expect(
        () => EcdsaP256.hexDecodeSignature(
          '+1${List<String>.filled(63, '00').join()}',
        ),
        throwsA(isA<BleMessageException>()),
      );
    });

    test('baştaki/sondaki boşluk kırpılır', () {
      final ok = key.signHex(_msg());
      expect(EcdsaP256.hexDecodeSignature('  $ok\n'), hasLength(64));
    });

    test('hexDecodePublicKey: 130 karakter → 65 bayt', () {
      final hex = toHex(key.publicKey65);
      expect(hex, hasLength(130));
      expect(EcdsaP256.hexDecodePublicKey(hex), key.publicKey65);
      expect(
        () => EcdsaP256.hexDecodePublicKey(hex.substring(2)),
        throwsA(isA<BleMessageException>()),
      );
    });
  });
}
