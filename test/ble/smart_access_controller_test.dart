// SmartAccessController: bağlantı → el sıkışma → durum → komut döngüsü.
// Tamamen SENTETİK: sahte taşıma + sahte araç + sentetik anahtarlar. Canlı BLE YOK.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/ble/ble_errors.dart';
import 'package:opento66/src/ble/ble_transport.dart';
import 'package:opento66/src/ble/ecdsa.dart';
import 'package:opento66/src/ble/smart_access_controller.dart';

import 'support/harness.dart';
import 'support/protocol_vectors.dart';
import 'support/synthetic_keys.dart';

Uint8List _seq(int n, [int start = 0]) =>
    Uint8List.fromList(List<int>.generate(n, (i) => (start + i) & 0xFF));

Iterable<SmartAccessEvent> _ofType(Harness h, SmartAccessEventType t) =>
    h.events.where((e) => e.type == t);

/// Çağrıdan önce `controller.connect()` başlatılmış ve `settle()` edilmiş olmalı.
/// Resmî kayıttaki sertifika aktarımı + SAM anahtarı değişimini yürütür; app
/// 0x21 SAM anahtarını `ILc 0x10 state=2` ACK'iyle onaylamış olur.
Future<void> _driveHandshakeToSamKeyAck(Harness h) async {
  final cmd = SmartAccessChar.command;
  // Araç uygulama sertifikasını istiyor.
  h.fake.emitRaw(cmd, Uint8List.fromList(<int>[0x10, 0, 0, 0, 1, 0, 0, 0]));
  await settle(10);
  // 0x21 blok 1 alındı; araç sıradaki bloğu istiyor.
  h.fake.emitRaw(cmd, Uint8List.fromList(<int>[0x10, 1, 239, 0, 2, 0, 0, 0]));
  await settle(10);
  // Son blok alındı.
  h.fake.emitRaw(cmd, Uint8List.fromList(<int>[0x10, 2, 0, 0, 0, 0, 0, 0]));
  await settle(10);
  // App'in ILc 0x10 isteğine karşılık aracın SAM public key'i.
  h.fake.emitHlc(cmd, BleMsg.userCertificateMsg, h.sam.publicKey65);
  await settle(10);
}

/// Aracın 0x27 challenge'ı + ILc 0x11 isteği → app 0x22; aracın state=2 ACK'i
/// sonrası app kendi 0x27'sini + ILc 0x11(state=0,u32=0) isteğini yazar.
/// Aracın imzalı 0x22 yanıtı henüz gönderilmemiştir; app'in challenge'ını döner.
Future<Uint8List> _driveHandshakeToOwnChallenge(Harness h) async {
  await _driveHandshakeToSamKeyAck(h);
  final cmd = SmartAccessChar.command;
  h.fake.emitHlc(cmd, BleMsg.randChallengeMsg, _seq(10, 0x70));
  await settle(10);
  h.fake.emitRaw(cmd, Uint8List.fromList(<int>[0x11, 0, 0, 0, 1, 0, 0, 0]));
  await settle(10);
  h.fake.emitRaw(cmd, Uint8List.fromList(<int>[0x11, 2, 74, 0, 1, 0, 0, 0]));
  await settle(10);
  final w27 = h.fake.writes.lastWhere(
    (w) => w.bytes.length == 18 && w.bytes[0] == BleMsg.randChallengeMsg,
  );
  return Uint8List.fromList(w27.bytes.sublist(8));
}

void main() {
  late Harness h;
  tearDown(() => h.dispose());

  group('Bağlantı ve durum doğrulama', () {
    test('sabitlenmiş SAM anahtarı + imzalı ilk 0x26 → ready, ACK status karakteristiğine', () async {
      h = Harness();
      final received = <VerifiedCarStatus>[];
      h.controller.statusStream.listen(received.add);

      await h.bringReady(counter: 7);

      expect(h.controller.state, SmartAccessState.ready);
      expect(h.fake.scanCalls, 1);
      expect(h.fake.connectCalls, 1);
      expect(h.controller.lastStatus!.counter, 7);
      expect(received, hasLength(1));
      expect(received.single.status.canStart, 1);

      // ILc 0x14 PACK_COMPLETE ACK (len 85 = 0x55), mesajın geldiği karakteristiğe.
      final acks = h.fake.writes
          .where((w) => w.char == SmartAccessChar.status)
          .toList();
      expect(acks, hasLength(1));
      expect(acks.single.bytes, <int>[0x14, 2, 0x55, 0, 0, 0, 0, 0]);
    });

    test('kendisi taramaz: deviceId verilirse tarama yapılmaz', () async {
      h = Harness();
      final f = h.controller.connect(deviceId: 'verilen-cihaz');
      await settle();
      h.fake.emitHlc(
        SmartAccessChar.status,
        BleMsg.samAppStatusMsg,
        buildCarStatusPayload(h.sam, counter: 1),
      );
      await f;
      expect(h.fake.scanCalls, 0);
    });

    test('yanlış anahtarla imzalı 0x26 reddedilir → el sıkışma zaman aşımı, yeniden deneme YOK', () async {
      h = Harness(
        timeouts: testTimeouts(handshake: const Duration(seconds: 1)),
      );
      final rogue = SyntheticKeyPair.fromLabel('rogue');
      final f = h.controller.connect();
      final outcome = expectLater(f, throwsA(isA<HandshakeException>()));
      await settle();
      for (var i = 1; i <= 3; i++) {
        h.fake.emitHlc(
          SmartAccessChar.status,
          BleMsg.samAppStatusMsg,
          buildCarStatusPayload(rogue, counter: i),
        );
      }
      await outcome;

      expect(h.controller.state, SmartAccessState.failed);
      expect(h.controller.lastStatus, isNull);
      expect(_ofType(h, SmartAccessEventType.statusRejected), hasLength(3));
      // Reddedilen durumlara ACK YAZILMAZ; otomatik yeniden bağlanma/tarama YOK.
      expect(h.fake.writes, isEmpty);
      expect(h.fake.scanCalls, 1);
      expect(h.fake.connectCalls, 1);
      expect(h.fake.disconnectCalls, greaterThanOrEqualTo(1));
    });

    test(
      'replay: aynı sayaç tekrar gelirse kabul edilmez ve ACK yazılmaz',
      () async {
        h = Harness();
        await h.bringReady(counter: 10);
        final payload = buildCarStatusPayload(h.sam, counter: 10);
        h.fake.emitHlc(SmartAccessChar.status, BleMsg.samAppStatusMsg, payload);
        await settle();
        expect(h.controller.lastStatus!.counter, 10);
        expect(
          h.fake.writes.where((w) => w.char == SmartAccessChar.status),
          hasLength(1),
        );
        final rejected = _ofType(
          h,
          SmartAccessEventType.statusRejected,
        ).toList();
        expect(rejected, hasLength(1));
        expect(rejected.single.message, contains('counterNotIncreasing'));

        // Artan sayaç kabul edilir.
        h.fake.emitHlc(
          SmartAccessChar.status,
          BleMsg.samAppStatusMsg,
          buildCarStatusPayload(h.sam, counter: 11),
        );
        await settle();
        expect(h.controller.lastStatus!.counter, 11);
        expect(
          h.fake.writes.where((w) => w.char == SmartAccessChar.status),
          hasLength(2),
        );
      },
    );

    test('bozuk uzunlukta 0x26 → statusRejected, bağlantı bozulmaz', () async {
      h = Harness();
      await h.bringReady();
      h.fake.emitHlc(SmartAccessChar.status, BleMsg.samAppStatusMsg, _seq(84));
      await settle();
      expect(h.controller.state, SmartAccessState.ready);
      expect(
        _ofType(h, SmartAccessEventType.statusRejected).single.message,
        contains('malformed'),
      );
    });

    test('desteklenmeyen HLc (0x24) yok sayılır', () async {
      h = Harness();
      await h.bringReady();
      h.fake.emitRaw(
        SmartAccessChar.command,
        Uint8List.fromList(<int>[0x24, 1, 4, 0, 4, 0, 1, 0, 1, 2, 3, 4]),
      );
      await settle();
      expect(h.controller.state, SmartAccessState.ready);
      expect(_ofType(h, SmartAccessEventType.warning), isNotEmpty);
    });

    test('olay mesajları ham payload/imza açmaz', () async {
      h = Harness();
      await h.bringReady();
      h.fake.emitHlc(SmartAccessChar.status, BleMsg.samAppStatusMsg, _seq(84));
      await settle();
      for (final e in h.events) {
        expect(e.message, isNot(matches(RegExp(r'[0-9a-fA-F]{16,}'))));
      }
    });

    test('bağlantı hatası: yeniden deneme YOK, durum failed', () async {
      h = Harness();
      h.fake.failConnect = true;
      await expectLater(
        h.controller.connect(),
        throwsA(isA<BleTransportException>()),
      );
      expect(h.controller.state, SmartAccessState.failed);
      expect(h.fake.connectCalls, 1);
      expect(h.fake.scanCalls, 1);
      expect(h.fake.writes, isEmpty);
    });

    test('MTU çok düşükse (20) bağlantı açık hatayla başarısız', () async {
      h = Harness(mtu: 20);
      await expectLater(
        h.controller.connect(),
        throwsA(isA<BleTransportException>()),
      );
      expect(h.controller.state, SmartAccessState.failed);
    });

    test(
      'bağlantı kopması: durum disconnected, otomatik yeniden bağlanma YOK',
      () async {
        h = Harness()..enableCommands();
        await h.bringReady();
        h.fake.simulateLinkLoss();
        await settle();
        expect(h.controller.state, SmartAccessState.disconnected);
        await settle(100);
        expect(h.fake.connectCalls, 1);
        expect(h.fake.scanCalls, 1);
        await expectLater(
          h.controller.sendCommand(CarCommand.doorOpen, approval: fullApproval),
          throwsA(
            isA<CommandRejectedException>().having(
              (e) => e.reason,
              'reason',
              CommandRejection.notReady,
            ),
          ),
        );
      },
    );

    test('disconnect() taşımayı kapatır', () async {
      h = Harness();
      await h.bringReady();
      await h.controller.disconnect();
      expect(h.controller.state, SmartAccessState.disconnected);
      expect(h.fake.disconnectCalls, greaterThanOrEqualTo(1));
    });

    test('hazırken ikinci connect() StateError', () async {
      h = Harness();
      await h.bringReady();
      await expectLater(h.controller.connect(), throwsA(isA<StateError>()));
    });
  });

  group('SAM public key (0x21 car→app)', () {
    test(
      'ilk kullanımda öğrenilir, ILc 0x10 ACK yazılır, geri çağrı tetiklenir',
      () async {
        h = Harness(pinSam: false);
        expect(h.controller.hasSamPublicKey, isFalse);
        final f = h.controller.connect();
        await settle();

        h.fake.emitHlc(
          SmartAccessChar.command,
          BleMsg.userCertificateMsg,
          h.sam.publicKey65,
        );
        await settle();

        expect(h.controller.hasSamPublicKey, isTrue);
        expect(h.controller.samPublicKey, h.sam.publicKey65);
        expect(h.learnedKeys, hasLength(1));
        expect(h.learnedKeys.single, h.sam.publicKey65);
        expect(h.fake.writes.single.char, SmartAccessChar.command);
        expect(h.fake.writes.single.bytes, <int>[0x10, 2, 65, 0, 0, 0, 0, 0]);

        // Artık imzalı 0x26 doğrulanabilir → ready.
        h.fake.emitHlc(
          SmartAccessChar.status,
          BleMsg.samAppStatusMsg,
          buildCarStatusPayload(h.sam, counter: 1),
        );
        await f;
        expect(h.controller.state, SmartAccessState.ready);
      },
    );

    test(
      'anahtar öğrenilmeden gelen 0x26 doğrulanamaz ve yok sayılır',
      () async {
        h = Harness(
          pinSam: false,
          timeouts: testTimeouts(handshake: const Duration(seconds: 1)),
        );
        final f = h.controller.connect();
        final outcome = expectLater(f, throwsA(isA<HandshakeException>()));
        await settle();
        h.fake.emitHlc(
          SmartAccessChar.status,
          BleMsg.samAppStatusMsg,
          buildCarStatusPayload(h.sam, counter: 1),
        );
        await outcome;
        expect(h.controller.lastStatus, isNull);
        expect(h.fake.writes, isEmpty);
      },
    );

    test('sabitlenmiş anahtardan FARKLI anahtar → HandshakeException, bağlantı kapanır', () async {
      h = Harness();
      final rogue = SyntheticKeyPair.fromLabel('rogue');
      final f = h.controller.connect();
      final outcome = expectLater(f, throwsA(isA<HandshakeException>()));
      await settle();
      h.fake.emitHlc(
        SmartAccessChar.command,
        BleMsg.userCertificateMsg,
        rogue.publicKey65,
      );
      await outcome;
      expect(h.controller.state, SmartAccessState.failed);
      expect(h.controller.samPublicKey, h.sam.publicKey65); // sabit kaldı
      expect(h.learnedKeys, isEmpty);
      expect(h.fake.disconnectCalls, greaterThanOrEqualTo(1));
      expect(h.fake.writes, isEmpty); // ACK yazılmadı
    });

    test(
      'aynı anahtar tekrar gelirse kabul + ACK, geri çağrı tetiklenmez',
      () async {
        h = Harness();
        final f = h.controller.connect();
        await settle();
        h.fake.emitHlc(
          SmartAccessChar.command,
          BleMsg.userCertificateMsg,
          h.sam.publicKey65,
        );
        await settle();
        expect(h.learnedKeys, isEmpty);
        expect(h.fake.writes.single.bytes, <int>[0x10, 2, 65, 0, 0, 0, 0, 0]);
        h.fake.emitHlc(
          SmartAccessChar.status,
          BleMsg.samAppStatusMsg,
          buildCarStatusPayload(h.sam, counter: 1),
        );
        await f;
      },
    );

    test('eğri üzerinde olmayan anahtar kabul edilmez', () async {
      h = Harness(
        pinSam: false,
        timeouts: testTimeouts(handshake: const Duration(seconds: 1)),
      );
      final f = h.controller.connect();
      final outcome = expectLater(f, throwsA(isA<HandshakeException>()));
      await settle();
      final bad = Uint8List.fromList(h.sam.publicKey65)..[64] ^= 1;
      h.fake.emitHlc(SmartAccessChar.command, BleMsg.userCertificateMsg, bad);
      await outcome; // zaman aşımı: anahtar öğrenilmedi
      expect(h.controller.hasSamPublicKey, isFalse);
      expect(h.learnedKeys, isEmpty);
    });
  });

  group('Uygulama sertifikası (0x21 app→car) — resmî istek + akış denetimi', () {
    test('ILc 0x10 isteğinden önce yazılmaz; istekten sonra blok 1 → state=1 → blok 2 → state=2', () async {
      final cert = _seq(247, 9);
      h = Harness(certificate: () async => cert);
      final f = h.controller.connect();
      await settle();
      expect(h.fake.writes, isEmpty);

      h.fake.emitRaw(
        SmartAccessChar.command,
        Uint8List.fromList(<int>[0x10, 0, 0, 0, 1, 0, 0, 0]),
      );
      await settle();
      expect(h.fake.writes, hasLength(1));
      final w0 = h.fake.writes[0].bytes;
      expect(w0, hasLength(247));
      expect(w0.sublist(0, 8), <int>[0x21, 1, 0xEF, 0, 0xF7, 0, 2, 0]);
      expect(w0.sublist(8), cert.sublist(0, 239));

      // İlerleme gelmeden ikinci blok YAZILMAZ.
      await settle();
      expect(h.fake.writes, hasLength(1));
      h.fake.emitRaw(
        SmartAccessChar.command,
        Uint8List.fromList(<int>[0x10, 1, 0xEF, 0, 2, 0, 0, 0]),
      );
      await settle();
      expect(h.fake.writes, hasLength(2));
      final w1 = h.fake.writes[1].bytes;
      expect(w1, hasLength(16));
      expect(w1.sublist(0, 8), <int>[0x21, 2, 0x08, 0, 0xF7, 0, 2, 0]);
      expect(w1.sublist(8), cert.sublist(239));

      h.fake.emitRaw(
        SmartAccessChar.command,
        Uint8List.fromList(<int>[0x10, 2, 0, 0, 0, 0, 0, 0]),
      );
      await settle();
      expect(h.fake.writes, hasLength(3));
      // Sertifika tamamlanınca uygulama aracın SAM anahtarını ister.
      expect(h.fake.writes[2].bytes, <int>[0x10, 0, 0, 0, 1, 0, 0, 0]);

      h.fake.emitHlc(
        SmartAccessChar.status,
        BleMsg.samAppStatusMsg,
        buildCarStatusPayload(h.sam, counter: 1),
      );
      await f;
    });

    test(
      'daha küçük MTU (100) → her blok için ilerleme beklenir: 100 + 100 + 71',
      () async {
        final cert = _seq(247, 1);
        h = Harness(mtu: 100, certificate: () async => cert);
        final f = h.controller.connect();
        await settle();
        h.fake.emitRaw(
          SmartAccessChar.command,
          Uint8List.fromList(<int>[0x10, 0, 0, 0, 1, 0, 0, 0]),
        );
        await settle();
        expect(h.fake.writes.map((w) => w.bytes.length), <int>[100]);
        h.fake.emitRaw(
          SmartAccessChar.command,
          Uint8List.fromList(<int>[0x10, 1, 92, 0, 3, 0, 0, 0]),
        );
        await settle();
        expect(h.fake.writes.map((w) => w.bytes.length), <int>[100, 100]);
        h.fake.emitRaw(
          SmartAccessChar.command,
          Uint8List.fromList(<int>[0x10, 1, 92, 0, 3, 0, 0, 0]),
        );
        await settle();
        expect(h.fake.writes.map((w) => w.bytes.length), <int>[100, 100, 71]);
        h.fake.emitRaw(
          SmartAccessChar.command,
          Uint8List.fromList(<int>[0x10, 2, 0, 0, 0, 0, 0, 0]),
        );
        await settle();
        expect(h.fake.writes.map((w) => w.bytes.length), <int>[
          100,
          100,
          71,
          8,
        ]);
        h.fake.emitHlc(
          SmartAccessChar.status,
          BleMsg.samAppStatusMsg,
          buildCarStatusPayload(h.sam, counter: 1),
        );
        await f;
      },
    );

    test(
      'sağlayıcı yoksa 20 sn bekletmeden HandshakeException; hiç yazma yok',
      () async {
        h = Harness(provideCertificate: false);
        await expectLater(
          h.controller.connect(),
          throwsA(isA<HandshakeException>()),
        );
        expect(h.fake.writes, isEmpty);
        expect(h.controller.state, SmartAccessState.failed);
      },
    );

    test(
      'sertifika 247 bayt değilse gönderilmeden HandshakeException',
      () async {
        h = Harness(certificate: () async => _seq(246));
        await expectLater(
          h.controller.connect(),
          throwsA(isA<HandshakeException>()),
        );
        expect(h.fake.writes, isEmpty);
      },
    );
  });

  group('Araç challenge / 0x22 el sıkışması (resmî HCI sırası)', () {
    test('0x27 imza ATILMADAN beklenir; ILc 0x11 isteği → 0x22 → state=2 → kendi 0x27 + 0x11 isteği', () async {
      h = Harness();
      final f = h.controller.connect();
      await settle();
      await _driveHandshakeToSamKeyAck(h);
      final mark = h.writeCount;
      final signedMark = h.signedInputs.length;
      final carChal = _seq(10, 0x70);

      h.fake.emitHlc(SmartAccessChar.command, BleMsg.randChallengeMsg, carChal);
      await settle();
      // Yalnız 0x27 geldi: resmî uygulama da henüz imzalamaz.
      expect(h.writeCount, mark);
      expect(h.signedInputs, hasLength(signedMark));

      h.fake.emitRaw(
        SmartAccessChar.command,
        Uint8List.fromList(<int>[0x11, 0, 0, 0, 1, 0, 0, 0]),
      );
      await settle();
      expect(h.fake.writes, hasLength(mark + 1));
      final w22 = h.fake.writes[mark].bytes;
      expect(w22, hasLength(82));
      expect(w22.sublist(0, 8), <int>[0x22, 1, 74, 0, 74, 0, 1, 0]);
      expect(w22.sublist(8, 18), carChal);
      expect(
        EcdsaP256.verify(carChal, w22.sublist(18), h.app.publicKey65),
        isTrue,
      );

      // Araç 0x22'yi state=2 ile onaylamadan app kendi challenge'ını yazmaz.
      await settle();
      expect(h.fake.writes, hasLength(mark + 1));
      h.fake.emitRaw(
        SmartAccessChar.command,
        Uint8List.fromList(<int>[0x11, 2, 74, 0, 1, 0, 0, 0]),
      );
      await settle();
      expect(h.fake.writes, hasLength(mark + 3));
      final w27 = h.fake.writes[mark + 1].bytes;
      expect(w27, hasLength(18));
      expect(w27.sublist(0, 8), <int>[0x27, 1, 10, 0, 10, 0, 1, 0]);
      final ownChallenge = Uint8List.fromList(w27.sublist(8));
      // Resmî kayıt: app'in kendi ILc 0x11 isteğinde u32=0.
      expect(h.fake.writes[mark + 2].bytes, <int>[0x11, 0, 0, 0, 0, 0, 0, 0]);

      h.fake.emitHlc(
        SmartAccessChar.command,
        BleMsg.signedChallengeMsg,
        buildCarSignedChallengePayload(
          h.sam,
          appChallenge: ownChallenge,
          counter: 3,
        ),
      );
      await settle();
      expect(h.controller.carAuthenticated, isTrue);
      expect(_ofType(h, SmartAccessEventType.carAuthenticated), hasLength(1));
      expect(h.fake.writes[mark + 3].bytes, <int>[0x11, 2, 80, 0, 0, 0, 0, 0]);

      h.fake.emitHlc(
        SmartAccessChar.status,
        BleMsg.samAppStatusMsg,
        buildCarStatusPayload(h.sam, counter: 1),
      );
      await f;
      expect(h.controller.state, SmartAccessState.ready);
    });

    test('araç 0x22 imzası geçersiz → HandshakeException, ACK yok', () async {
      h = Harness();
      final rogue = SyntheticKeyPair.fromLabel('rogue');
      final f = h.controller.connect();
      final outcome = expectLater(f, throwsA(isA<HandshakeException>()));
      await settle();
      final own = await _driveHandshakeToOwnChallenge(h);
      final mark = h.writeCount;
      h.fake.emitHlc(
        SmartAccessChar.command,
        BleMsg.signedChallengeMsg,
        buildCarSignedChallengePayload(rogue, appChallenge: own, counter: 1),
      );
      await outcome;
      expect(h.controller.carAuthenticated, isFalse);
      expect(h.controller.state, SmartAccessState.failed);
      expect(h.writeCount, mark); // ret/ACK yok
    });

    test(
      'araç 0x22 yanıtı bizim challenge\'ımızı içermiyorsa reddedilir',
      () async {
        h = Harness();
        final f = h.controller.connect();
        final outcome = expectLater(f, throwsA(isA<HandshakeException>()));
        await settle();
        await _driveHandshakeToOwnChallenge(h);
        h.fake.emitHlc(
          SmartAccessChar.command,
          BleMsg.signedChallengeMsg,
          buildCarSignedChallengePayload(
            h.sam,
            appChallenge: _seq(10, 200),
            counter: 1,
          ),
        );
        await outcome;
        expect(h.controller.carAuthenticated, isFalse);
        expect(h.controller.state, SmartAccessState.failed);
      },
    );

    test('istenmemiş araç 0x22 yok sayılır', () async {
      h = Harness();
      await h.bringReady();
      final mark = h.writeCount;
      final authEvents = _ofType(
        h,
        SmartAccessEventType.carAuthenticated,
      ).length;
      h.fake.emitHlc(
        SmartAccessChar.command,
        BleMsg.signedChallengeMsg,
        buildCarSignedChallengePayload(
          h.sam,
          appChallenge: _seq(10),
          counter: 1,
        ),
      );
      await settle();
      expect(
        _ofType(h, SmartAccessEventType.carAuthenticated),
        hasLength(authEvents),
      );
      expect(h.writeCount, mark);
      expect(h.controller.state, SmartAccessState.ready);
    });

    test('hazır durumdayken (komut yokken) gelen 0x27 imzalanmaz', () async {
      h = Harness();
      await h.bringReady();
      final mark = h.writeCount;
      final signedMark = h.signedInputs.length;
      h.fake.emitHlc(
        SmartAccessChar.command,
        BleMsg.randChallengeMsg,
        _seq(10),
      );
      await settle();
      expect(h.writeCount, mark);
      expect(h.signedInputs, hasLength(signedMark));
    });
  });

  group('Tek tuş bağlantı (connectWithRetry)', () {
    test('geçici taşıma hatasında 3 kez dener, bekleme sürelerini uygular ve son hatayı fırlatır', () async {
      h = Harness();
      h.fake.failConnectTimes = 10;
      await expectLater(
        h.controller.connectWithRetry(
          retryDelays: const <Duration>[Duration.zero, Duration.zero],
        ),
        throwsA(isA<BleTransportException>()),
      );
      expect(h.fake.connectCalls, 3);
      expect(h.fake.scanCalls, 3);
      expect(h.controller.state, SmartAccessState.failed);
      final starts = h.events
          .where((e) => e.message.startsWith('Bağlantı denemesi'))
          .map((e) => e.message)
          .toList();
      expect(starts.where((m) => m.contains('başlatıldı')), hasLength(3));
      expect(starts.where((m) => m.contains('başarısız')), hasLength(2));
      expect(h.fake.writes, isEmpty);
    });

    test('bağlantı zaten kuruluysa çağrı akışı bozmaz', () async {
      h = Harness();
      await h.bringReady();
      await expectLater(
        h.controller.connectWithRetry(retryDelays: const <Duration>[]),
        throwsA(isA<StateError>()),
      );
      expect(h.controller.state, SmartAccessState.ready);
    });

    test('retryable olmayan sertifika hatasında tekrar yok', () async {
      h = Harness(provideCertificate: false);
      await expectLater(
        h.controller.connectWithRetry(retryDelays: const <Duration>[]),
        throwsA(isA<HandshakeException>()),
      );
      expect(h.fake.connectCalls, 1);
      expect(h.controller.state, SmartAccessState.failed);
    });

    test('el sıkışırken eşleşmenin silindiği anlaşılırsa neden korunur, '
        'yeniden denenmez', () async {
      h = Harness();
      final f = h.controller.connectWithRetry(retryDelays: const <Duration>[]);
      final result = expectLater(f, throwsA(isA<BlePairingLostException>()));
      for (
        var i = 0;
        i < 100 && h.controller.state != SmartAccessState.handshaking;
        i++
      ) {
        await settle(5);
      }
      h.fake.simulatePairingLost();
      await result;
      expect(h.fake.connectCalls, 1);
      expect(h.controller.state, SmartAccessState.failed);

      // Sonraki bağlantı eski nedeni taşımaz.
      final again = h.controller.connect();
      final dropped = expectLater(
        again,
        throwsA(
          isA<HandshakeException>().having((e) => e.retryable, 'r', isTrue),
        ),
      );
      for (
        var i = 0;
        i < 100 && h.controller.state != SmartAccessState.handshaking;
        i++
      ) {
        await settle(5);
      }
      h.fake.simulateLinkLoss();
      await dropped;
    });

    test('retryable taşıma hatası connectWithRetry ile ikinci denemede başarıya ulaşır', () async {
      h = Harness();
      h.fake.failConnectTimes = 1;
      final f = h.controller.connectWithRetry(
        retryDelays: const <Duration>[Duration.zero],
      );
      // İlk deneme transport.connect'te düşer; ikinci deneme handshaking'e gelir.
      for (
        var i = 0;
        i < 100 && h.controller.state != SmartAccessState.handshaking;
        i++
      ) {
        await settle(5);
      }
      expect(h.controller.state, SmartAccessState.handshaking);
      expect(h.fake.connectCalls, 2);
      // İkinci denemede resmî sırayı sürdür.
      await _driveHandshakeToSamKeyAck(h);
      h.fake.emitHlc(
        SmartAccessChar.command,
        BleMsg.randChallengeMsg,
        _seq(10, 0x70),
      );
      await settle(10);
      h.fake.emitRaw(
        SmartAccessChar.command,
        Uint8List.fromList(<int>[0x11, 0, 0, 0, 1, 0, 0, 0]),
      );
      await settle(10);
      h.fake.emitRaw(
        SmartAccessChar.command,
        Uint8List.fromList(<int>[0x11, 2, 74, 0, 1, 0, 0, 0]),
      );
      await settle(10);
      final own = Uint8List.fromList(
        h.fake.writes
            .lastWhere(
              (w) =>
                  w.bytes.length == 18 && w.bytes[0] == BleMsg.randChallengeMsg,
            )
            .bytes
            .sublist(8),
      );
      h.fake.emitHlc(
        SmartAccessChar.command,
        BleMsg.signedChallengeMsg,
        buildCarSignedChallengePayload(h.sam, appChallenge: own, counter: 1),
      );
      await settle(10);
      h.fake.emitHlc(
        SmartAccessChar.status,
        BleMsg.samAppStatusMsg,
        buildCarStatusPayload(h.sam, counter: 1),
      );
      await f;
      expect(h.controller.state, SmartAccessState.ready);
      expect(h.controller.carAuthenticated, isTrue);
    });
  });

  group('Resmî HCI el sıkışma dizisi (regresyon)', () {
    test('gönderilen çerçeveler canlı resmî kayıttaki sıra ve alanlarla aynı', () async {
      h = Harness();
      await h.bringReady();
      final w = h.fake.writes;
      expect(w, hasLength(9));
      expect(
        w.sublist(0, 8).every((e) => e.char == SmartAccessChar.command),
        isTrue,
      );
      expect(w[8].char, SmartAccessChar.status);

      // 0x21: 247 bayt, iki blok; resmî uygulama da Prepare/Execute long write
      // ile ilk bloğu (247 B değer) yazar, ikinci blok 16 B'dir.
      expect(w[0].bytes, hasLength(247));
      expect(w[0].bytes.sublist(0, 8), <int>[0x21, 1, 0xEF, 0, 0xF7, 0, 2, 0]);
      expect(w[1].bytes, hasLength(16));
      expect(w[1].bytes.sublist(0, 8), <int>[0x21, 2, 0x08, 0, 0xF7, 0, 2, 0]);
      expect(<int>[
        ...w[0].bytes.sublist(8),
        ...w[1].bytes.sublist(8),
      ], syntheticAppCertificate());

      // Sertifika tamamlandıktan sonra SAM anahtarı istenir ve ACK'lenir.
      expect(w[2].bytes, <int>[0x10, 0, 0, 0, 1, 0, 0, 0]);
      expect(w[3].bytes, <int>[0x10, 2, 65, 0, 0, 0, 0, 0]);

      // Araç 0x27'sine ILc 0x11 isteği gelince 0x22 imzalı yanıt yazılır.
      expect(w[4].bytes, hasLength(82));
      expect(w[4].bytes.sublist(0, 8), <int>[0x22, 1, 74, 0, 74, 0, 1, 0]);
      expect(w[4].bytes.sublist(8, 18), carChallenge);
      expect(
        EcdsaP256.verify(
          carChallenge,
          w[4].bytes.sublist(18),
          h.app.publicKey65,
        ),
        isTrue,
      );

      // App kendi 0x27 challenge'ını ve ILc 0x11 isteğini u32=0 ile yazar.
      expect(w[5].bytes, hasLength(18));
      expect(w[5].bytes.sublist(0, 8), <int>[0x27, 1, 10, 0, 10, 0, 1, 0]);
      expect(w[6].bytes, <int>[0x11, 0, 0, 0, 0, 0, 0, 0]);
      // Araç 0x22 yanıtı doğrulanınca 0x11 PACK_COMPLETE ACK'i.
      expect(w[7].bytes, <int>[0x11, 2, 80, 0, 0, 0, 0, 0]);
      // İmzalı 0x26 sonrası 0x14 PACK_COMPLETE ACK'i status karakteristiğine.
      expect(w[8].bytes, <int>[0x14, 2, 85, 0, 0, 0, 0, 0]);
      expect(h.controller.carAuthenticated, isTrue);
      expect(h.controller.state, SmartAccessState.ready);
    });

    test('zaman aşımından sonra yeni connect, eski el sıkışma görevinin hatasıyla bozulmaz', () async {
      const short = SmartAccessTimeouts(
        scan: Duration(seconds: 2),
        connect: Duration(seconds: 2),
        handshake: Duration(seconds: 1),
        commandChallenge: Duration(milliseconds: 150),
        commandAck: Duration(milliseconds: 150),
      );
      h = Harness(timeouts: short);
      final first = h.controller.connect();
      await expectLater(first, throwsA(isA<HandshakeException>()));
      await h.bringReady();
      expect(h.controller.state, SmartAccessState.ready);
      expect(h.controller.lastStatus, isNotNull);
    });
  });

  group('Komut döngüsü (0x13 → 0x27 → 0x23 → 0x12)', () {
    test('başarılı döngü: tam bayt dizileri, UTC cmdTime, geçerli imza', () async {
      h = Harness()..enableCommands();
      h.enableCar();
      await h.bringReady();
      final mark = h.writeCount;

      final result = await h.controller.sendCommand(
        CarCommand.doorClose,
        approval: fullApproval,
      );
      expect(result.command, CarCommand.doorClose);
      expect(h.controller.state, SmartAccessState.ready);

      final writes = h.commandWritesSince(mark);
      expect(writes, hasLength(2));

      // 1) app → ILc 0x13: 13 00 00 00 01 00 00 00
      expect(writes[0].bytes, <int>[0x13, 0, 0, 0, 1, 0, 0, 0]);

      // 2) app → HLc 0x23: 8 başlık + 82 payload = 90 bayt, tek blok
      final w = writes[1].bytes;
      expect(w, hasLength(90));
      expect(w.sublist(0, 8), <int>[0x23, 1, 82, 0, 82, 0, 1, 0]);
      final payload = w.sublist(8);
      // cmdTime: [cmd, yıl BE, ay, gün, saat, dk, sn] — UTC 2026-12-20 18:00:00
      expect(payload.sublist(0, 8), <int>[0x01, 0x07, 0xEA, 1, 15, 10, 30, 0]);
      // araç challenge'ı
      expect(payload.sublist(8, 18), carChallenge);
      // imza: payload[0:18] üzerinde, UYGULAMA anahtarıyla doğrulanır
      expect(
        EcdsaP256.verify(
          payload.sublist(0, 18),
          payload.sublist(18),
          h.app.publicKey65,
        ),
        isTrue,
      );
      // imzalayıcıya verilen veri tam bu 18 bayttı
      expect(h.signedInputs.last, payload.sublist(0, 18));
    });

    test('5 komutun hepsi uçtan uca gönderilir', () async {
      h = Harness()..enableCommands();
      h.enableCar();
      await h.bringReady();
      for (final c in CarCommand.supported) {
        final mark = h.writeCount;
        final r = await h.controller.sendCommand(c, approval: fullApproval);
        expect(r.command, c);
        final w23 = h.commandWritesSince(mark)[1].bytes;
        expect(w23[8], c); // cmdTime'ın ilk baytı komut
      }
    });

    test(
      'imzalayıcı hex (signMsg 128 karakter) döndürürse decode edilip yazılır',
      () async {
        final app = SyntheticKeyPair.fromLabel(
          'app',
        ); // Harness ile aynı sentetik anahtar
        h = Harness(signer: signerFromHex((data) async => app.signHex(data)))
          ..enableCommands();
        h.enableCar();
        await h.bringReady();
        final mark = h.writeCount;
        await h.controller.sendCommand(
          CarCommand.etgOpen,
          approval: fullApproval,
        );
        final w = h.commandWritesSince(mark)[1].bytes;
        expect(
          w,
          hasLength(90),
        ); // 8 başlık + 82 (ASCII hex DEĞİL, 64 bayt ham imza)
        expect(
          EcdsaP256.verify(w.sublist(8, 26), w.sublist(26), app.publicKey65),
          isTrue,
        );
      },
    );

    test(
      'araç challenge göndermezse: CommandFailed, yalnız 1 yazma, tekrar YOK',
      () async {
        h = Harness(
          timeouts: testTimeouts(challenge: const Duration(milliseconds: 150)),
        )..enableCommands();
        h.enableCar(sendChallenge: false);
        await h.bringReady();
        final mark = h.writeCount;
        final signedMark = h.signedInputs.length;
        await expectLater(
          h.controller.sendCommand(CarCommand.doorOpen, approval: fullApproval),
          throwsA(isA<CommandFailedException>()),
        );
        await settle(400); // olası gizli yeniden denemeyi yakalamak için bekle
        expect(h.writesSince(mark), hasLength(1));
        expect(h.signedInputs, hasLength(signedMark));
        expect(h.controller.state, SmartAccessState.ready);
      },
    );

    test('ACK gelmezse: CommandFailed (sonuç belirsiz), toplam 2 yazma, tekrar YOK', () async {
      h = Harness(
        timeouts: testTimeouts(ack: const Duration(milliseconds: 150)),
      )..enableCommands();
      h.enableCar(sendAck: false);
      await h.bringReady();
      final mark = h.writeCount;
      await expectLater(
        h.controller.sendCommand(CarCommand.doorOpen, approval: fullApproval),
        throwsA(
          isA<CommandFailedException>().having(
            (e) => e.message,
            'message',
            contains('BELİRSİZ'),
          ),
        ),
      );
      await settle(400);
      expect(
        h.commandWritesSince(mark),
        hasLength(2),
      ); // 0x13 + 0x23, başka yok
      expect(h.controller.state, SmartAccessState.ready);
    });

    test('beklenmeyen ACK içeriği (len 81) → CommandFailed', () async {
      h = Harness()..enableCommands();
      h.enableCar(ackLength: 81);
      await h.bringReady();
      await expectLater(
        h.controller.sendCommand(CarCommand.doorOpen, approval: fullApproval),
        throwsA(isA<CommandFailedException>()),
      );
    });

    test('imzalayıcı hata verirse 0x23 YAZILMAZ', () async {
      h = Harness(signer: (data) async => throw StateError('keystore yok'))
        ..enableCommands();
      h.enableCar();
      await h.bringReadyWithoutHandshake();
      final mark = h.writeCount;
      await expectLater(
        h.controller.sendCommand(CarCommand.doorOpen, approval: fullApproval),
        throwsA(isA<CommandFailedException>()),
      );
      final writes = h.commandWritesSince(mark);
      expect(writes, hasLength(1)); // yalnız ILc 0x13
      expect(writes.single.bytes[0], 0x13);
      expect(h.controller.state, SmartAccessState.ready);
    });

    test('imza 64 bayt değilse 0x23 YAZILMAZ', () async {
      h = Harness(signer: (data) async => Uint8List(63))..enableCommands();
      h.enableCar();
      await h.bringReadyWithoutHandshake();
      final mark = h.writeCount;
      await expectLater(
        h.controller.sendCommand(CarCommand.doorOpen, approval: fullApproval),
        throwsA(isA<CommandFailedException>()),
      );
      expect(h.commandWritesSince(mark), hasLength(1));
    });

    test(
      'başarısızlıktan sonra açık yeni çağrı çalışır (gizli durum kalmaz)',
      () async {
        h = Harness(
          timeouts: testTimeouts(challenge: const Duration(seconds: 1)),
        )..enableCommands();
        h.enableCar(sendChallenge: false);
        await h.bringReady();
        await expectLater(
          h.controller.sendCommand(CarCommand.doorOpen, approval: fullApproval),
          throwsA(isA<CommandFailedException>()),
        );
        h.enableCar(); // araç düzeldi; kullanıcı BİLİNÇLİ olarak yeniden dener
        final r = await h.controller.sendCommand(
          CarCommand.doorOpen,
          approval: fullApproval,
        );
        expect(r.command, CarCommand.doorOpen);
      },
    );

    test('bağlantı komut sırasında koparsa CommandFailed', () async {
      h = Harness()..enableCommands();
      h.enableCar(sendChallenge: false);
      await h.bringReady();
      final f = h.controller.sendCommand(
        CarCommand.doorOpen,
        approval: fullApproval,
      );
      final outcome = expectLater(f, throwsA(isA<CommandFailedException>()));
      await settle();
      h.fake.simulateLinkLoss();
      await outcome;
      expect(h.controller.state, SmartAccessState.disconnected);
    });
  });
}
