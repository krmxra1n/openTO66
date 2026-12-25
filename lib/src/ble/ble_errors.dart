/// Smart Access BLE protokol katmanı hata türleri.
///
/// GÜVENLİK: Hata mesajları ham payload, imza, anahtar, challenge, VIN veya cihaz
/// adresi İÇERMEZ. Gerekirse `mask.dart` içindeki `maskBytes` kullanılır.
library;

/// Protokol katmanındaki tüm hataların tabanı.
class BleProtocolException implements Exception {
  const BleProtocolException(this.message, {this.retryable = false});

  /// Türkçe, hassas veri içermeyen açıklama.
  final String message;

  /// Bağlantı düzeyinde geçici bir hata mı? Yalnız otomatik *bağlanma*
  /// denemeleri bunu kullanır; araç komutları asla otomatik tekrarlanmaz.
  final bool retryable;

  @override
  String toString() => '$runtimeType: $message';
}

/// HLc (8 bayt başlıklı, parçalı paket) çerçeveleme hatası.
///
/// Mesajlar, resmi uygulamadaki hata metinlerinin karşılığıdır:
/// "Length of claimed Data and actual data don't match", "Total Length is below
/// packet length", "ERROR: missing Packet before" vb.
class HlcException extends BleProtocolException {
  const HlcException(super.message);
}

/// ILc (sabit 8 bayt) mesaj hatası ("Illegal Argument, Message not 8 Bytes long").
class IlcException extends BleProtocolException {
  const IlcException(super.message);
}

/// 0x21–0x27 payload biçim/uzunluk hatası.
class BleMessageException extends BleProtocolException {
  const BleMessageException(super.message);
}

/// El sıkışma (handshake) aşamasında oluşan hata. Otomatik retry YOKTUR.
class HandshakeException extends BleProtocolException {
  const HandshakeException(super.message, {super.retryable});
}

/// Taşıma katmanı (tarama/bağlantı/keşif/MTU/yazma) hatası.
/// Geçici kabul edilir; yalnız bağlantı kurulumu sınırlı sayıda yeniden denenir.
class BleTransportException extends BleProtocolException {
  const BleTransportException(super.message, {super.retryable = true});
}

/// Araç, bu telefonun eşleşme kaydını silmiş. Telefondaki eşleşme de
/// kaldırılmadan yeniden denemek sonucu değiştirmez.
class BlePairingLostException extends BleTransportException {
  const BlePairingLostException()
    : super('Araç bu telefonun eşleşmesini silmiş.', retryable: false);
}

/// Komutun neden GÖNDERİLMEDİĞİNİ belirten sebepler.
enum CommandRejection {
  /// `FeatureFlags.bleVehicleCommands` kapalı.
  featureFlagDisabled,

  /// Çağrıda açık kullanıcı onayı / park-güvenli koşul teyidi yok.
  notApproved,

  /// Komut baytı `CarCommand.supported` içinde değil (stop komutu YOKTUR).
  unsupportedCommand,

  /// Bağlantı/el sıkışma tamamlanmadı (durum `ready` değil).
  notReady,

  /// Önceki komut henüz bitmedi ("Previous Command did not finish").
  busy,

  /// Doğrulanmış CarStatus yok ya da çok eski.
  staleStatus,

  /// `canStart` işaretine göre motor başlatılamaz (doğrulanmadı — fail-safe).
  engineNotStartable,

  /// Enjekte edilen güvenlik denetimi komutu reddetti.
  unsafeCondition,
}

/// Komut hiçbir bayt yazılmadan REDDEDİLDİ. Araca hiçbir şey gitmedi.
class CommandRejectedException extends BleProtocolException {
  const CommandRejectedException(this.reason, String message) : super(message);

  final CommandRejection reason;
}

/// Komut döngüsü başladıktan SONRA başarısız oldu (zaman aşımı, imza hatası,
/// beklenmeyen ACK vb.). Aracın komutu uygulayıp uygulamadığı BİLİNMEZ;
/// otomatik tekrar YOKTUR — kullanıcı CarStatus ile durumu doğrulamalıdır.
class CommandFailedException extends BleProtocolException {
  const CommandFailedException(super.message);
}
