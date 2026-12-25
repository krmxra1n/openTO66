/// Doğrulanmış teknik sabitler.
///
/// Bu dosya tek doğruluk kaynağıdır (single source of truth). Uç adresleri,
/// OAuth parametreleri, BLE servis/karakteristik UUID'leri, GATT handle'ları,
/// mesaj tipleri ve komut kodları burada toplanır. Hiçbir modül bu değerleri
/// kendi içinde tekrar tanımlamamalıdır.
///
/// Sunucu bilgileri burada YOKTUR; kullanıcının eklediği API dosyasından okunur
/// (bkz. `api_profile.dart`).
library;

import 'api_profile.dart';

/// Giriş (OpenID Connect, PKCE S256) ayarları; değerler API dosyasından gelir.
class OAuthConfig {
  OAuthConfig._();

  static ApiProfile get _p => ApiProfile.require;

  static String get authorizeEndpoint => _p.authorizeEndpoint;
  static String get tokenEndpoint => _p.tokenEndpoint;
  static String get clientId => _p.clientId;
  static String get redirectUri => _p.redirectUri;
  static String get callbackScheme => _p.callbackScheme;
  static String get scope => _p.scope;
}

/// Sunucular; değerler API dosyasından gelir.
class ApiHosts {
  ApiHosts._();

  static ApiProfile get _p => ApiProfile.require;

  static String get vehicle => _p.vehicleHost;
  static String get navigation => _p.navigationHost;
  static String get support => _p.requireSupportHost;

  /// Klima gRPC (HTTP/2, server-streaming).
  static String get climateHost => _p.grpcHost;
  static int get climatePort => _p.grpcPort;
}

/// Sunucunun gönderdiği model kodları; API dosyası yoksa boş.
class VehicleModelCodes {
  VehicleModelCodes._();

  static String? get sedan => ApiProfile.active?.sedanCode;
  static List<String> get all => switch (ApiProfile.active) {
    final p? => [p.suvCode, p.sedanCode],
    null => const [],
  };
}

/// Servis yolları; değerler API dosyasından gelir.
class ApiPaths {
  ApiPaths._();

  static String _of(ApiPath p) => ApiProfile.require.path(p);

  static String get otaUpdate => _of(ApiPath.otaUpdate);
  static String get vehicleList => _of(ApiPath.vehicleList);
  static String get vehicleInfo => _of(ApiPath.vehicleInfo);
  static String get configuration => _of(ApiPath.configuration);
  static String get navVehicles => _of(ApiPath.navVehicles);
  static String get route => _of(ApiPath.route);

  /// Servis kartları; sonuna `/{VIN}` eklenir.
  static String get serviceCardsBase => _of(ApiPath.serviceCards);
  static String get supportTickets => _of(ApiPath.supportTickets);

  // Sürüş günlüğü (salt okunur). Tam yol: `$driveBase/{VIN}/{uç}`;
  // VIN servis katmanında URL-kodlanarak eklenir (bkz. DriveHistoryService).
  static String get driveBase => _of(ApiPath.driveBase);
  static String get driveOverviewWeekly => _of(ApiPath.driveWeekly);
  static String get driveOverviewMonthly => _of(ApiPath.driveMonthly);
  static String get driveOverviewAnnual => _of(ApiPath.driveAnnual);
  static String get driveJourneys => _of(ApiPath.driveJourneys);
  static String get driveInsights => _of(ApiPath.driveInsights);

  /// Eski navigasyon entegrasyon kayıtları (hesap bazlı; TÜM sürüşler DEĞİL).
  static String get navJourneysAll => _of(ApiPath.navJourneys);

  static String get grpcGetClimate => _of(ApiPath.climateStatus);
  static String get grpcSendClimate => _of(ApiPath.climateCommand);

  // Dijital anahtar sertifikası ve sahiplik.
  static String get listCertificates => _of(ApiPath.certificateList);
  static String get fetchCertificate => _of(ApiPath.certificateGet);
  static String get requestCertificate => _of(ApiPath.certificateCreate);
  static String get removeCertificate => _of(ApiPath.certificateDelete);
  static String get claimOwner => _of(ApiPath.ownerClaim);
  static String get publishPhoneRelation => _of(ApiPath.phoneRelation);
}

/// Sürüş günlüğü sayfalama sınırları (canlı test: limit=500 → 400,
/// varsayılan 10).
class DriveHistoryConfig {
  DriveHistoryConfig._();

  static const int pageLimit = 200;
  static const int maxRecords = 2000;
  static const int maxPages = 12;
}

/// Rota paylaşımı POST sabiti — resmi `source` alanı.
class RouteShareConfig {
  RouteShareConfig._();

  /// POST gövdesine eklenmesi istenen resmi kaynak etiketi.
  static String get source => ApiProfile.require.routeSource;

  /// İklim komutu sunucu tarafında kabul edilen sıcaklık aralığı (°C).
  /// Resmi uygulama aralığı ayrıca doğrulanmalı.
  static const double minTempC = 16;
  static const double maxTempC = 30;
}

/// Smart Access BLE GATT eşlemesi — canlı HCI ile doğrulandı.
class BleGatt {
  BleGatt._();

  /// Üreticiye özel kimlikler API dosyasından gelir.
  static ApiBluetooth get _p => ApiProfile.require.requireBluetooth;

  /// Tarama için cihaz adı öneki.
  static String get devicePrefix => _p.namePrefix;

  /// Üreticiye özel servis.
  static String get serviceUuid => _p.service;

  /// Ana komut/yazma karakteristiği (app HLc komutları; car→app HLc/ILc).
  /// Value handle 0x0034.
  static String get commandCharUuid => _p.command;

  /// SAM durum/ACK karakteristiği (0x26 CarStatus, ILc ACK). Value handle 0x0037.
  static String get statusCharUuid => _p.status;

  /// Standart Current Time Service / Current Time.
  static const String currentTimeServiceUuid =
      '00001805-0000-1000-8000-00805f9b34fb';
  static const String currentTimeCharUuid =
      '00002a2b-0000-1000-8000-00805f9b34fb';

  /// Device Information / Software Revision.
  static const String deviceInfoServiceUuid =
      '0000180a-0000-1000-8000-00805f9b34fb';
  static const String softwareRevisionCharUuid =
      '00002a28-0000-1000-8000-00805f9b34fb';

  /// ATT MTU (canlı doğrulandı). HLc payload blok boyutu = mtu - 8 = 239.
  static const int attMtu = 247;
  static const int hlcHeaderLength = 8;
  static const int hlcBlockPayload = attMtu - hlcHeaderLength; // 239
}

/// BLE mesaj tipleri.
///
/// Not: 0x12/0x13 isimleri yönü yansıtmaz; canlı döngü
/// (app 0x13 → car 0x27 → app 0x23 → car 0x12) esas alınmalıdır.
class BleMsg {
  BleMsg._();

  static const int requestUserCertificate = 0x10;
  static const int requestSignedChallenge = 0x11;
  static const int requestAppUserCmd = 0x12;
  static const int requestPermissionCmd = 0x13;
  static const int requestSamAppStatus = 0x14;

  static const int userCertificateMsg = 0x21; // HLc
  static const int signedChallengeMsg = 0x22; // HLc
  static const int appUserCmdMsg = 0x23; // HLc
  static const int appUserDeletePairMsg = 0x24; // builder bulunamadı
  static const int appUserCalibrate = 0x25; // builder bulunamadı
  static const int samAppStatusMsg = 0x26; // HLc (status karakteristiği)
  static const int randChallengeMsg = 0x27; // HLc

  /// Parser aralıkları: 0x10–0x1F ILc, 0x21–0x2F HLc.
  static bool isIlc(int id) => id >= 0x10 && id <= 0x1F;
  static bool isHlc(int id) => id >= 0x21 && id <= 0x2F;
}

/// Araç komutları. STOP KOMUTU YOKTUR — eklenmemelidir.
class CarCommand {
  CarCommand._();

  static const int doorClose = 0x01; // kilitle
  static const int doorOpen = 0x02; // kilit aç
  static const int etgOpen = 0x04; // bagaj aç
  static const int etgClose = 0x05; // bagaj kapat
  static const int carStart = 0x0E; // start/ready

  /// Desteklenen komut byte'ları. Stop bilinçli olarak yoktur.
  static const List<int> supported = [
    doorClose,
    doorOpen,
    etgOpen,
    etgClose,
    carStart,
  ];
}

/// Android Keystore alias şablonu ve kripto sözleşmesi sabitleri.
class SecureKeyContract {
  SecureKeyContract._();

  /// MethodChannel adı — resmi plugin ile aynı tutulur.
  static const String channel = 'smart_access_ble_package';

  /// EC eğri ve imza algoritması.
  static const String curve = 'secp256r1'; // P-256
  static const String signatureAlgorithm = 'SHA256withECDSA';

  /// Keystore alias: `opento66_key_<accountId>_<vin>`
  static String keystoreAlias(String accountId, String vin) =>
      'opento66_key_${accountId}_$vin';

  /// Ham ECDSA imza uzunluğu (r||s).
  static const int rawSignatureLength = 64;

  /// Sıkıştırılmamış public key uzunluğu (04||X||Y).
  static const int uncompressedPublicKeyLength = 65;
}
