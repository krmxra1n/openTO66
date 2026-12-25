/// 0x26 CarStatus için imza + artan sayaç koruması.
///
/// KURAL (0x26 CarStatus): "imza doğrulanmadan counter
/// güncellenmemeli" ve uygulamadaki "Signature of SAM_APP_STATUS_MSG couldn't
/// be verified or the counter wasn't higher" hatası. Bu nedenle bir CarStatus
/// ancak şu İKİ koşul birlikte sağlanırsa kabul edilir ve yayınlanır:
///   1. 64 bayt ham imza, SAM public key ile `payload[0:21]` üzerinde
///      SHA-256/ECDSA-P256 doğrulanır;
///   2. 6 bayt LE sayaç, son KABUL edilen sayaçtan KESİN büyüktür.
/// Sayaç YALNIZCA her iki koşul sağlandıktan sonra ilerletilir; reddedilen bir
/// mesaj korumanın durumunu değiştirmez.
///
/// Sınır (DOĞRULANMADI): oturumun İLK mesajı için karşılaştıracak önceki
/// sayaç yoktur; bu durumda geçerli imzalı herhangi bir sayaç kabul edilir.
/// Daha eski bir imzalı mesajın oturum başında tekrar oynatılması (replay)
/// yalnızca sayaç kalıcı saklanıp [CounterGuard.initial] ile verilirse
/// engellenir. Sayacın cihaz yeniden başlayınca sıfırlanıp sıfırlanmadığı
/// bilinmiyor.
library;

import 'dart:typed_data';

import 'ble_errors.dart';
import 'car_status.dart';
import 'ecdsa.dart';
import 'messages.dart';

/// Artan sayaç koruması.
class CounterGuard {
  CounterGuard({int? initial}) : _last = initial;

  int? _last;

  /// Son KABUL edilen sayaç (yoksa `null`).
  int? get lastAccepted => _last;

  /// [counter] kabul edilebilir mi (kesin artan)? Durumu DEĞİŞTİRMEZ.
  bool isFresh(int counter) => _last == null || counter > _last!;

  /// Sayacı ilerletir. Yalnızca imza doğrulandıktan SONRA çağrılmalıdır.
  /// Artmayan sayaçta [CounterGuardException].
  void commit(int counter) {
    if (!isFresh(counter)) {
      throw const CounterGuardException('Sayaç artmıyor.');
    }
    _last = counter;
  }

  /// Yeni oturum için sıfırlar (isteğe bağlı başlangıç değeri).
  void reset({int? initial}) => _last = initial;
}

/// Sayaç koruması ihlali.
class CounterGuardException extends BleProtocolException {
  const CounterGuardException(super.message);
}

/// 0x26 reddedilme nedeni.
enum CarStatusRejection {
  /// Uzunluk/biçim hatalı.
  malformed,

  /// İmza SAM public key ile doğrulanamadı.
  invalidSignature,

  /// İmza geçerli ama sayaç artmıyor (replay/eski mesaj).
  counterNotIncreasing,
}

/// [CarStatusVerifier.verify] sonucu.
class CarStatusVerdict {
  const CarStatusVerdict._({this.status, this.counter, this.rejection});

  const CarStatusVerdict.accepted(CarStatus status, int counter)
    : this._(status: status, counter: counter);

  const CarStatusVerdict.rejected(CarStatusRejection rejection)
    : this._(rejection: rejection);

  /// Yalnızca kabul edilince dolu.
  final CarStatus? status;

  /// Kabul edilen sayaç.
  final int? counter;

  /// Reddedildiyse nedeni.
  final CarStatusRejection? rejection;

  bool get isAccepted => status != null;
}

/// 0x26 mesajını doğrular; yalnızca doğrulanmış durumu döndürür.
class CarStatusVerifier {
  CarStatusVerifier({required Uint8List samPublicKey, CounterGuard? guard})
    : _samPublicKey = Uint8List.fromList(samPublicKey),
      guard = guard ?? CounterGuard() {
    // Anahtar biçimi/eğri denetimi (geçersizse hemen açık hata).
    EcdsaP256.decodePublicKey(_samPublicKey);
  }

  final Uint8List _samPublicKey;

  /// Sayaç koruması (dışarıdan paylaşılabilir/kalıcı başlatılabilir).
  final CounterGuard guard;

  /// 85 baytlık 0x26 payload'ını doğrular. Sıra: biçim → İMZA → sayaç → commit.
  CarStatusVerdict verify(Uint8List payload) {
    final CarStatusMessage msg;
    try {
      msg = parseCarStatusMsg(payload);
    } on BleMessageException {
      return const CarStatusVerdict.rejected(CarStatusRejection.malformed);
    }
    if (!EcdsaP256.verify(msg.signedData, msg.signature, _samPublicKey)) {
      return const CarStatusVerdict.rejected(
        CarStatusRejection.invalidSignature,
      );
    }
    if (!guard.isFresh(msg.counter)) {
      return const CarStatusVerdict.rejected(
        CarStatusRejection.counterNotIncreasing,
      );
    }
    guard.commit(msg.counter);
    return CarStatusVerdict.accepted(msg.unverifiedStatus, msg.counter);
  }
}
