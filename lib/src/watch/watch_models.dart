/// Telefon ile saat arasındaki mesajların telefon tarafı modelleri
/// (sözleşme: docs/SAAT.md).
///
/// 0 initialContext, 1 signOutContext, 2 jwt, 3 watchPublishPubKey,
/// 4 refreshDeviceInfo, 5 watchCertShared, 6 deleteCarData, 7 action1 …
/// 10 action4, 11 climate.
///
/// `action1..action4` ayrılmış numaralardır; bu modelde yalnızca taşınır, araç
/// komutuna çevrilmez.
library;

import 'package:flutter/foundation.dart';

import '../offline/offline_vault.dart' show WatchKeyRecord;

enum WatchMessageType {
  initialContext(0, 'initialContext'),
  signOutContext(1, 'signOutContext'),
  jwt(2, 'jwt'),
  watchPublishPubKey(3, 'watchPublishPubKey'),
  refreshDeviceInfo(4, 'refreshDeviceInfo'),
  watchCertShared(5, 'watchCertShared'),
  deleteCarData(6, 'deleteCarData'),
  action1(7, 'action1'),
  action2(8, 'action2'),
  action3(9, 'action3'),
  action4(10, 'action4'),
  climate(11, 'climate');

  const WatchMessageType(this.code, this.wireName);

  final int code;
  final String wireName;

  static WatchMessageType? tryParse(Object? raw) {
    if (raw is num && raw.isFinite) {
      final i = raw.toInt();
      for (final t in values) {
        if (t.code == i) return t;
      }
      return null;
    }
    if (raw is String) {
      final s = raw.trim();
      for (final t in values) {
        if (s == t.wireName || s == 'WatchCommunicationType.${t.wireName}') {
          return t;
        }
      }
    }
    return null;
  }

  bool get isUnverifiedAction =>
      this == action1 || this == action2 || this == action3 || this == action4;
}

/// Saatten gelen/giden mesaj zarfı. `jwtData` oturum, `vehicleData` araç özetidir.
///
/// `toString` token, sertifika veya public key DEĞERİ yazmaz.
@immutable
class WatchMessage {
  const WatchMessage({
    required this.type,
    this.pubKey,
    this.jwtData,
    this.vehicleData,
    this.certificateBase64,
    this.accountId,
    this.climate,
    this.bluetooth,
    this.keyInfo,
  });

  final WatchMessageType type;
  final String? pubKey;
  final Object? jwtData;
  final Object? vehicleData;
  final String? certificateBase64;
  final String? accountId;

  /// Saatten istek (`on`, `target`), telefondan durum
  /// (`on`, `target`, `pending`, `failed`).
  final Object? climate;

  /// Telefondan: aracın Bluetooth adı ve GATT kimlikleri (API dosyasındaki
  /// `bluetooth` bölümü). Saatin kodunda bu değerler yoktur.
  final Object? bluetooth;

  /// Saatten: anahtarının geçerlilik tarihleri (`issuedAtMs`, `expiresAtMs`);
  /// anahtarı yoksa boş. Sertifika veya anahtar değeri içermez.
  final Object? keyInfo;

  static WatchMessage? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final m = raw.cast<String, dynamic>();
    final type = WatchMessageType.tryParse(m['type'] ?? m['messageType']);
    if (type == null) return null;
    return WatchMessage(
      type: type,
      pubKey: _str(m['pubKey']),
      jwtData: m['jwtData'],
      vehicleData: m['vehicleData'],
      certificateBase64: _str(m['certificateBase64']),
      accountId: _str(m['accountId']),
      climate: m['climate'],
      bluetooth: m['bluetooth'],
      keyInfo: m['keyInfo'],
    );
  }

  static String? _str(Object? v) {
    if (v is String && v.trim().isNotEmpty) return v;
    return null;
  }

  /// Wire map: `type` sayısal enum değeridir. Parser isim biçimini de kabul
  /// eder (geriye/ileriye dönük uyumluluk için).
  ///
  /// `null` değerler her derinlikte çıkarılır: iOS'ta `NSNull` property-list
  /// türü değildir ve `WCSession` tek bir `null` yüzünden paketin tamamını
  /// reddeder. Saat tarafı eksik alanı zaten "bilinmiyor" sayar.
  Map<String, dynamic> toMap() => <String, dynamic>{
    'type': type.code,
    if (pubKey != null) 'pubKey': pubKey,
    if (jwtData != null) 'jwtData': _withoutNulls(jwtData),
    if (vehicleData != null) 'vehicleData': _withoutNulls(vehicleData),
    if (certificateBase64 != null) 'certificateBase64': certificateBase64,
    if (accountId != null) 'accountId': accountId,
    if (climate != null) 'climate': _withoutNulls(climate),
    if (bluetooth != null) 'bluetooth': _withoutNulls(bluetooth),
    if (keyInfo != null) 'keyInfo': _withoutNulls(keyInfo),
  };

  static Object? _withoutNulls(Object? v) => switch (v) {
    Map() => <String, dynamic>{
      for (final e in v.entries)
        if (e.value != null) '${e.key}': _withoutNulls(e.value),
    },
    List() => <dynamic>[
      for (final e in v)
        if (e != null) _withoutNulls(e),
    ],
    _ => v,
  };

  @override
  String toString() => 'WatchMessage(${type.wireName})';
}

/// Platformun saat desteği/erişilebilirlik anlık görüntüsü.
@immutable
class WatchCapabilities {
  const WatchCapabilities({
    this.supported = false,
    this.paired = false,
    this.reachable = false,
  });

  final bool supported;
  final bool paired;
  final bool reachable;

  bool get canUpdateContext => supported && paired;
  bool get canSendMessage => supported && paired && reachable;

  @override
  bool operator ==(Object other) =>
      other is WatchCapabilities &&
      other.supported == supported &&
      other.paired == paired &&
      other.reachable == reachable;

  @override
  int get hashCode => Object.hash(supported, paired, reachable);
}

/// Saat sertifikası paylaşımının kullanıcıya gösterilebilir aşamaları.
enum WatchSharePhase {
  idle,
  awaitingWatchKey,
  creatingCertificate,
  sharingCertificate,
  shared,
  failed,
}

/// Telefon tarafı watch oturumunun tam durumu.
@immutable
class WatchState {
  const WatchState({
    this.initialized = false,
    this.capabilities = const WatchCapabilities(),
    this.sharePhase = WatchSharePhase.idle,
    this.busy = false,
    this.key,
    this.notice,
    this.noticeId = 0,
  });

  final bool initialized;
  final WatchCapabilities capabilities;
  final WatchSharePhase sharePhase;
  final bool busy;

  /// Saatteki anahtarın bilinen geçerliliği; bilinmiyorsa `null`.
  final WatchKeyRecord? key;

  /// UI snackbar/notice metni; hakem id artınca yeni mesajdır.
  final String? notice;
  final int noticeId;

  bool get canUpdateContext => capabilities.canUpdateContext;
  bool get canSendMessage => capabilities.canSendMessage;

  WatchState copyWith({
    bool? initialized,
    WatchCapabilities? capabilities,
    WatchSharePhase? sharePhase,
    bool? busy,
    WatchKeyRecord? key,
    String? notice,
    int? noticeId,
  }) {
    return WatchState(
      initialized: initialized ?? this.initialized,
      capabilities: capabilities ?? this.capabilities,
      sharePhase: sharePhase ?? this.sharePhase,
      busy: busy ?? this.busy,
      key: key ?? this.key,
      notice: notice ?? this.notice,
      noticeId: noticeId ?? this.noticeId,
    );
  }
}

/// Saatten gelen public key doğrulaması: 65 bayt `04||X||Y` → 130 hex.
final RegExp _p256Hex = RegExp(r'^04[0-9a-f]{128}$');

bool isValidWatchPublicKeyHex(String? value) {
  if (value == null) return false;
  return _p256Hex.hasMatch(value.trim().toLowerCase());
}
