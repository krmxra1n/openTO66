/// Dijital anahtar provisioning modelleri (UI-dışı iskelet).
///
/// GÜVENLİK KURALI: Bu modeller ham public key / sertifika / imza TAŞIMAZ.
/// Yalnızca `mask.dart` ile maskelenmiş özetler state'e girer.
library;

/// Provisioning durum makinesi adımları.
///
/// Resmi uygulama akışı: idle → generatingKey → gettingPublicKey →
/// pairingVehicle (opsiyonel BLE eşleştirme) → creatingOwnerCertificate (yerel
/// owner kısa sertifikası) → claimingOwnership (ownerClaim) →
/// creatingCertificate (sunucu certificateCreate + certificateGet) → done.
/// (Salt-okunur `probingCertificates` isteğe bağlı bir teşhis yoludur.)
/// `blocked` (kapı/onay/blocker nedeniyle ilerlenmedi) ve `error` (adım
/// çalıştı ama başarısız oldu) çıkış durumlarıdır.
enum ProvisioningStep {
  idle,
  generatingKey,
  gettingPublicKey,

  /// Araçla OS Bluetooth eşleştirmesi (VIN son 6 hane). Opsiyonel adım;
  /// sonraki sunucu adımlarını kilitli tutmaz.
  pairingVehicle,

  /// Salt-okunur sunucu sorgusu (certificateList/certificateGet); yazma yok.
  probingCertificates,

  /// Yerel owner kısa sertifikası: 119 baytlık gövde + 64 baytlık owner
  /// imzası (base64 244 karakter). Sunucu çağrısı YAPMAZ.
  creatingOwnerCertificate,

  /// Aracı sahiplik anahtarına bağlar: ownerClaim. GERİ DÖNÜŞÜ OLMAYABİLİR;
  /// ayrı ve güçlü açık onay gerektirir.
  claimingOwnership,

  /// Sunucu sertifikası: phone key için certificateCreate
  /// (`isOwnerCertificate:true` + owner kısa sertifikası), ardından
  /// certificateGet (`isOwner:true`) ile sertifikayı çekme.
  creatingCertificate,
  done,
  blocked,
  error,
}

/// Blocker/risk ciddiyeti.
enum BlockerSeverity {
  /// Bilgilendirme.
  info,

  /// Uyarı: kullanıcıya gösterilir, ayrıca onay gerektirmez.
  warning,

  /// Kritik: doğrulanmamış/geri alınamaz risk; açık kullanıcı onayı şart.
  critical,
}

/// Bilinen bir blocker/risk kaydı. Bu kayıtlar KAPATILMAYA ÇALIŞILMAZ;
/// yalnızca net biçimde gösterilir/raporlanır.
class ProvisioningBlocker {
  const ProvisioningBlocker({
    required this.id,
    required this.title,
    required this.description,
    required this.severity,
    this._requiresAcknowledgement,
  });

  /// Kararlı tanımlayıcı (onay kümesinde kullanılır).
  final String id;

  /// Kısa Türkçe başlık.
  final String title;

  /// Türkçe açıklama ("DOĞRULANMADI" olanlar açıkça işaretlidir).
  final String description;

  final BlockerSeverity severity;

  final bool? _requiresAcknowledgement;

  /// Kullanıcının, requestCertificate/claim öncesinde açıkça onaylaması gerekir mi?
  /// Varsayılan: yalnızca `critical` blocker'lar.
  bool get requiresAcknowledgement =>
      _requiresAcknowledgement ?? severity == BlockerSeverity.critical;

  @override
  String toString() => 'ProvisioningBlocker($id, ${severity.name})';
}

/// Sunucunun bir isteği reddetme türü (teşhis içindir; ATLATILMAZ).
enum ServerRejection {
  /// Ret yok.
  none,

  /// HTTP 401 — oturum/kimlik doğrulama geçersiz.
  unauthorized,

  /// HTTP 403 — yetki yok veya cihaz doğrulaması gerekmiş olabilir.
  forbidden,

  /// Sunucu mesajı cihaz bütünlüğü/doğrulama (attestation) isteğini işaret ediyor.
  /// Bu uygulama böyle bir belirteç ÜRETMEZ/TAKLİT ETMEZ; istek başarısız kalır.
  deviceVerification,
}

/// Provisioning durumu. Ham anahtar/sertifika İÇERMEZ.
class ProvisioningState {
  const ProvisioningState({
    this.step = ProvisioningStep.idle,
    this.completedSteps = const <ProvisioningStep>{},
    this.blockers = const <ProvisioningBlocker>[],
    this.message,
    this.blockedAt,
    this.awaitingConsentFor,
    this.phonePublicKeyMasked,
    this.ownerPublicKeyMasked,
    this.certificateResponseReceived = false,
    this.inProgress = false,
    this.lastHttpStatus,
    this.serverMessage,
    this.serverRejection = ServerRejection.none,
  });

  /// Şu anki / son çalışan adım (veya blocked/error/done).
  final ProvisioningStep step;

  /// Başarıyla tamamlanan adımlar (sıra denetimi için).
  final Set<ProvisioningStep> completedSteps;

  /// Kullanıcıya gösterilecek blocker/risk listesi.
  final List<ProvisioningBlocker> blockers;

  /// Son durum mesajı (Türkçe, hassas değer içermez).
  final String? message;

  /// `blocked` iken hangi adımda engellendiği.
  final ProvisioningStep? blockedAt;

  /// Onay bekleyen adım (onaysız çağrıda doldurulur; adım ilerlemez).
  final ProvisioningStep? awaitingConsentFor;

  /// Telefon anahtarının (`PhoneKey` alias'ı) MASKELİ özeti. Ham değer yok.
  final String? phonePublicKeyMasked;

  /// Araç owner anahtarının (VIN alias'ı) MASKELİ özeti. Ham değer yok.
  final String? ownerPublicKeyMasked;

  /// certificateGet'tan sertifika alındı mı (içerik state'e konmaz).
  final bool certificateResponseReceived;

  /// Bir adım şu anda yürütülüyor mu. [step] yalnızca son ele alınan adımı
  /// gösterir; adım bitince [inProgress] false olur ve sonraki adım açılır.
  final bool inProgress;

  /// Son sunucu hatasının HTTP durum kodu (hata yoksa/ağ hatasında null).
  final int? lastHttpStatus;

  /// Sunucunun hata gövdesinden TEMİZLENMİŞ kısa mesaj (VIN/token/kimlik/uzun
  /// veri maskeli, ≤160 karakter). Ham değer içermez.
  final String? serverMessage;

  /// Son sunucu hatasının ret türü ([ServerRejection.none] = ret değil).
  final ServerRejection serverRejection;

  ProvisioningState copyWith({
    ProvisioningStep? step,
    Set<ProvisioningStep>? completedSteps,
    List<ProvisioningBlocker>? blockers,
    String? message,
    bool clearMessage = false,
    ProvisioningStep? blockedAt,
    bool clearBlockedAt = false,
    ProvisioningStep? awaitingConsentFor,
    bool clearAwaitingConsent = false,
    String? phonePublicKeyMasked,
    String? ownerPublicKeyMasked,
    bool? certificateResponseReceived,
    bool? inProgress,
    int? lastHttpStatus,
    String? serverMessage,
    ServerRejection? serverRejection,
    bool clearServerInfo = false,
  }) {
    return ProvisioningState(
      step: step ?? this.step,
      completedSteps: completedSteps ?? this.completedSteps,
      blockers: blockers ?? this.blockers,
      message: clearMessage ? null : (message ?? this.message),
      blockedAt: clearBlockedAt ? null : (blockedAt ?? this.blockedAt),
      awaitingConsentFor: clearAwaitingConsent
          ? null
          : (awaitingConsentFor ?? this.awaitingConsentFor),
      phonePublicKeyMasked: phonePublicKeyMasked ?? this.phonePublicKeyMasked,
      ownerPublicKeyMasked: ownerPublicKeyMasked ?? this.ownerPublicKeyMasked,
      certificateResponseReceived:
          certificateResponseReceived ?? this.certificateResponseReceived,
      inProgress: inProgress ?? this.inProgress,
      lastHttpStatus: clearServerInfo
          ? null
          : (lastHttpStatus ?? this.lastHttpStatus),
      serverMessage: clearServerInfo
          ? null
          : (serverMessage ?? this.serverMessage),
      serverRejection: clearServerInfo
          ? ServerRejection.none
          : (serverRejection ?? this.serverRejection),
    );
  }

  @override
  String toString() =>
      'ProvisioningState(step=${step.name}, completed=${completedSteps.map((s) => s.name).toList()}, '
      'blockers=${blockers.map((b) => b.id).toList()})';
}
