/// 0x26 `SAM_APP_STATUS_MSG` içindeki 15 baytlık CarStatus.
///
/// Düzen: her alan 1 bayt, sırası aşağıdaki gibi. Belge: docs/BLUETOOTH.md.
///
/// ARAÇTA GÖZLENEN:
///  * kilit: 1 kilitli, 2 açık;
///  * bagaj: 0 kapalı, 1 açık;
///  * cam: 0 kapalı, 200 tam açık (ön sağ camda görüldü).
///
/// VARSAYIM: kapılarda 0 kapalı; `canStart`, `isInRange`, `canETGOpen`,
/// `canWindowOpenClose` ve `vehStat` değerlerinin anlamı bilinmiyor.
///
/// Bu yüzden telefon tarafı:
///  * ham 15 baytı her zaman saklar ([raw]);
///  * alanları ham bayt (int) olarak döndürür, yorumlamaz;
///  * hiçbir kararı bu alanlara bağlamaz. Tek istisna: `canStart == 0` ise
///    çalıştırma komutu gönderilmez (doğrulanmadı, güvenli tarafta kalınır).
library;

import 'dart:typed_data';

import 'ble_errors.dart';

/// 15 baytlık araç durumu.
class CarStatus {
  CarStatus._(this.raw);

  /// Bayt sayısı.
  static const int length = 15;

  /// 15 baytı alanlara çözer. Uzunluk 15 değilse [BleMessageException].
  factory CarStatus.fromBytes(Uint8List bytes) {
    if (bytes.length != length) {
      throw const BleMessageException('CarStatus 15 bayt olmalı.');
    }
    return CarStatus._(Uint8List.fromList(bytes));
  }

  /// Ham 15 bayt. Log/ekrana açık yazılmaz.
  final Uint8List raw;

  // --- Alanlar: hangisinin gözlendiği kütüphane başlığında yazar ---

  /// Bayt 0 — motor başlatılabilir mi? (doğrulanmadı; 0 = başlatılamaz varsayımı)
  int get canStart => raw[0];

  /// Bayt 1 — telefon araç menzilinde mi? (doğrulanmadı)
  int get isInRange => raw[1];

  /// Bayt 2 — kilit: 1 kilitli, 2 açık.
  int get vehLockState => raw[2];

  /// Bayt 3 — sürücü kapısı aralık/açık (doğrulanmadı).
  int get ajarDriver => raw[3];

  /// Bayt 4 — ön yolcu kapısı.
  int get ajarCoDriver => raw[4];

  /// Bayt 5 — arka sol kapı.
  int get ajarRearLeft => raw[5];

  /// Bayt 6 — arka sağ kapı.
  int get ajarRearRight => raw[6];

  /// Bayt 7 — bagaj kapağı: 0 kapalı, 1 açık.
  int get ajarTrunkLid => raw[7];

  /// Bayt 8 — ön sol cam: 0 kapalı, 200 tam açık (dört cam da aynı).
  int get windowFrontLeft => raw[8];

  /// Bayt 9 — ön sağ cam.
  int get windowFrontRight => raw[9];

  /// Bayt 10 — arka sol cam.
  int get windowRearLeft => raw[10];

  /// Bayt 11 — arka sağ cam.
  int get windowRearRight => raw[11];

  /// Bayt 12 — bagaj elektrikli açılabilir mi (ETG).
  int get canETGOpen => raw[12];

  /// Bayt 13 — cam aç/kapa yapılabilir mi.
  int get canWindowOpenClose => raw[13];

  /// Bayt 14 — araç durumu (enum adları çıkarılmadı).
  int get vehStat => raw[14];

  /// Alan adı → ham bayt (tanılama için; anlamları kütüphane başlığında).
  Map<String, int> get fields => <String, int>{
    'canStart': canStart,
    'isInRange': isInRange,
    'vehLockState': vehLockState,
    'ajarDriver': ajarDriver,
    'ajarCoDriver': ajarCoDriver,
    'ajarRearLeft': ajarRearLeft,
    'ajarRearRight': ajarRearRight,
    'ajarTrunkLid': ajarTrunkLid,
    'windowFrontLeft': windowFrontLeft,
    'windowFrontRight': windowFrontRight,
    'windowRearLeft': windowRearLeft,
    'windowRearRight': windowRearRight,
    'canETGOpen': canETGOpen,
    'canWindowOpenClose': canWindowOpenClose,
    'vehStat': vehStat,
  };

  @override
  bool operator ==(Object other) {
    if (other is! CarStatus) return false;
    for (var i = 0; i < length; i++) {
      if (raw[i] != other.raw[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(raw);

  /// Ham baytları AÇMAZ.
  @override
  String toString() => 'CarStatus(len=$length)';
}
