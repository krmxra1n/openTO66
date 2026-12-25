/// 0x21–0x27 HLc payload'larının parse / encode işlemleri.
///
/// Kaynak: canlı HCI gözlemleri.
///
/// | Mesaj | Yön | Düzen |
/// |---|---|---|
/// | 0x21 | car→app | 65 B = `0x04 ‖ X ‖ Y` (SAM public key) |
/// | 0x22 | app→car | 74 B = 10 B challenge ‖ 64 B imza (imzalanan: challenge) |
/// | 0x22 | car→app | 80 B = 10 B challenge ‖ 6 B LE sayaç ‖ 64 B imza; imzalanan `[0:16]`, imza `[0x10:0x50]` |
/// | 0x23 | app→car | 82 B = 8 B cmdTime ‖ 10 B challenge ‖ 64 B imza; imzalanan `[0:18]`, imza `[18:82]` |
/// | 0x26 | car→app | 85 B = 15 B CarStatus ‖ 6 B LE sayaç ‖ 64 B imza; imzalanan `[0:21]`, imza `[0x15:0x55]` |
/// | 0x27 | iki yön | 10 B rastgele challenge |
///
/// cmdTime: `[komut, yıl_hi, yıl_lo, ay, gün, saat, dk, sn]`, yıl BIG-endian,
/// **UTC** (canlıda cihaz Europe/Istanbul +03 iken payload 18:00, yerel 21:00).
///
/// DOĞRULANMAYANLAR (kodda varsayılmamış / uydurulmamıştır):
///  * 0x24 `APP_USER_DELETEPAIR_MSG` ve 0x25 `APP_USER_CALIBRATE` için bu
///    build'de payload yolu YOKTUR → burada builder/parser da YOKTUR.
///  * 0x21 app→car (183 B kısa sertifika + 64 B kuyruk) kuyruğunun signing
///    key/signed data'sı doğrulanmadı → burada üretilmez; çağıran (digitalkey)
///    hazır baytları verir.
///
/// Bu dosya İMZALAMAZ: imza dışarıdan (secure_key modülü) gelir.
library;

import 'dart:math';
import 'dart:typed_data';

import '../core/app_config.dart';
import 'ble_errors.dart';
import 'car_status.dart';

/// Payload uzunlukları.
class BleMessageSizes {
  BleMessageSizes._();

  static const int challenge = 10;
  static const int signature = 64;
  static const int publicKey = 65;
  static const int counter = 6;
  static const int cmdTime = 8;
  static const int carStatus = CarStatus.length; // 15

  /// 0x22 app→car: challenge + imza.
  static const int signedChallengeToCar = challenge + signature; // 74

  /// 0x22 car→app: challenge + sayaç + imza.
  static const int signedChallengeFromCar =
      challenge + counter + signature; // 80

  /// 0x23: cmdTime + challenge + imza.
  static const int command = cmdTime + challenge + signature; // 82

  /// 0x23 imzalanan bölge: cmdTime + challenge.
  static const int commandSignedData = cmdTime + challenge; // 18

  /// 0x26: CarStatus + sayaç + imza.
  static const int carStatusMsg = carStatus + counter + signature; // 85

  /// 0x26 imzalanan bölge: CarStatus + sayaç.
  static const int carStatusSignedData = carStatus + counter; // 21
}

/// 0x22 car→app ayrıştırılmış hali.
class CarSignedChallenge {
  CarSignedChallenge({
    required this.signedData,
    required this.challenge,
    required this.counter,
    required this.signature,
  });

  /// İmzalanan bölge: payload `[0:16]` (challenge + sayaç).
  final Uint8List signedData;

  /// Aracın imzaladığı, bizim gönderdiğimiz 10 baytlık challenge (`[0:10]`).
  final Uint8List challenge;

  /// 6 bayt LE sayaç (`[10:16]`).
  final int counter;

  /// 64 bayt ham `r‖s` imza (`[0x10:0x50]`).
  final Uint8List signature;

  @override
  String toString() =>
      'CarSignedChallenge(len=${BleMessageSizes.signedChallengeFromCar})';
}

/// 0x26 car→app ayrıştırılmış hali. İmza DOĞRULANMAMIŞTIR; durum yalnızca
/// `CarStatusVerifier` (counter_guard.dart) onayından sonra kullanılmalıdır.
class CarStatusMessage {
  CarStatusMessage({
    required this.statusBytes,
    required this.counter,
    required this.signedData,
    required this.signature,
  });

  /// 15 bayt ham durum (`[0:15]`).
  final Uint8List statusBytes;

  /// 6 bayt LE artan sayaç (`[15:21]`).
  final int counter;

  /// İmzalanan bölge: payload `[0:21]`.
  final Uint8List signedData;

  /// 64 bayt ham `r‖s` imza (`[0x15:0x55]`).
  final Uint8List signature;

  /// DOĞRULANMAMIŞ durum nesnesi. Doğrulamadan önce kullanmayın.
  CarStatus get unverifiedStatus => CarStatus.fromBytes(statusBytes);

  @override
  String toString() => 'CarStatusMessage(len=${BleMessageSizes.carStatusMsg})';
}

// ---------------------------------------------------------------------------
// 0x21 car → app
// ---------------------------------------------------------------------------

/// 0x21 car→app: 65 baytlık `0x04`-önekli sıkıştırılmamış P-256 public key.
/// Uzunluk/önek biçimi burada, eğri üzerinde olup olmadığı `EcdsaP256`
/// tarafında denetlenir.
Uint8List parseCarPublicKey(Uint8List payload) {
  if (payload.length != BleMessageSizes.publicKey) {
    throw const BleMessageException('0x21 payload 65 bayt olmalı.');
  }
  if (payload[0] != 0x04) {
    throw const BleMessageException('0x21 public key 0x04 ile başlamalı.');
  }
  return Uint8List.fromList(payload);
}

// ---------------------------------------------------------------------------
// 0x22
// ---------------------------------------------------------------------------

/// 0x22 app→car: 10 B araç challenge'ı + 64 B imza (74 B).
/// İmzalanan veri = [challenge] (10 B); imza `payload[10:]`.
Uint8List buildSignedChallenge(Uint8List challenge, Uint8List signature) {
  _requireLength(challenge, BleMessageSizes.challenge, 'challenge');
  _requireLength(signature, BleMessageSizes.signature, 'imza');
  final out = Uint8List(BleMessageSizes.signedChallengeToCar);
  out.setRange(0, BleMessageSizes.challenge, challenge);
  out.setRange(BleMessageSizes.challenge, out.length, signature);
  return out;
}

/// 0x22 car→app (80 B): `signed=[0:16]`, `sig=[0x10:0x50]`.
CarSignedChallenge parseCarSignedChallenge(Uint8List payload) {
  if (payload.length != BleMessageSizes.signedChallengeFromCar) {
    throw const BleMessageException('0x22 (car→app) payload 80 bayt olmalı.');
  }
  const signedEnd = BleMessageSizes.challenge + BleMessageSizes.counter; // 0x10
  return CarSignedChallenge(
    signedData: Uint8List.fromList(payload.sublist(0, signedEnd)),
    challenge: Uint8List.fromList(
      payload.sublist(0, BleMessageSizes.challenge),
    ),
    counter: _readCounterLe(payload, BleMessageSizes.challenge),
    signature: Uint8List.fromList(
      payload.sublist(signedEnd, signedEnd + BleMessageSizes.signature),
    ),
  );
}

// ---------------------------------------------------------------------------
// 0x23 app → car
// ---------------------------------------------------------------------------

/// cmdTime (8 bayt): `[komut, yıl_hi, yıl_lo, ay, gün, saat, dk, sn]`.
/// Yıl BIG-endian, zaman **UTC**'ye çevrilir (`DateTime.toUtc()`).
///
/// [command] `CarCommand.supported` içinde olmalıdır — stop komutu yoktur ve
/// keyfi bayt gönderilemez.
Uint8List buildCmdTime(int command, DateTime time) {
  _requireSupportedCommand(command);
  final t = time.toUtc();
  if (t.year < 0 || t.year > 0xFFFF) {
    throw const BleMessageException('Yıl 16 bit aralığı dışında.');
  }
  return Uint8List.fromList(<int>[
    command,
    (t.year >> 8) & 0xFF,
    t.year & 0xFF,
    t.month,
    t.day,
    t.hour,
    t.minute,
    t.second,
  ]);
}

/// 0x23'te imzalanacak 18 bayt: cmdTime (8) ‖ araç challenge'ı (10).
/// Bu baytlar secure_key `signMsg`'e verilir; imza [buildCommand]'a girer.
Uint8List buildCommandSignedData(
  int command,
  DateTime time,
  Uint8List carChallenge,
) {
  _requireLength(carChallenge, BleMessageSizes.challenge, 'challenge');
  final out = Uint8List(BleMessageSizes.commandSignedData);
  out.setRange(0, BleMessageSizes.cmdTime, buildCmdTime(command, time));
  out.setRange(BleMessageSizes.cmdTime, out.length, carChallenge);
  return out;
}

/// 0x23 app→car (82 B): cmdTime ‖ challenge ‖ imza. [signature] 64 bayt ham
/// `r‖s` olmalı ve [buildCommandSignedData] çıktısı üzerinden DIŞARIDA atılmış
/// olmalıdır (burada imzalama yapılmaz).
Uint8List buildCommand({
  required int command,
  required DateTime time,
  required Uint8List carChallenge,
  required Uint8List signature,
}) {
  _requireLength(signature, BleMessageSizes.signature, 'imza');
  final signed = buildCommandSignedData(command, time, carChallenge);
  final out = Uint8List(BleMessageSizes.command);
  out.setRange(0, signed.length, signed);
  out.setRange(signed.length, out.length, signature);
  return out;
}

// ---------------------------------------------------------------------------
// 0x26 car → app
// ---------------------------------------------------------------------------

/// 0x26 car→app (85 B): `signed=[0:21]`, `sig=[0x15:0x55]`.
CarStatusMessage parseCarStatusMsg(Uint8List payload) {
  if (payload.length != BleMessageSizes.carStatusMsg) {
    throw const BleMessageException('0x26 payload 85 bayt olmalı.');
  }
  const signedEnd = BleMessageSizes.carStatusSignedData; // 0x15
  return CarStatusMessage(
    statusBytes: Uint8List.fromList(
      payload.sublist(0, BleMessageSizes.carStatus),
    ),
    counter: _readCounterLe(payload, BleMessageSizes.carStatus),
    signedData: Uint8List.fromList(payload.sublist(0, signedEnd)),
    signature: Uint8List.fromList(
      payload.sublist(signedEnd, signedEnd + BleMessageSizes.signature),
    ),
  );
}

// ---------------------------------------------------------------------------
// 0x27
// ---------------------------------------------------------------------------

/// 0x27 için 10 baytlık rastgele challenge üretir. Varsayılan kaynak
/// `Random.secure()`; testlerde deterministik bir [Random] verilebilir.
Uint8List randomChallenge10([Random? random]) {
  final r = random ?? Random.secure();
  final out = Uint8List(BleMessageSizes.challenge);
  for (var i = 0; i < out.length; i++) {
    out[i] = r.nextInt(256);
  }
  return out;
}

/// 0x27 car→app: 10 baytlık araç challenge'ı.
Uint8List parseCarChallenge(Uint8List payload) {
  _requireLength(payload, BleMessageSizes.challenge, '0x27 payload');
  return Uint8List.fromList(payload);
}

// ---------------------------------------------------------------------------
// Yardımcılar
// ---------------------------------------------------------------------------

void _requireLength(Uint8List data, int expected, String what) {
  if (data.length != expected) {
    throw BleMessageException('$what $expected bayt olmalı.');
  }
}

void _requireSupportedCommand(int command) {
  if (!CarCommand.supported.contains(command)) {
    throw BleMessageException(
      'Komut 0x${command.toRadixString(16)} desteklenmiyor '
      '(stop komutu yoktur).',
    );
  }
}

/// [offset]'ten başlayan 6 baytı küçük-endian tam sayıya çevirir.
int _readCounterLe(Uint8List data, int offset) {
  var v = 0;
  for (var i = BleMessageSizes.counter - 1; i >= 0; i--) {
    v = (v << 8) | data[offset + i];
  }
  return v;
}
