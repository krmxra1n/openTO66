// İmza + artan sayaç koruması testleri — SENTETİK veri.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/ble_errors.dart';
import 'package:opento66/src/ble/counter_guard.dart';

import 'support/protocol_vectors.dart';
import 'support/synthetic_keys.dart';

void main() {
  late SyntheticKeyPair sam;
  late SyntheticKeyPair rogue;

  setUpAll(() {
    sam = SyntheticKeyPair.fromLabel('sam');
    rogue = SyntheticKeyPair.fromLabel('rogue');
  });

  group('CounterGuard', () {
    test('başlangıçta her sayaç taze; commit ilerletir', () {
      final g = CounterGuard();
      expect(g.lastAccepted, isNull);
      expect(g.isFresh(0), isTrue);
      g.commit(5);
      expect(g.lastAccepted, 5);
      expect(g.isFresh(5), isFalse);
      expect(g.isFresh(4), isFalse);
      expect(g.isFresh(6), isTrue);
    });

    test('artmayan sayaç commit edilemez', () {
      final g = CounterGuard(initial: 10);
      expect(() => g.commit(10), throwsA(isA<CounterGuardException>()));
      expect(() => g.commit(3), throwsA(isA<CounterGuardException>()));
      expect(g.lastAccepted, 10);
    });

    test('reset', () {
      final g = CounterGuard(initial: 10)..reset();
      expect(g.lastAccepted, isNull);
      g.reset(initial: 7);
      expect(g.lastAccepted, 7);
    });
  });

  group('CarStatusVerifier', () {
    late CarStatusVerifier verifier;
    setUp(() => verifier = CarStatusVerifier(samPublicKey: sam.publicKey65));

    test('geçerli imza + ilk sayaç kabul edilir', () {
      final v = verifier.verify(buildCarStatusPayload(sam, counter: 100));
      expect(v.isAccepted, isTrue);
      expect(v.counter, 100);
      expect(v.status!.canStart, 1);
      expect(verifier.guard.lastAccepted, 100);
    });

    test('artan sayaçlar kabul edilir, atlamalara izin vardır', () {
      expect(
        verifier.verify(buildCarStatusPayload(sam, counter: 1)).isAccepted,
        isTrue,
      );
      expect(
        verifier.verify(buildCarStatusPayload(sam, counter: 2)).isAccepted,
        isTrue,
      );
      expect(
        verifier.verify(buildCarStatusPayload(sam, counter: 5000)).isAccepted,
        isTrue,
      );
      expect(verifier.guard.lastAccepted, 5000);
    });

    test('aynı mesajın tekrarı (replay) reddedilir, sayaç değişmez', () {
      final p = buildCarStatusPayload(sam, counter: 50);
      expect(verifier.verify(p).isAccepted, isTrue);
      final again = verifier.verify(p);
      expect(again.isAccepted, isFalse);
      expect(again.rejection, CarStatusRejection.counterNotIncreasing);
      expect(again.status, isNull);
      expect(verifier.guard.lastAccepted, 50);
    });

    test('daha eski sayaç (geçerli imza) reddedilir', () {
      verifier.verify(buildCarStatusPayload(sam, counter: 50));
      final old = verifier.verify(buildCarStatusPayload(sam, counter: 49));
      expect(old.rejection, CarStatusRejection.counterNotIncreasing);
      expect(verifier.guard.lastAccepted, 50);
    });

    test('yanlış anahtarla imzalı mesaj reddedilir ve sayacı İLERLETMEZ', () {
      verifier.verify(buildCarStatusPayload(sam, counter: 10));
      final forged = verifier.verify(
        buildCarStatusPayload(rogue, counter: 999),
      );
      expect(forged.isAccepted, isFalse);
      expect(forged.rejection, CarStatusRejection.invalidSignature);
      expect(
        verifier.guard.lastAccepted,
        10,
      ); // sahte yüksek sayaç kabul edilmedi
      // Meşru sonraki mesaj hâlâ kabul edilir.
      expect(
        verifier.verify(buildCarStatusPayload(sam, counter: 11)).isAccepted,
        isTrue,
      );
    });

    test('durum baytı kurcalanırsa imza geçersiz', () {
      final p = buildCarStatusPayload(sam, counter: 20);
      final bad = Uint8List.fromList(p)..[0] ^= 0x01;
      expect(
        verifier.verify(bad).rejection,
        CarStatusRejection.invalidSignature,
      );
      expect(verifier.guard.lastAccepted, isNull);
    });

    test('sayaç baytı kurcalanırsa imza geçersiz (sayaç imza kapsamında)', () {
      final p = buildCarStatusPayload(sam, counter: 20);
      final bad = Uint8List.fromList(p)..[15] ^= 0x40;
      expect(
        verifier.verify(bad).rejection,
        CarStatusRejection.invalidSignature,
      );
      expect(verifier.guard.lastAccepted, isNull);
    });

    test('imza baytı kurcalanırsa reddedilir', () {
      final p = buildCarStatusPayload(sam, counter: 20);
      final bad = Uint8List.fromList(p)..[60] ^= 0x01;
      expect(
        verifier.verify(bad).rejection,
        CarStatusRejection.invalidSignature,
      );
    });

    test('uzunluğu yanlış mesaj malformed', () {
      expect(
        verifier.verify(Uint8List(84)).rejection,
        CarStatusRejection.malformed,
      );
      expect(
        verifier.verify(Uint8List(0)).rejection,
        CarStatusRejection.malformed,
      );
      expect(verifier.guard.lastAccepted, isNull);
    });

    test('kalıcı başlangıç sayacı oturum başı eski mesajı engeller', () {
      final v = CarStatusVerifier(
        samPublicKey: sam.publicKey65,
        guard: CounterGuard(initial: 500),
      );
      expect(
        v.verify(buildCarStatusPayload(sam, counter: 500)).rejection,
        CarStatusRejection.counterNotIncreasing,
      );
      expect(
        v.verify(buildCarStatusPayload(sam, counter: 501)).isAccepted,
        isTrue,
      );
    });

    test('64 bayt X‖Y anahtarı da kabul edilir', () {
      final v = CarStatusVerifier(samPublicKey: sam.publicKey64);
      expect(
        v.verify(buildCarStatusPayload(sam, counter: 1)).isAccepted,
        isTrue,
      );
    });

    test('geçersiz SAM anahtarı kurulumda açık hata verir', () {
      final bad = Uint8List.fromList(sam.publicKey65)..[64] ^= 1;
      expect(
        () => CarStatusVerifier(samPublicKey: bad),
        throwsA(isA<BleMessageException>()),
      );
      expect(
        () => CarStatusVerifier(samPublicKey: Uint8List(10)),
        throwsA(isA<BleMessageException>()),
      );
    });
  });
}
