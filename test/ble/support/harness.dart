/// SADECE TEST İÇİN: SmartAccessController + sahte taşıma + sahte araç.
/// Hiçbir gerçek BLE/araç/anahtar yok; her şey sentetiktir.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/core/feature_flags.dart';
import 'package:opento66/src/ble/ble_transport.dart';
import 'package:opento66/src/ble/ilc.dart';
import 'package:opento66/src/ble/smart_access_controller.dart';

import 'fake_ble_transport.dart';
import 'protocol_vectors.dart';
import 'synthetic_keys.dart';

/// Testler gerçek süreyle çalışır: sınırlar yavaş bir bilgisayarda bile dolmaz.
/// Sürenin dolmasını bekleyen test yalnızca o sınırı kısaltır.
SmartAccessTimeouts testTimeouts({
  Duration handshake = const Duration(seconds: 10),
  Duration challenge = const Duration(seconds: 5),
  Duration ack = const Duration(seconds: 5),
}) => SmartAccessTimeouts(
  scan: const Duration(seconds: 10),
  connect: const Duration(seconds: 10),
  handshake: handshake,
  commandChallenge: challenge,
  commandAck: ack,
);

/// Olayların işlenmesi için kısa bekleme.
Future<void> settle([int ms = 40]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

/// Sabit araç challenge'ı (0x27, 10 bayt).
final Uint8List carChallenge = Uint8List.fromList(
  List<int>.generate(10, (i) => 0x30 + i),
);

/// Onaylı çağrı.
const CommandApproval fullApproval = CommandApproval(
  userConfirmed: true,
  safeConditionConfirmed: true,
);

/// Sentetik 247 baytlık 0x21 uygulama sertifikası (gerçek anahtar/sertifika değil).
Uint8List syntheticAppCertificate() =>
    Uint8List.fromList(List<int>.generate(247, (i) => (i * 37 + 11) & 0xFF));

class Harness {
  Harness({
    this.pinSam = true,
    this.provideCertificate = true,
    int mtu = BleGatt.attMtu,
    SmartAccessTimeouts? timeouts,
    Future<Uint8List> Function()? certificate,
    CommandSafetyCheck? safetyCheck,
    MessageSigner? signer,
  }) : fake = FakeBleTransport(mtu: mtu),
       sam = SyntheticKeyPair.fromLabel('sam'),
       app = SyntheticKeyPair.fromLabel('app') {
    controller = SmartAccessController(
      transport: fake,
      signer: signer ?? defaultSigner,
      flags: () => flags,
      samPublicKey: pinSam ? sam.publicKey65 : null,
      onSamPublicKeyLearned: learnedKeys.add,
      appCertificateProvider: provideCertificate
          ? (certificate ?? () async => syntheticAppCertificate())
          : null,
      safetyCheck: safetyCheck,
      timeouts: timeouts ?? testTimeouts(),
      clock: () => now,
    );
    controller.events.listen(events.add);
  }

  final bool pinSam;
  final bool provideCertificate;
  final FakeBleTransport fake;
  final SyntheticKeyPair sam;
  final SyntheticKeyPair app;
  late final SmartAccessController controller;

  FeatureFlags flags = const FeatureFlags(bleVehicleCommands: false);
  DateTime now = DateTime.utc(2026, 1, 15, 10, 30, 0);

  final List<SmartAccessEvent> events = <SmartAccessEvent>[];
  final List<Uint8List> learnedKeys = <Uint8List>[];
  final List<Uint8List> signedInputs = <Uint8List>[];

  /// Uygulama anahtarıyla (sentetik) imzalayan varsayılan imzalayıcı.
  Future<Uint8List> defaultSigner(Uint8List data) async {
    signedInputs.add(Uint8List.fromList(data));
    return app.sign(data);
  }

  void enableCommands() => flags = const FeatureFlags(bleVehicleCommands: true);

  /// Taşıma yazma sayısı (ACK'ler dahil).
  int get writeCount => fake.writes.length;

  /// [mark]'tan sonraki yazmalar.
  List<FakeWrite> writesSince(int mark) => fake.writes.sublist(mark);

  /// Komut karakteristiğine yazılan son komut-döngüsü yazmaları.
  List<FakeWrite> commandWritesSince(int mark) =>
      writesSince(mark)
          .where((w) => w.char == SmartAccessChar.command)
          .toList();

  /// Bağlanır ve resmî HCI kaydındaki el sıkışma sırasını sahte araçla yürütür:
  /// ILc 0x10 isteği → 0x21 iki blok + state 1/2 → 0x10 state=0 → araç 0x21 +
  /// ACK → araç 0x27 + 0x11 isteği → app 0x22 → app 0x27 + 0x11 isteği →
  /// araç 0x22 + app ACK → imzalı 0x26 + app ACK. `ready` olunca döner.
  Future<void> bringReady({int counter = 1, Uint8List? status}) async {
    final f = controller.connect();
    await settle();
    Uint8List? ownChallenge;
    final priorOnWrite = fake.onWrite;
    fake.onWrite = (w) {
      if (w.char != SmartAccessChar.command) {
        priorOnWrite?.call(w);
        return;
      }
      final b = w.bytes;
      if (b.isEmpty) {
        priorOnWrite?.call(w);
        return;
      }
      final cmd = b[0];
      if (cmd == BleMsg.userCertificateMsg && b.length >= 8) {
        final currentBlock = b[1];
        final totalBlocks = b[6] | (b[7] << 8);
        if (currentBlock < totalBlocks) {
          final dataLength = b[2] | (b[3] << 8);
          fake.emitRaw(
            SmartAccessChar.command,
            Uint8List.fromList(<int>[
              BleMsg.requestUserCertificate,
              IlcAckState.prePackReceived,
              dataLength & 0xFF,
              (dataLength >> 8) & 0xFF,
              totalBlocks & 0xFF,
              (totalBlocks >> 8) & 0xFF,
              0,
              0,
            ]),
          );
        } else {
          fake.emitRaw(
            SmartAccessChar.command,
            Uint8List.fromList(<int>[
              BleMsg.requestUserCertificate,
              IlcAckState.packComplete,
              0,
              0,
              0,
              0,
              0,
              0,
            ]),
          );
        }
      } else if (b.length == 8 &&
          cmd == BleMsg.requestUserCertificate &&
          b[1] == IlcAckState.firstPackWaiting) {
        fake.emitHlc(
          SmartAccessChar.command,
          BleMsg.userCertificateMsg,
          sam.publicKey65,
        );
      } else if (b.length == 8 &&
          cmd == BleMsg.requestUserCertificate &&
          b[1] == IlcAckState.packComplete) {
        fake.emitHlc(
          SmartAccessChar.command,
          BleMsg.randChallengeMsg,
          carChallenge,
        );
        fake.emitRaw(
          SmartAccessChar.command,
          Uint8List.fromList(<int>[
            BleMsg.requestSignedChallenge,
            IlcAckState.firstPackWaiting,
            0,
            0,
            1,
            0,
            0,
            0,
          ]),
        );
      } else if (cmd == BleMsg.signedChallengeMsg && b.length >= 8) {
        fake.emitRaw(
          SmartAccessChar.command,
          Uint8List.fromList(<int>[
            BleMsg.requestSignedChallenge,
            IlcAckState.packComplete,
            74,
            0,
            1,
            0,
            0,
            0,
          ]),
        );
      } else if (cmd == BleMsg.randChallengeMsg && b.length >= 18) {
        ownChallenge = Uint8List.fromList(b.sublist(8));
      } else if (b.length == 8 &&
          cmd == BleMsg.requestSignedChallenge &&
          b[1] == IlcAckState.firstPackWaiting &&
          ownChallenge != null) {
        fake.emitHlc(
          SmartAccessChar.command,
          BleMsg.signedChallengeMsg,
          buildCarSignedChallengePayload(
            sam,
            appChallenge: ownChallenge!,
            counter: 1,
          ),
        );
      } else if (b.length == 8 &&
          cmd == BleMsg.requestSignedChallenge &&
          b[2] == 80) {
        fake.emitHlc(
          SmartAccessChar.status,
          BleMsg.samAppStatusMsg,
          buildCarStatusPayload(sam, counter: counter, status: status),
        );
      }
      priorOnWrite?.call(w);
    };
    await settle();
    fake.emitRaw(
      SmartAccessChar.command,
      Uint8List.fromList(<int>[
        BleMsg.requestUserCertificate,
        IlcAckState.firstPackWaiting,
        0,
        0,
        1,
        0,
        0,
        0,
      ]),
    );
    await f;
    fake.onWrite = priorOnWrite;
  }

  /// Yalnız imzalayıcı hatasını sınayan testler için: 0x26 ile doğrudan
  /// `ready` yapar; el sıkışma challenge imzasını gerektirmez. Canlı akışın
  /// sırasını test etmez (bunun için [bringReady] kullanın).
  Future<void> bringReadyWithoutHandshake({
    int counter = 1,
    Uint8List? status,
  }) async {
    final f = controller.connect();
    await settle();
    fake.emitHlc(
      SmartAccessChar.status,
      BleMsg.samAppStatusMsg,
      buildCarStatusPayload(sam, counter: counter, status: status),
    );
    await f;
  }

  /// Sahte araç: ILc 0x13'e 0x27 ile, 0x23'e ILc 0x12 ACK'iyle yanıt verir.
  void enableCar({
    bool sendChallenge = true,
    bool sendAck = true,
    int ackLength = 82,
  }) {
    fake.onWrite = (w) {
      if (w.char != SmartAccessChar.command) return;
      if (w.bytes.length == 8 && w.bytes[0] == BleMsg.requestPermissionCmd) {
        if (sendChallenge) {
          fake.emitHlc(
            SmartAccessChar.command,
            BleMsg.randChallengeMsg,
            carChallenge,
          );
        }
      } else if (w.bytes[0] == BleMsg.appUserCmdMsg) {
        if (sendAck) {
          fake.emitRaw(
            SmartAccessChar.command,
            Uint8List.fromList(<int>[
              BleMsg.requestAppUserCmd,
              2,
              ackLength,
              0,
              1,
              0,
              0,
              0,
            ]),
          );
        }
      }
    };
  }

  Future<void> dispose() async {
    await controller.dispose();
    await fake.close();
  }
}
