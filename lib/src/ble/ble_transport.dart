/// BLE taşıma soyutlaması — SAF ARAYÜZ.
///
/// Bu dosya hiçbir gerçek BLE paketine (flutter_reactive_ble vb.) bağımlı
/// DEĞİLDİR; protokol katmanı yalnızca bu arayüzü bilir. Gerçek implementasyon
/// `reactive_ble_transport.dart`, test implementasyonu `test/ble/support`
/// altındaki sahte taşımadır.
///
/// Sözleşme (güvenlik):
///  * Taşıma ASLA otomatik yeniden bağlanmaz, yazmayı yeniden denemez.
///  * Her yazma "Write Request" (cevaplı) olmalıdır — canlı HCI'da car→app
///    Notification, app→car Write Request/Response doğrulandı (Write Command
///    ve Indicate yok).
///  * Bir taşıma örneği aynı anda tek cihaza bağlıdır; bağlantı dışı çağrılar
///    [BleTransportException] fırlatır.
library;

import 'dart:typed_data';

import '../core/app_config.dart';

/// Smart Access servisindeki iki özel karakteristik.
enum SmartAccessChar {
  /// Ana komut/yazma. app HLc komutları ve ILc istekleri buraya
  /// yazılır; car→app HLc/ILc (0x21/0x22/0x27, 0x12 ACK) buradan bildirilir.
  command,

  /// SAM durum/ACK. 0x26 CarStatus ve ILc ACK'leri bunun üzerinden.
  status;

  /// Karakteristik UUID'si (API dosyasından).
  String get uuid => switch (this) {
    command => BleGatt.commandCharUuid,
    status => BleGatt.statusCharUuid,
  };
}

/// Bağlantı durumu.
enum BleLinkState { disconnected, connecting, connected }

/// Tarama sonucu. [name] cihaz adıdır (`namePrefix …`); [deviceId] platform
/// kimliğidir (Android MAC / iOS UUID) — log/ekranda açık yazılmamalıdır.
class BleScanResult {
  const BleScanResult({
    required this.deviceId,
    required this.name,
    required this.rssi,
  });

  final String deviceId;
  final String name;
  final int rssi;

  @override
  String toString() => 'BleScanResult(rssi=$rssi)';
}

/// Smart Access BLE taşıma arayüzü.
abstract class BleTransport {
  /// [devicePrefix] ile başlayan adlı cihazları tarar. Akış iptal edilince
  /// tarama durur. Zaman aşımını çağıran yönetir (`first.timeout(...)`).
  Stream<BleScanResult> scan({String? devicePrefix});

  /// [deviceId]'ye bağlanır; bağlanınca tamamlanır, [timeout] içinde
  /// bağlanamazsa [BleTransportException] fırlatır. Yeniden deneme YOK.
  Future<void> connect(
    String deviceId, {
    Duration timeout = const Duration(seconds: 15),
  });

  /// Bağlantı durumu değişimleri (yayın akışı).
  ///
  /// Kopmanın nedeni biliniyorsa önce hata olarak gelir
  /// ([BlePairingLostException]).
  Stream<BleLinkState> get linkState;

  /// GATT servis/karakteristik keşfi. Smart Access servisi veya iki
  /// karakteristik bulunamazsa [BleTransportException].
  Future<void> discoverServices();

  /// ATT MTU ister; UYGULANAN gerçek MTU'yu döndürür.
  /// (iOS'ta MTU pazarlığı yoktur; platform değeri döner.)
  Future<int> requestMtu(int mtu);

  /// [characteristic] bildirimlerine abone olur (CCCD'yi açar). Dönen akış
  /// bağlantı kopunca kapanır.
  Stream<Uint8List> subscribe(SmartAccessChar characteristic);

  /// [bytes]'ı "Write Request" (cevaplı yazma) ile yazar; cevap gelince
  /// tamamlanır. Başarısızlıkta [BleTransportException]; yeniden deneme YOK.
  Future<void> writeRequest(SmartAccessChar characteristic, Uint8List bytes);

  /// Bağlantıyı keser (idempotent).
  Future<void> disconnect();
}
