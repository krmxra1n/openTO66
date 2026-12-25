/// Dijital anahtar kurulumunun bilinen riskleri.
///
/// Sunucu adımları gerçek hesapla denendi; telefonun araçla el sıkışması
/// doğrulanmadı. Kimlikler onay kümesinde kullanılır ve değişmez: adlarındaki
/// `unverified` ilk yazıldıkları günden kalmadır, güncel durum açıklamadadır.
/// Bu modül hiçbir riski kapatmaya veya atlatmaya çalışmaz.
library;

import 'provisioning_models.dart';

/// Blocker kimlikleri (onay kümelerinde kullanılır).
class BlockerIds {
  BlockerIds._();

  static const String signedData0x21 = 'signed_data_0x21_unverified';
  static const String thirdPartyBackendPermission =
      'third_party_backend_permission_unverified';
  static const String iosSecureEnclave = 'ios_secure_enclave_unverified';
  static const String phoneKeyInvalidatesOthers =
      'phone_key_invalidates_other_phones';
  static const String deviceIntegrity = 'device_integrity_not_bypassed';
  static const String endpointHost = 'endpoint_host_unverified';
  static const String certificateRequestSchema =
      'certificate_request_schema_unverified';
  static const String ownerKeyRelation = 'owner_key_relation_unverified';
  static const String sharedKeyProtocol = 'shared_key_protocol_unverified';

  /// ownerClaim aracı yeni sahiplik anahtarına bağlar; ayrı onay ister.
  static const String claimChangesOwnership =
      'claim_changes_ownership_relation';

  /// Dinamik: digitalKeyProvisioning bayrağı kapalı.
  static const String featureFlagDisabled = 'feature_flag_disabled';
}

class ProvisioningBlockers {
  ProvisioningBlockers._();

  /// 0x21 (userCertificateMsg) 183 baytlık kısa sertifika + 64 baytlık kuyruk.
  static const ProvisioningBlocker signedData0x21 = ProvisioningBlocker(
    id: BlockerIds.signedData0x21,
    title: '0x21 64 baytlık kuyruk DOĞRULANMADI',
    description:
        '0x21 uygulama mesajının son 64 baytlık kuyruğunun hangi anahtarla '
        've hangi veri üzerinde imzalandığı (signing key / signed data) '
        'DOĞRULANMADI. Saat için alınan sertifika gerçek araçta kabul edildi; '
        'telefonunkinin kabul edileceği garanti DEĞİLDİR.',
    severity: BlockerSeverity.critical,
  );

  static const ProvisioningBlocker
  thirdPartyBackendPermission = ProvisioningBlocker(
    id: BlockerIds.thirdPartyBackendPermission,
    title: 'Üretici sunucusu resmi olmayan istemciyi reddedebilir',
    description:
        'certificateCreate ve ownerClaim çağrıları gerçek hesapla denendi ve '
        'kabul edildi. Sunucunun verdiği açık bir izin yoktur; kabul haber '
        'verilmeden değişebilir. Reddedilirse atlatılmaz.',
    severity: BlockerSeverity.critical,
  );

  static const ProvisioningBlocker iosSecureEnclave = ProvisioningBlocker(
    id: BlockerIds.iosSecureEnclave,
    title: 'iPhone anahtarının araçla el sıkışması DOĞRULANMADI',
    description:
        'iPhone\'un Secure Enclave anahtarıyla Bluetooth el sıkışması gerçek '
        'araçta DOĞRULANMADI; Apple Watch\'ınki doğrulandı. Android\'deki '
        'anahtar dışarı çıkarılamadığı için iPhone\'a taşınamaz.',
    severity: BlockerSeverity.critical,
  );

  static const ProvisioningBlocker
  phoneKeyInvalidatesOthers = ProvisioningBlocker(
    id: BlockerIds.phoneKeyInvalidatesOthers,
    title: 'Yeni PhoneKey diğer telefonlardaki anahtarları GEÇERSİZ kılabilir',
    description:
        'Resmi uygulama string\'lerine göre bu telefonda yeni bir dijital '
        'anahtar (PhoneKey) oluşturmak, diğer telefonlardaki mevcut dijital '
        'anahtarları geçersiz kılabilir. Geri alınamayabilir. Devam etmek için '
        'AÇIK kullanıcı onayı şarttır. Gerekirse resmi uygulama anahtarının '
        'kaybedilebileceği kabul edilmelidir.',
    severity: BlockerSeverity.critical,
  );

  static const ProvisioningBlocker deviceIntegrity = ProvisioningBlocker(
    id: BlockerIds.deviceIntegrity,
    title: 'Cihaz bütünlüğü (Play Integrity) reddi ATLATILMAZ',
    description:
        'Root\'lu veya Google Mobil Hizmetleri (GMS) olmayan cihazlarda '
        'certificateCreate cihaz bütünlüğü denetimi nedeniyle başarısız '
        'olabilir. Bu denetim atlatılmaz, taklit edilmez; hata olduğu gibi '
        'kullanıcıya gösterilir. (Sunucunun bu denetimi gerçekten yaptığı da '
        'DOĞRULANMADI.)',
    severity: BlockerSeverity.warning,
  );

  static const ProvisioningBlocker endpointHost = ProvisioningBlocker(
    id: BlockerIds.endpointHost,
    title: 'Sertifika çağrıları resmi olarak belgelenmemiştir',
    description:
        'Adres ve yollar API dosyasından gelir. ownerClaim, certificateCreate '
        've certificateGet biçimleri gerçek hesapla denendi; haber verilmeden '
        'değişebilir.',
    severity: BlockerSeverity.warning,
  );

  static const ProvisioningBlocker certificateRequestSchema =
      ProvisioningBlocker(
        id: BlockerIds.certificateRequestSchema,
        title: 'Sunucu sertifika isteğini reddedebilir',
        description:
            'İstek biçimi: sorguda phonePublicKey, gövdede {vin, '
            'shortCertificateBase64, isOwnerCertificate:true}. Gerçek hesapla '
            'denendi, ancak sunucunun reddettiği de görüldü. Ret atlatılmaz; '
            'yalnızca açık onayla denenir.',
        severity: BlockerSeverity.critical,
      );

  static const ProvisioningBlocker ownerKeyRelation = ProvisioningBlocker(
    id: BlockerIds.ownerKeyRelation,
    title: 'Telefon anahtarı ile sahiplik anahtarı ayrıdır',
    description:
        'Telefon anahtarı PhoneKey, sahiplik anahtarı şasi numarası adıyla '
        'üretilir. ownerClaim ownerPublicKey, certificateCreate sorgusu '
        'phonePublicKey kullanır; kısa sertifikayı sahiplik anahtarı imzalar. '
        'Sunucu bu düzeni gerçek hesapla kabul etti.',
    severity: BlockerSeverity.warning,
  );

  static const ProvisioningBlocker sharedKeyProtocol = ProvisioningBlocker(
    id: BlockerIds.sharedKeyProtocol,
    title: 'Paylaşılan anahtar / QR yazılmadı',
    description:
        'Sunucu çağrıları ve 0x24/0x25 mesajlarının içeriği bilinmiyor. Bu '
        'uygulamada bulunmaz ve kurulumu engellemez.',
    severity: BlockerSeverity.warning,
  );

  /// ownerClaim adımına ÖZEL, ayrı açık onay gerektiren risk.
  /// Yalnızca `claimingOwnership` adımında onay aranır; diğer adımlar bu
  /// onayı istemez. Yine de listede her zaman görünür.
  static const ProvisioningBlocker claimChangesOwnership = ProvisioningBlocker(
    id: BlockerIds.claimChangesOwnership,
    title: 'Araç yeni sahiplik anahtarına bağlanacak',
    description:
        'Bu araç yeni sahiplik anahtarına bağlanacak; resmi uygulamanın BLE '
        'erişimi geçersiz olabilir, bu uygulamadan yeniden kurulabilir. '
        'Sahipliği değiştiren ownerClaim çağrısı geri dönüşü olmayabilen '
        'bir işlemdir; yalnızca ayrı ve güçlü açık onayla yapılır.',
    severity: BlockerSeverity.critical,
  );

  /// Bayrak kapalıyken dinamik olarak eklenen kayıt.
  static const ProvisioningBlocker featureFlagDisabled = ProvisioningBlocker(
    id: BlockerIds.featureFlagDisabled,
    title: 'Dijital anahtar kurulumu kapalı',
    description:
        'digitalKeyProvisioning bayrağı bu oturumda kapatılmış. Kapalıyken '
        'hiçbir adım başlamaz.',
    severity: BlockerSeverity.critical,
  );

  /// Tüm bilinen blocker'lar (dinamik bayrak kaydı hariç).
  static const List<ProvisioningBlocker> all = <ProvisioningBlocker>[
    signedData0x21,
    thirdPartyBackendPermission,
    iosSecureEnclave,
    phoneKeyInvalidatesOthers,
    deviceIntegrity,
    endpointHost,
    certificateRequestSchema,
    ownerKeyRelation,
    claimChangesOwnership,
    sharedKeyProtocol,
  ];

  /// Provisioning için platforma göre ilgili blocker'lar.
  /// iOS'ta Secure Enclave; Android'de cihaz bütünlüğü kaydı eklenir.
  static List<ProvisioningBlocker> forPlatform({required bool isIos}) {
    return <ProvisioningBlocker>[
      signedData0x21,
      thirdPartyBackendPermission,
      if (isIos) iosSecureEnclave else deviceIntegrity,
      phoneKeyInvalidatesOthers,
      endpointHost,
      certificateRequestSchema,
      ownerKeyRelation,
      claimChangesOwnership,
    ];
  }

  /// Verilen listede açık onay isteyen blocker kimlikleri.
  static Set<String> requiredAcknowledgements(
    Iterable<ProvisioningBlocker> blockers,
  ) {
    return <String>{
      for (final b in blockers)
        if (b.requiresAcknowledgement) b.id,
    };
  }
}
