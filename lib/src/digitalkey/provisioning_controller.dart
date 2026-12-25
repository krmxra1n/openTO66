/// Dijital anahtar provisioning durum makinesi.
///
/// Resmi uygulamanın canlı davranışı: iki ayrı anahtar çifti kullanılır.
///   - Telefon anahtarı: `getPublicKey(accountId, "PhoneKey")` (kalıcı cihaz/uygulama
///     anahtarı; `phonePublicKey` sorgusunda kullanılır).
///   - Owner anahtarı: `getPublicKey(accountId, <VIN>)` (araç başına; `ownerPublicKey`
///     ve owner kısa sertifikasının içindeki public key).
/// Akış: anahtarları hazırla → iki public key'i al → (opsiyonel) araçla BLE
/// eşleştir → 119B gövde + 64B owner imzasıyla YEREL owner kısa sertifikası →
/// ownerClaim (önce overwrite=false; OverwriteDetection'da ack'li true) →
/// phoneRelation ile telefon anahtarı ilişkisini yayınla/güncelle →
/// telefon anahtarı için certificateCreate (owner kısa sertifikası ile) →
/// timeToWaitBeforeFetch (+ küçük güvenlik payı) bekle → certificateGet
/// (isOwner=true). Telefon ilişkisi yayınlanmadan certificateCreate sunucuda
/// Failure(2) döner. Resmi uygulamada ayrı bir `isOwner:false`
/// certificateCreate çağrısı YOKTUR.
///
/// Güvenlik kuralları:
///   - `digitalKeyProvisioning` bayrağı kapalıysa HİÇBİR adım başlamaz.
///   - Her adım açık onay ister ([ProvisioningConsent.stepConfirmed]).
///   - creatingOwnerCertificate / claimingOwnership / creatingCertificate
///     öncesi tüm `critical` blocker'ların kimlikleri kullanıcı tarafından
///     açıkça onaylanmış olmalıdır; blocker listesi önce state'e konur.
///   - claimingOwnership AYRICA [BlockerIds.claimChangesOwnership] onayı ister.
///     Bu onay yoksa ownerClaim ÇAĞRILMAZ.
///   - Otomatik retry YOKTUR; Claim yalnızca resmi akıştaki tek
///     OverwriteDetection → true geçişini yapar. BLE eşleştirme opsiyoneldir ve
///     sonraki sunucu adımlarını kilitlemez.
///   - Blocker'lar (bkz. blockers.dart) kapatılmaya çalışılmaz, atlatılmaz.
///   - Ham public key / sertifika / imza loglanmaz; state'e yalnızca maskeli
///     özet ve uzunluk girer.
///
/// Secure key (keygen/getPublicKey/signMsg) fonksiyonları ENJEKTE edilir; bu
/// dosya secure_key modülünü import etmez. Ham anahtarlar ve kısa sertifika
/// yalnızca bu sınıfın özel alanında tutulur.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:convert/convert.dart' show hex;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/api_client.dart' show ApiException, ApiNetworkException;
import '../core/app_config.dart';
import '../core/mask.dart';
import '../secure_key/secure_key_models.dart';
import 'blockers.dart';
import 'certificate_dates.dart';
import 'certificate_service.dart';
import 'provisioning_models.dart';

/// secure_key `generateKeystore(accountId, vin)` karşılığı (enjekte).
typedef GenerateKeystoreFn = Future<bool> Function(
  String accountId,
  String vin,
);

/// secure_key `getPublicKey(accountId, vin)` karşılığı (enjekte). Beklenen çıktı:
/// 130 karakter küçük harf hex (04||X||Y). Telefon için `vin="PhoneKey"`,
/// owner için gerçek VIN verilir.
typedef GetPublicKeyFn = Future<String> Function(String accountId, String vin);

/// secure_key `signMsg(data, accountId, vin)` karşılığı (enjekte). Beklenen çıktı:
/// 128 karakter küçük harf hex (64 bayt r||s, SHA256withECDSA).
typedef SignMessageFn = Future<String> Function(
  Uint8List data,
  String accountId,
  String vin,
);

/// araçla BLE eşleştirme adımı (enjekte). Bağlantı kurulursa maskeli/güvenli
/// kısa mesaj döner; hata durumunda [VehiclePairingException] fırlatır.
typedef PairVehicleFn = Future<String> Function();

/// BLE eşleştirme hatası — kullanıcıya gösterilebilecek güvenli mesaj taşır.
class VehiclePairingException implements Exception {
  const VehiclePairingException(this.message);

  /// Ham cihaz kimliği/anahtar içermeyen kısa Türkçe mesaj.
  final String message;

  @override
  String toString() => 'VehiclePairingException($message)';
}

/// `timeToWaitBeforeFetch` beklemesi (testlerde sahte verilebilir).
typedef WaitFn = Future<void> Function(Duration duration);

/// UI'nin adım onayıyla birlikte gönderdiği blocker kimliklerini adıma göre
/// hazırlar.
///
/// Claim adımının kendi güvenlik onayı alındıktan sonra
/// `claimChangesOwnership` eklenir; diğer adımlarda bu kimlik eklenmez. Bu
/// yardımcı, Dart cascade (`..`) önceliğiyle claim onayının yanlışlıkla
/// silinmesini önler.
Set<String> acknowledgedBlockerIdsForStep({
  required ProvisioningStep step,
  required Iterable<String> requiredAcknowledgements,
}) {
  final ids = <String>{...requiredAcknowledgements};
  if (step == ProvisioningStep.claimingOwnership) {
    ids.add(BlockerIds.claimChangesOwnership);
  } else {
    ids.remove(BlockerIds.claimChangesOwnership);
  }
  return ids;
}

/// Bir adım için kullanıcı onayı.
class ProvisioningConsent {
  const ProvisioningConsent({
    this.stepConfirmed = false,
    this.acknowledgedBlockerIds = const <String>{},
  });

  /// Onaysız çağrı.
  static const ProvisioningConsent none = ProvisioningConsent();

  /// "Bu adımı çalıştır" açık onayı.
  final bool stepConfirmed;

  /// Kullanıcının açıkça onayladığı blocker/risk kimlikleri.
  final Set<String> acknowledgedBlockerIds;

  /// Verilen blocker'ların tümünü onaylanmış sayan yardımcı (UI onay
  /// diyaloğundan sonra kullanılır).
  factory ProvisioningConsent.acknowledgeAll(
    Iterable<ProvisioningBlocker> blockers,
  ) {
    return ProvisioningConsent(
      stepConfirmed: true,
      acknowledgedBlockerIds: <String>{for (final b in blockers) b.id},
    );
  }
}

class ProvisioningController extends StateNotifier<ProvisioningState> {
  ProvisioningController({
    required this._isEnabled,
    required this._accountId,
    required this._vin,
    required this._generateKeystore,
    required this._getPublicKey,
    required this._signMsg,
    required this._certificateService,
    this._pairVehicle,
    WaitFn? wait,
    DateTime Function()? now,
    bool isIos = false,
  }) : _wait = wait ?? ((d) => Future<void>.delayed(d)),
       _now = now ?? DateTime.now,
       super(
         ProvisioningState(
           blockers: ProvisioningBlockers.forPlatform(isIos: isIos),
         ),
       );

  final bool Function() _isEnabled;
  final String _accountId;
  final String _vin;
  final GenerateKeystoreFn _generateKeystore;
  final GetPublicKeyFn _getPublicKey;
  final SignMessageFn _signMsg;
  final CertificateService _certificateService;
  final PairVehicleFn? _pairVehicle;
  final WaitFn _wait;
  final DateTime Function() _now;

  /// Telefon ve owner anahtarları resmî uygulamada AYRI alias'lardır.
  /// Telefon anahtarı bu uygulamanın kalıcı cihaz anahtarıdır; native alias:
  /// `opento66_key_<accountId>_PhoneKey`. Owner anahtarı araç başına üretilir;
  /// native alias: `opento66_key_<accountId>_<VIN>`.
  static const String _phoneKeyVin = 'PhoneKey';

  // HAM değerler: state'e/log'a ASLA konmaz. Yalnızca maskeli özetler state'e
  // girer. Owner kısa sertifikası sunucuya gider; ham hali state'e konmaz.
  String? _phonePublicKey;
  String? _ownerPublicKey;
  String? _ownerShortCertificateBase64;
  String? _phoneShortCertificateBase64;
  String? _serverCertificateBase64;
  bool _busy = false;

  /// BLE 0x21 için sunucudan alınan tam sertifika (247 bayt; base64). Ham
  /// hali loglanmaz/gösterilmez; yalnızca BLE köprüsü kullanabilir.
  String? get serverCertificateBase64 => _serverCertificateBase64;

  /// Sunucunun ayrıca döndürdüğü kısa sertifika alanı (varsa). 0x21'in
  /// tamamı için [serverCertificateBase64] kullanılır.
  String? get serverShortCertificateBase64 => _phoneShortCertificateBase64;

  /// Telefon anahtarının public key'i. Gizli değildir; yalnızca yeni çekilen
  /// sertifikanın cihazdaki offline kopyasını doğru anahtara bağlamak için
  /// UI katmanına salt okunur olarak verilir.
  String? get phonePublicKey => _phonePublicKey;

  /// Yalnızca `claimingOwnership` adımında ayrıca onay istenen risk kimliği.
  static const Set<String> _claimOnlyBlockerIds = <String>{
    BlockerIds.claimChangesOwnership,
  };

  // ---- Adımlar -----------------------------------------------------------

  /// 1) Telefon (`PhoneKey`) ve araç owner (`VIN`) anahtarlarını hazırlar.
  ///
  /// Mevcut anahtar `keyExists`/`false` ile karşılanırsa EZİLMEZ; mevcut
  /// anahtar kullanılır. Böylece önceki owner ilişkisiyle uyum korunur.
  Future<void> generateKey({
    ProvisioningConsent consent = ProvisioningConsent.none,
  }) async {
    if (!_gate(ProvisioningStep.generatingKey, consent)) return;
    await _run(ProvisioningStep.generatingKey, () async {
      final phoneCreated = await _ensureKeystore(_phoneKeyVin);
      final ownerCreated = await _ensureKeystore(_vin);
      _complete(
        ProvisioningStep.generatingKey,
        'Telefon anahtarı (PhoneKey): ${phoneCreated ? 'üretildi' : 'mevcut'}; '
        'owner anahtarı (VIN alias): ${ownerCreated ? 'üretildi' : 'mevcut'}. '
        'Daha önce üretilmiş/mevcut anahtarlar ezilmedi.',
      );
    });
  }

  /// 2) Telefon ve owner public key'lerini ayrı ayrı alır. Beklenen: 130
  /// karakter hex (04||X||Y). Resmî uygulamada telefon anahtarı `PhoneKey`,
  /// owner anahtarı gerçek VIN alias'ıyla okunur.
  Future<void> getPublicKey({
    ProvisioningConsent consent = ProvisioningConsent.none,
  }) async {
    if (!_gate(
      ProvisioningStep.gettingPublicKey,
      consent,
      requires: ProvisioningStep.generatingKey,
    )) {
      return;
    }
    await _run(ProvisioningStep.gettingPublicKey, () async {
      final phone = (await _getPublicKey(
        _accountId,
        _phoneKeyVin,
      )).trim().toLowerCase();
      if (!_looksLikeUncompressedP256Hex(phone)) {
        _fail(
          'Telefon public key biçimi beklenen 130 karakterlik hex (04||X||Y) değil.',
        );
        return;
      }
      final owner = (await _getPublicKey(
        _accountId,
        _vin,
      )).trim().toLowerCase();
      if (!_looksLikeUncompressedP256Hex(owner)) {
        _fail(
          'Owner public key biçimi beklenen 130 karakterlik hex (04||X||Y) değil.',
        );
        return;
      }
      _phonePublicKey = phone;
      _ownerPublicKey = owner;
      state = state.copyWith(
        phonePublicKeyMasked: maskHex(phone),
        ownerPublicKeyMasked: maskHex(owner),
      );
      _complete(
        ProvisioningStep.gettingPublicKey,
        'Telefon ve owner public key alındı (maskeli); iki ayrı anahtar '
        'kullanılacak.',
      );
    });
  }

  /// 2b) Opsiyonel araçla BLE eşleştirmesi. VIN'in son 6 hanesi araç
  /// ekranındaki Bluetooth eşleştirme isteğine girilir. Başarısız olsa bile
  /// sonraki adımlar kilitlenmez; kullanıcı yeniden deneyebilir.
  Future<void> pairVehicle({
    ProvisioningConsent consent = ProvisioningConsent.none,
  }) async {
    if (!_gate(
      ProvisioningStep.pairingVehicle,
      consent,
      requires: ProvisioningStep.gettingPublicKey,
    )) {
      return;
    }
    final pair = _pairVehicle;
    if (pair == null) {
      _block(
        ProvisioningStep.pairingVehicle,
        'BLE eşleştirme köprüsü sağlanmadı; bu adım atlandı.',
      );
      return;
    }
    await _run(ProvisioningStep.pairingVehicle, () async {
      final message = await pair();
      _complete(ProvisioningStep.pairingVehicle, message);
    });
  }

  /// Mevcut anahtar varsa (keyExists veya false) ezmeden false döner; yeni
  /// üretildiyse true. Diğer hatalar yukarı iletilir.
  Future<bool> _ensureKeystore(String vin) async {
    try {
      return await _generateKeystore(_accountId, vin);
    } on SecureKeyException catch (e) {
      if (e.code == SecureKeyErrorCodes.keyExists) return false;
      rethrow;
    }
  }

  /// 3) YEREL owner kısa sertifikası: 119B gövde + 64B owner imzası = 183B.
  ///
  /// Resmî canlı yakalamadan çözülen biçim:
  ///   `0x01 ‖ accountId(16B UUID) ‖ VIN(17B ASCII) ‖
  ///    üretim(6B: dakika, saat, gün, ay, yıl_lo, yıl_hi) ‖
  ///    bitiş(6B, yıl+1) ‖ 8B yetki bayrağı(01 01 01 01 01 00 00 00) ‖
  ///    owner public key(65B)` → toplam 119B.
  /// İmza: `signMsg(gövde, accountId, VIN)` → 64B r||s; sertifikanın sonuna
  /// eklenir. Sertifika base64 (244 karakter) sunucu certificateCreate'ına
  /// `shortCertificateBase64` alanıyla gider. Bu adım SUNUCU ÇAĞRISI YAPMAZ.
  Future<void> createOwnerCertificate({
    ProvisioningConsent consent = ProvisioningConsent.none,
  }) async {
    if (!_gate(
      ProvisioningStep.creatingOwnerCertificate,
      consent,
      requires: ProvisioningStep.gettingPublicKey,
      requireBlockerAcks: true,
    )) {
      return;
    }
    final ownerKey = _ownerPublicKey;
    if (ownerKey == null) {
      _block(
        ProvisioningStep.creatingOwnerCertificate,
        'Owner public key bellekte yok; önce public key alın.',
      );
      return;
    }
    await _run(ProvisioningStep.creatingOwnerCertificate, () async {
      final Uint8List payload;
      try {
        payload = _buildOwnerShortCertificatePayload(ownerKey);
      } on FormatException catch (e) {
        _fail('Owner kısa sertifikası verisi hazırlanamadı: ${e.message}');
        return;
      }
      final signatureHex = (await _signMsg(
        Uint8List.fromList(payload),
        _accountId,
        _vin,
      )).trim().toLowerCase();
      if (!RegExp(r'^[0-9a-f]{128}$').hasMatch(signatureHex)) {
        _fail(
          'Owner imzası beklenen 128 karakter (64B r||s) hex değil; kısa '
          'sertifika oluşturulmadı.',
        );
        return;
      }
      final signature = hex.decode(signatureHex);
      final certificate = Uint8List.fromList(<int>[...payload, ...signature]);
      _ownerShortCertificateBase64 = base64Encode(certificate);
      _complete(
        ProvisioningStep.creatingOwnerCertificate,
        'Owner kısa sertifikası hazır: ${payload.length}B gövde + '
        '${signature.length}B owner imzası = ${certificate.length}B '
        '(base64 ${_ownerShortCertificateBase64!.length} karakter). '
        'Sunucu çağrısı yapılmadı; sonraki adım ownerClaim.',
      );
    });
  }

  /// Saat gibi ikincil bir anahtarın sertifikası için owner kısa sertifikası.
  ///
  /// Kurulumdaki kopya yalnızca bellektedir: uygulama yeniden açılınca, araç
  /// bilgisi yenilenince veya mevcut sertifika benimsenince bulunmaz. O zaman
  /// cihazdaki owner anahtarıyla yeniden imzalanır. SALT YERELDİR: anahtar
  /// ÜRETMEZ, sunucu çağrısı yapmaz, adım durumunu değiştirmez. Owner anahtarı
  /// yoksa veya imza alınamazsa null döner.
  ///
  /// [fresh] ise bellekteki kopya kullanılmaz, bugünün tarihiyle imzalanır.
  Future<String?> ownerShortCertificateForSharing({bool fresh = false}) async {
    final cached = _ownerShortCertificateBase64;
    if (!fresh && cached != null && _signedToday(cached)) return cached;
    try {
      final owner = (await _getPublicKey(
        _accountId,
        _vin,
      )).trim().toLowerCase();
      if (!_looksLikeUncompressedP256Hex(owner)) return null;
      final payload = _buildOwnerShortCertificatePayload(owner);
      final signature = (await _signMsg(
        Uint8List.fromList(payload),
        _accountId,
        _vin,
      )).trim().toLowerCase();
      if (!RegExp(r'^[0-9a-f]{128}$').hasMatch(signature)) return null;
      final certificate = base64Encode(<int>[
        ...payload,
        ...hex.decode(signature),
      ]);
      if (mounted) _ownerShortCertificateBase64 = certificate;
      return certificate;
    } on SecureKeyException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Uygulama haftalarca açık kalabilir; bellekteki kopyanın tarihi eskirse
  /// yenilenen sertifika da baştan eski olurdu.
  bool _signedToday(String shortCertificate) {
    final issued = CertificateDates.read(base64Decode(shortCertificate))
        ?.issuedAt;
    return issued == null ||
        _now().difference(issued).abs() < const Duration(days: 1);
  }

  /// Watch anahtarı için owner imzalı 183 baytlık kısa sertifikayı yerelde
  /// üretir (119 bayt gövde + 64 bayt owner imzası).
  ///
  /// Gövdenin ilk 54 baytlık başlığı (sürüm, accountId, VIN, geçerlilik, bayraklar)
  /// owner kısa sertifikasından aynen alınır; 54..<119 aralığında owner anahtarı
  /// yerine **watch public key** bulunur. İmza yine cihazdaki VIN owner
  /// anahtarıyla atılır. Sunucuya gitmez, yeni anahtar üretmez ve owner kısa
  /// sertifika önbelleğini değiştirmez.
  Future<String?> watchShortCertificateForSharing(
    String watchPublicKeyHex, {
    bool reuseOwnerHeader = true,
  }) async {
    final subject = watchPublicKeyHex.trim().toLowerCase();
    if (!_looksLikeUncompressedP256Hex(subject)) return null;
    try {
      final Uint8List payload;
      if (reuseOwnerHeader) {
        final ownerShort = await ownerShortCertificateForSharing();
        if (ownerShort == null) return null;
        final ownerShortBytes = base64Decode(ownerShort);
        if (ownerShortBytes.length != 183) return null;
        // Owner ve watch kısa sertifikaları aynı başlığı paylaşır; yalnız konu
        // anahtarı değiştiği için owner imzası yeniden hesaplanır.
        payload = Uint8List.fromList(<int>[
          ...ownerShortBytes.sublist(0, 54),
          ...hex.decode(subject),
        ]);
      } else {
        payload = _buildOwnerShortCertificatePayload(subject);
      }
      final signature = (await _signMsg(
        payload,
        _accountId,
        _vin,
      )).trim().toLowerCase();
      if (!RegExp(r'^[0-9a-f]{128}$').hasMatch(signature)) return null;
      return base64Encode(<int>[...payload, ...hex.decode(signature)]);
    } on SecureKeyException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// 4) Aracı kullanıcıya/sahiplik anahtarına bağlar: ownerClaim.
  ///
  /// GERİ DÖNÜŞÜ OLMAYABİLEN SAHİPLİK DEĞİŞİKLİĞİDİR. Yalnızca feature flag +
  /// adım onayı + tüm kritik blocker onayları + [BlockerIds.claimChangesOwnership]
  /// onayı varsa çağrılır.
  ///
  /// Resmî sıra: önce `overwritePhoneRelation=false` denenir. Sunucu
  /// `OverwriteDetection` dönerse AYNI adım/onay içinde bir kez `true` ile
  /// tekrarlanır. `RelationAlreadyExists` resmî akışta ilişkinin zaten var
  /// olduğunu gösterir ve ilerlemeyi engellemez. Başka hiçbir hata tekrarı
  /// yapılmaz; üçüncü çağrı yoktur.
  Future<void> claimOwnership({
    ProvisioningConsent consent = ProvisioningConsent.none,
  }) async {
    if (!_gate(
      ProvisioningStep.claimingOwnership,
      consent,
      requires: ProvisioningStep.creatingOwnerCertificate,
      requireBlockerAcks: true,
      extraRequiredBlockerIds: _claimOnlyBlockerIds,
    )) {
      return;
    }
    final ownerKey = _ownerPublicKey;
    if (ownerKey == null) {
      _block(
        ProvisioningStep.claimingOwnership,
        'Owner public key bellekte yok; önce public key alın.',
      );
      return;
    }
    await _run(ProvisioningStep.claimingOwnership, () async {
      final secrets = <String>[..._secrets, ownerKey];

      final first = await _claimOnce(
        ownerKey,
        overwrite: false,
        secrets: secrets,
      );
      if (first == null) return; // hata zaten state'e yazıldı
      if (first.isSuccess || first.enumName == 'RelationAlreadyExists') {
        state = state.copyWith(
          lastHttpStatus: 200,
          serverMessage: first.messageOrNull,
        );
        _complete(
          ProvisioningStep.claimingOwnership,
          '${first.summary} — sahiplik ilişkisi hazır '
          '(${first.enumName == 'RelationAlreadyExists' ? 'zaten vardı' : 'kuruldu'}'
          '); geri dönüşü olmayabilir.',
        );
        return;
      }
      if (first.enumName != 'OverwriteDetection') {
        _failServer(first.summary, first.failure!);
        return;
      }

      // Resmî akış: kullanıcı zaten claim adımı için ayrı ve güçlü onay verdi;
      // OverwriteDetection bu onay kapsamında tek kez true ile tekrarlanır.
      final second = await _claimOnce(
        ownerKey,
        overwrite: true,
        secrets: secrets,
      );
      if (second == null) return;
      if (!second.isSuccess && second.enumName != 'RelationAlreadyExists') {
        _failServer('${first.summary} → ${second.summary}', second.failure!);
        return;
      }
      state = state.copyWith(
        lastHttpStatus: 200,
        serverMessage: second.messageOrNull,
      );
      _complete(
        ProvisioningStep.claimingOwnership,
        '${first.enumName} algılandı; açık onayla overwritePhoneRelation=true '
        'ile tekrarlandı. ${second.summary} — sahiplik ilişkisi '
        '${second.enumName == 'RelationAlreadyExists' ? 'zaten vardı' : 'kuruldu'}; '
        'geri dönüşü olmayabilir.',
      );
    });
  }

  /// ownerClaim'ı resmî sorgu/gövde biçimiyle BİR kez çağırır. Hata
  /// durumunda state'e yazıp `null` döner; ağ/HTTP hatasında tekrar yoktur.
  Future<_StepResult?> _claimOnce(
    String ownerKey, {
    required bool overwrite,
    required List<String> secrets,
  }) async {
    final UnverifiedResponse response;
    try {
      response = await _certificateService.claimOwner(
        ownerPublicKey: ownerKey,
        vin: _vin,
        overwritePhoneRelation: overwrite,
      );
    } on ApiException catch (e) {
      final f = _classify(e, extraSecrets: secrets);
      _failServer(
        'ownerClaim (overwritePhoneRelation=$overwrite) başarısız — '
        '${f.text}',
        f,
      );
      return null;
    }
    final data = response.data;
    if (data == null) {
      final f = _ServerFailure(
        status: 200,
        message: null,
        rejection: ServerRejection.none,
        text:
            'ownerClaim (overwritePhoneRelation=$overwrite) — '
            'HTTP 200: boş yanıt',
      );
      _failServer(f.text, f);
      return null;
    }
    return _readStepResult(
      'ownerClaim (overwritePhoneRelation=$overwrite)',
      data,
      secrets: secrets,
    );
  }

  /// 5) Sunucu sertifikası: önce telefon ilişkisini yayınla, sonra
  /// certificateCreate.
  ///
  /// Sıra: phoneRelation (telefon anahtarı ilişkisini yayınlar/
  /// günceller; `Updated`/`Created`/`Success` başarı sayılır) →
  /// certificateCreate. Telefon ilişkisi yayınlanmadan certificateCreate
  /// sunucuda `Failure(2)` döner. Resmî gövde:
  /// `{vin, shortCertificateBase64, isOwnerCertificate:true}`;
  /// `shortCertificateBase64` yerel owner kısa sertifikasıdır. `Success` ise
  /// `timeToWaitBeforeFetch` (üst sınır 10 sn) + küçük güvenlik payı kadar
  /// beklenir ve certificateGet (`isOwner=true`) ile telefon sertifikası
  /// çekilir. Ayrı bir `isOwner:false` çağrısı YOKTUR. Ham sertifika
  /// state'e/log'a konmaz; yalnızca uzunluk gösterilir.
  Future<void> requestCertificate({
    ProvisioningConsent consent = ProvisioningConsent.none,
  }) async {
    if (!_gate(
      ProvisioningStep.creatingCertificate,
      consent,
      requires: ProvisioningStep.claimingOwnership,
      requireBlockerAcks: true,
    )) {
      return;
    }
    final phoneKey = _phonePublicKey;
    final ownerShortCert = _ownerShortCertificateBase64;
    if (phoneKey == null || ownerShortCert == null) {
      _block(
        ProvisioningStep.creatingCertificate,
        phoneKey == null
            ? 'Telefon public key bellekte yok; önce public key alın.'
            : 'Owner kısa sertifikası bellekte yok; önce owner kısa '
                  'sertifikasını oluşturun.',
      );
      return;
    }
    await _run(ProvisioningStep.creatingCertificate, () async {
      // certificateCreate'DEN ÖNCE telefon anahtarı ilişkisi yayınlanmalıdır;
      // aksi halde sunucu certificateCreate'te Failure(2) döndürür.
      final UnverifiedResponse relation;
      try {
        relation = await _certificateService.publishPhoneRelation(
          phonePublicKey: phoneKey,
        );
      } on ApiException catch (e) {
        final f = _classify(e);
        _failServer('Telefon ilişkisi güncellenemedi — ${f.text}', f);
        return;
      }
      final relationData = relation.data;
      if (relationData == null) {
        _failServer(
          'Telefon ilişkisi yanıtı alınamadı (HTTP 200 boş gövde).',
          _okNoBody,
        );
        return;
      }
      final relationResult = _readStepResult(
        'Telefon ilişkisi',
        relationData,
        successEnums: const <String>{'Success', 'Updated', 'Created'},
      );
      if (!relationResult.isSuccess) {
        _failServer(relationResult.summary, relationResult.failure!);
        return;
      }
      if (!mounted) return;
      state = state.copyWith(
        lastHttpStatus: 200,
        serverMessage: relationResult.messageOrNull,
      );

      final UnverifiedResponse created;
      try {
        created = await _certificateService.requestCertificate(
          phonePublicKey: phoneKey,
          requestBody: buildCertificateRequest(
            vin: _vin,
            shortCertificateBase64: ownerShortCert,
          ),
        );
      } on ApiException catch (e) {
        final f = _classify(e);
        _failServer('Sunucu sertifikası başarısız — ${f.text}', f);
        return;
      }
      final createData = created.data;
      if (createData == null) {
        _failServer(
          'Sunucu sertifikası yanıtı alınamadı (HTTP 200 boş gövde).',
          _okNoBody,
        );
        return;
      }
      final createResult = _readStepResult(
        'certificateCreate (telefon, owner kısa sertifikası, '
        'isOwnerCertificate=true)',
        createData,
      );
      if (!createResult.isSuccess) {
        _failServer(createResult.summary, createResult.failure!);
        return;
      }
      state = state.copyWith(
        lastHttpStatus: 200,
        serverMessage: createResult.messageOrNull,
      );

      // Başarı: sunucunun istediği süre kadar (üst sınırlı) bekle, sonra çek.
      // Sunucu saati ile cihaz saati arasındaki küçük farkı ve ağ gecikmesini
      // tolere etmek için kısa bir güvenlik payı eklenir.
      final wait = parseTimeToWaitBeforeFetch(
        createData['timeToWaitBeforeFetch'],
        now: _now(),
      );
      if (wait > Duration.zero) {
        await _wait(wait + certificateFetchSafetyMargin);
      }
      if (!mounted) return;

      final UnverifiedResponse fetched;
      try {
        fetched = await _certificateService.fetchCertificate(
          vin: _vin,
          isOwner: true,
          phonePublicKey: phoneKey,
        );
      } on ApiException catch (e) {
        final f = _classify(e);
        _failServer(
          'certificateCreate Success; certificateGet başarısız — ${f.text}',
          f,
        );
        return;
      }
      final data = fetched.data;
      if (data == null) {
        _failServer(
          'certificateCreate Success; certificateGet yanıtı alınamadı '
          '(HTTP 200 boş gövde).',
          _okNoBody,
        );
        return;
      }
      final getFail = _resultFailure('certificateGet', data);
      if (getFail != null) {
        _failServer(getFail.text, getFail);
        return;
      }
      // Ham sertifika alanları state'e/log'a KONMAZ; BLE köprüsü için tam
      // sertifika (0x21) özel alanda saklanır, ekranda yalnızca uzunluk görünür.
      int len(Object? v) => v is String ? v.length : 0;
      final certLen = len(data['certificateBase64']);
      final shortLen = len(data['shortCertificateBase64']);
      if (certLen == 0 && shortLen == 0) {
        _fail(
          'certificateGet yanıtında sertifika alanları yok '
          '(alan sayısı=${data.length}).',
        );
        return;
      }
      final certRaw = data['certificateBase64'];
      _serverCertificateBase64 = certRaw is String ? certRaw : null;
      final shortRaw = data['shortCertificateBase64'];
      _phoneShortCertificateBase64 = shortRaw is String ? shortRaw : null;
      state = state.copyWith(certificateResponseReceived: true);
      _complete(
        ProvisioningStep.creatingCertificate,
        '[telefon ilişkisi: ${relationResult.enumName ?? 'Success'}] '
        'sertifika alındı (shortCert len=$shortLen, cert len=$certLen) '
        '[${createResult.summary}]',
      );
      // Akışın son adımı başarıyla tamamlandı.
      if (mounted) state = state.copyWith(step: ProvisioningStep.done);
    });
  }

  /// Sunucuda bu telefon anahtarı için geçerli sertifika zaten varsa onu
  /// kullanır ve sunucu adımlarını tamamlanmış sayar (SALT OKUNUR GET). Böylece
  /// kurulum tekrarlandığında sahiplik/sertifika gereksiz yere yenilenmez.
  ///
  /// `true` → mevcut sertifika kullanılacak. `false` → sertifika yok; normal
  /// akış sürmeli. Ağ/oturum hatasında state `error` olur ve `false` döner.
  Future<bool> adoptExistingCertificate() async {
    final key = _phonePublicKey;
    if (_busy || !_isEnabled() || key == null) return false;
    var adopted = false;
    await _run(ProvisioningStep.probingCertificates, () async {
      final UnverifiedResponse response;
      try {
        response = await _certificateService.fetchCertificate(
          vin: _vin,
          isOwner: true,
          phonePublicKey: key,
        );
      } on ApiException catch (e) {
        final f = _classify(e);
        if (e is ApiNetworkException ||
            f.rejection == ServerRejection.unauthorized) {
          _failServer('Mevcut anahtar sorgulanamadı — ${f.text}', f);
        }
        return; // Diğer yanıtlar "sertifika yok" sayılır.
      }
      final data = response.data;
      if (data == null || _resultFailure('certificateGet', data) != null) {
        return;
      }
      final raw = data['certificateBase64'];
      if (raw is! String || raw.isEmpty) return;
      try {
        final bytes = base64Decode(raw);
        if (bytes.length != 247) return;
        // Süresi dolmuş anahtar benimsenmez; kurulum yenisini alır.
        if (CertificateDates.read(bytes)?.isExpired(_now()) ?? false) return;
      } on FormatException {
        return;
      }
      if (!mounted) return;
      _serverCertificateBase64 = raw;
      final short = data['shortCertificateBase64'];
      _phoneShortCertificateBase64 = short is String ? short : null;
      adopted = true;
      state = state.copyWith(
        step: ProvisioningStep.done,
        certificateResponseReceived: true,
        completedSteps: <ProvisioningStep>{
          ...state.completedSteps,
          ProvisioningStep.creatingOwnerCertificate,
          ProvisioningStep.claimingOwnership,
          ProvisioningStep.creatingCertificate,
        },
        message: 'Mevcut dijital anahtar kullanılıyor.',
      );
    });
    return adopted;
  }

  /// Sunucudaki sertifikayı SORGULA — SALT OKUNUR (yalnızca GET:
  /// certificateList + certificateGet). Yazma yapmaz, blocker onayı gerektirmez
  /// (adım onayı yeterli). Otomatik tekrar YOKTUR; ret atlatılmaz. Sunucu
  /// hatası akışı bozmaz (completedSteps değişmez).
  Future<void> probeCertificates({
    ProvisioningConsent consent = ProvisioningConsent.none,
  }) async {
    if (!_gate(
      ProvisioningStep.probingCertificates,
      consent,
      requires: ProvisioningStep.gettingPublicKey,
    )) {
      return;
    }
    final key = _phonePublicKey;
    if (key == null) {
      _block(
        ProvisioningStep.probingCertificates,
        'Telefon public key bellekte yok; önce public key alın.',
      );
      return;
    }
    await _run(ProvisioningStep.probingCertificates, () async {
      final reports = <String>[];
      final failures = <_ServerFailure>[];

      Future<void> one(
        String name,
        Future<UnverifiedResponse> Function() call,
      ) async {
        try {
          reports.add('$name: ${_describeSuccess(await call())}');
        } on ApiException catch (e) {
          final f = _classify(e);
          failures.add(f);
          reports.add('$name: ${f.text}');
        }
      }

      await one(
        'certificateList',
        () => _certificateService.listCertificates(key),
      );
      await one(
        'certificateGet',
        () => _certificateService.fetchCertificate(
          vin: _vin,
          isOwner: true,
          phonePublicKey: key,
        ),
      );

      final summary = 'Sunucu sorgusu (salt okunur) — ${reports.join(' | ')}';
      if (failures.isEmpty) {
        _complete(ProvisioningStep.probingCertificates, summary);
        return;
      }
      _failServer(summary, _worst(failures));
    });
  }

  /// Durumu başa alır ve ham değerleri bellekten siler.
  void reset() {
    _phonePublicKey = null;
    _ownerPublicKey = null;
    _ownerShortCertificateBase64 = null;
    _phoneShortCertificateBase64 = null;
    _serverCertificateBase64 = null;
    state = ProvisioningState(blockers: state.blockers);
  }

  @override
  void dispose() {
    _phonePublicKey = null;
    _ownerPublicKey = null;
    _ownerShortCertificateBase64 = null;
    _phoneShortCertificateBase64 = null;
    _serverCertificateBase64 = null;
    super.dispose();
  }

  // ---- İç yardımcılar ----------------------------------------------------

  /// 119 baytlık owner kısa sertifika gövdesini resmî canlı biçimde üretir.
  /// İmza bu gövde üzerinde owner anahtarıyla (VIN alias'ı) `signMsg` ile
  /// atılır ve 64 bayt olarak sona eklenir.
  Uint8List _buildOwnerShortCertificatePayload(String ownerPublicKey) {
    final accountId = _uuidBytes(_accountId);
    if (accountId == null) {
      throw const FormatException(
        'kullanıcı kimliği (accountId) 16 baytlık UUID değil.',
      );
    }
    if (_vin.length != 17) {
      throw const FormatException('VIN 17 karakter değil.');
    }
    final vinBytes = ascii.encode(_vin);
    final ownerBytes = hex.decode(ownerPublicKey);
    if (ownerBytes.length != 65 || ownerBytes[0] != 0x04) {
      throw const FormatException(
        'owner public key 65 baytlık 04||X||Y değil.',
      );
    }
    final issue = _now().toUtc();
    final expiry = DateTime.utc(
      issue.year + 1,
      issue.month,
      issue.day,
      issue.hour,
      issue.minute,
    );
    final builder = BytesBuilder(copy: false)
      ..addByte(0x01)
      ..add(accountId)
      ..add(vinBytes)
      ..add(_dateTime6(issue))
      ..add(_dateTime6(expiry))
      ..add(const <int>[1, 1, 1, 1, 1, 0, 0, 0])
      ..add(ownerBytes);
    final payload = builder.toBytes();
    if (payload.length != 119) {
      throw FormatException(
        'owner kısa sertifika gövdesi 119 bayt yerine ${payload.length} bayt.',
      );
    }
    return payload;
  }

  /// Resmî gövdedeki 6 baytlık UTC tarih: dakika, saat, gün, ay, yıl LE.
  static Uint8List _dateTime6(DateTime dt) => Uint8List.fromList(<int>[
    dt.minute,
    dt.hour,
    dt.day,
    dt.month,
    dt.year & 0xff,
    (dt.year >> 8) & 0xff,
  ]);

  /// UUID metnini 16 bayta çevirir; geçersizse null.
  static Uint8List? _uuidBytes(String value) {
    final cleaned = value.replaceAll('-', '').toLowerCase();
    if (cleaned.length != 32 || !_hexRe.hasMatch(cleaned)) return null;
    return Uint8List.fromList(hex.decode(cleaned));
  }

  /// Kapı: bayrak → onay → sıra → blocker onayları. `false` ise adım ÇALIŞMAZ.
  bool _gate(
    ProvisioningStep step,
    ProvisioningConsent consent, {
    ProvisioningStep? requires,
    bool requireBlockerAcks = false,
    Set<String> extraRequiredBlockerIds = const <String>{},
  }) {
    if (_busy) return false;

    if (!_isEnabled()) {
      state = state.copyWith(
        step: ProvisioningStep.blocked,
        blockedAt: step,
        blockers: _withFlagBlocker(state.blockers),
        message: 'digitalKeyProvisioning bayrağı kapalı; adım başlatılmadı.',
      );
      return false;
    }

    if (state.blockers.any((b) => b.id == BlockerIds.featureFlagDisabled)) {
      state = state.copyWith(blockers: _withoutFlagBlocker(state.blockers));
    }

    if (!consent.stepConfirmed) {
      state = state.copyWith(
        awaitingConsentFor: step,
        message: 'Açık kullanıcı onayı bekleniyor: ${step.name}.',
      );
      return false;
    }

    if (requires != null && !state.completedSteps.contains(requires)) {
      _block(step, 'Önce ${requires.name} adımı tamamlanmalı.');
      return false;
    }

    if (requireBlockerAcks) {
      // Çağrıdan ÖNCE blocker uyarılarını state'e koy.
      var blockers = _withoutFlagBlocker(state.blockers);
      if (step == ProvisioningStep.claimingOwnership &&
          !blockers.any((b) => b.id == BlockerIds.claimChangesOwnership)) {
        blockers = <ProvisioningBlocker>[
          ...blockers,
          ProvisioningBlockers.claimChangesOwnership,
        ];
      }
      var required = <String>{
        ...ProvisioningBlockers.requiredAcknowledgements(blockers),
        ...extraRequiredBlockerIds,
      };
      // Sahiplik değişikliği onayı YALNIZCA claim adımında aranır; diğer
      // adımlar bu onay olmadan da çalışabilir.
      if (step != ProvisioningStep.claimingOwnership) {
        required = required.difference(_claimOnlyBlockerIds);
      }
      final missing = required.difference(consent.acknowledgedBlockerIds);
      state = state.copyWith(blockers: blockers);
      if (missing.isNotEmpty) {
        _block(
          step,
          'Onaylanmamış kritik blocker/risk var: '
          '${(missing.toList()..sort()).join(', ')}.',
        );
        return false;
      }
    }
    return true;
  }

  void _block(ProvisioningStep step, String message) {
    state = state.copyWith(
      step: ProvisioningStep.blocked,
      blockedAt: step,
      message: message,
    );
  }

  Future<void> _run(ProvisioningStep step, Future<void> Function() body) async {
    _busy = true;
    state = state.copyWith(
      step: step,
      clearMessage: true,
      clearBlockedAt: true,
      clearAwaitingConsent: true,
      clearServerInfo: true,
      inProgress: true,
    );
    try {
      await body();
    } catch (e) {
      // Otomatik retry yok. Güvenli anahtar hatalarında kod + açıklama
      // gösterilir; VIN/kimlik/alias içerebilecek kısımlar maskelenir.
      if (mounted) {
        if (e is SecureKeyException) {
          _fail(
            '${step.name} başarısız: ${_sanitize(e.message)} '
            '[${e.code}]',
          );
        } else if (e is VehiclePairingException) {
          _fail('${step.name} başarısız: ${_sanitize(e.message)}');
        } else if (e is ApiException) {
          // Gerçek sunucu durumu yüzeye çıkar ("Beklenmeyen hata" DEĞİL).
          final f = _classify(e);
          _failServer('${step.name} başarısız — ${f.text}', f);
        } else {
          _fail('${step.name} başarısız (${e.runtimeType}).');
        }
      }
    } finally {
      _busy = false;
      if (mounted && state.inProgress) {
        state = state.copyWith(inProgress: false);
      }
    }
  }

  /// Hata metninden VIN, kullanıcı kimliği ve keystore alias'ını çıkarır.
  String _sanitize(String text) {
    var out = text.replaceAll(
      RegExp(r'opento66_key_\S+'),
      'opento66_key_<gizli>',
    );
    if (_vin.isNotEmpty) out = out.replaceAll(_vin, maskVin(_vin));
    if (_accountId.isNotEmpty) out = out.replaceAll(_accountId, '<kimlik>');
    out = out.replaceAll(RegExp(r'\b[A-HJ-NPR-Z0-9]{17}\b'), '<VIN>');
    return out;
  }

  void _complete(ProvisioningStep step, String message) {
    if (!mounted) return;
    state = state.copyWith(
      step: step,
      completedSteps: <ProvisioningStep>{...state.completedSteps, step},
      message: message,
    );
  }

  /// Boş 200 yanıtı için sabit hata nesnesi.
  static const _ServerFailure _okNoBody = _ServerFailure(
    status: 200,
    message: null,
    rejection: ServerRejection.none,
    text: 'HTTP 200: boş yanıt',
  );

  List<String> get _secrets => <String>[
    _vin,
    _accountId,
    ?_phonePublicKey,
    ?_ownerPublicKey,
    ?_ownerShortCertificateBase64,
    ?_phoneShortCertificateBase64,
    ?_serverCertificateBase64,
  ];

  /// Sunucu yanıtındaki `resultEnum`/`resultIndex`/mesajı okur. Ham değer
  /// state'e girmez; mesaj maskelenir. Varsayılan başarı `Success`'tir; bazı
  /// uçlar (ör. phoneRelation) `Updated`/`Created` gibi ek başarı
  /// değerleri döndürebilir. Başarı dışındaki her değer hatadır.
  _StepResult _readStepResult(
    String label,
    Map<String, dynamic> data, {
    Iterable<String>? secrets,
    Set<String> successEnums = const <String>{'Success'},
  }) {
    final rawEnum = data['resultEnum'];
    final enumText = rawEnum is String && rawEnum.isNotEmpty
        ? sanitizeServerText(
            rawEnum,
            maxLength: 30,
            secrets: secrets ?? _secrets,
          )
        : '(yok)';
    final rawIndex = data['resultIndex'];
    final indexText = rawIndex is int ? '$rawIndex' : '?';
    final rawMsg = data['message'] ?? data['error'] ?? data['detail'];
    final msg = sanitizeServerText(
      rawMsg is String ? rawMsg : null,
      secrets: secrets ?? _secrets,
    );
    final summary =
        '$label: $enumText($indexText) — HTTP 200'
        '${msg.isEmpty ? '' : ' — Sunucu mesajı: "$msg"'}';
    final ok = rawEnum is String && successEnums.contains(rawEnum);
    return _StepResult(
      summary: summary,
      message: msg,
      enumName: rawEnum is String ? rawEnum : null,
      failure: ok
          ? null
          : _ServerFailure(
              status: 200,
              message: msg.isEmpty ? null : msg,
              rejection: ServerRejection.none,
              text: summary,
            ),
    );
  }

  /// Yanıt gövdesindeki `resultEnum`/`resultIndex` başarı değilse hata bilgisi
  /// döner; başarıysa `null`. resultIndex anlamı UYDURULMAZ, ham gösterilir.
  _ServerFailure? _resultFailure(String endpoint, Map<String, dynamic> data) {
    final rawEnum = data['resultEnum'];
    if (rawEnum is String && rawEnum == 'Success') return null;
    if (rawEnum == null && data.containsKey('certificateBase64')) {
      return null; // resultEnum yok ama sertifika var (certificateGet)
    }
    final enumText = rawEnum is String && rawEnum.isNotEmpty
        ? sanitizeServerText(rawEnum, secrets: _secrets)
        : '(yok)';
    final index = data['resultIndex'];
    final indexText = index is int ? '$index' : '?';
    final rawMsg = data['message'] ?? data['error'] ?? data['detail'];
    final msg = sanitizeServerText(
      rawMsg is String ? rawMsg : null,
      secrets: _secrets,
    );
    var text = '$endpoint — Sunucu: $enumText (resultIndex $indexText)';
    if (msg.isNotEmpty) text = '$text Sunucu mesajı: "$msg"';
    return _ServerFailure(
      status: 200,
      message: msg.isEmpty ? null : msg,
      rejection: ServerRejection.none,
      text: text,
    );
  }

  static final RegExp _deviceVerificationRe = RegExp(
    r'integrity|attestation|safetynet|play\s*protect|device\s*(verif|integr|check|attest)|'
    r'cihaz\s*(doğrulama|bütünlü|dogrulama|butunlu)|tamper|nonce',
    caseSensitive: false,
  );

  /// Sunucu/ağ hatasını sınıflandırır; mesaj VIN/token/kimlik içermez.
  _ServerFailure _classify(
    ApiException e, {
    Iterable<String> extraSecrets = const <String>[],
  }) {
    final status = e.statusCode;
    final secrets = <String>[..._secrets, ...extraSecrets];
    final msg = sanitizeServerText(e.serverMessage, secrets: secrets);
    var rejection = ServerRejection.none;
    String text;
    if (e is ApiNetworkException) {
      text = 'Ağ hatası: ${e.message}';
    } else {
      if (_deviceVerificationRe.hasMatch(msg)) {
        rejection = ServerRejection.deviceVerification;
      } else if (status == 403) {
        rejection = ServerRejection.forbidden;
      } else if (status == 401) {
        rejection = ServerRejection.unauthorized;
      }
      final code = status == null ? 'HTTP ?' : 'HTTP $status';
      text = switch (rejection) {
        ServerRejection.deviceVerification =>
          '$code: CİHAZ DOĞRULAMA (attestation) reddi görünüyor. Bu uygulama '
              'doğrulama belirteci üretmez/taklit etmez; atlatılmaz.',
        ServerRejection.forbidden =>
          '$code: sunucu isteği REDDETTİ (yetki yok veya cihaz doğrulaması '
              'gerekmiş olabilir); atlatılmaz.',
        ServerRejection.unauthorized =>
          '$code: oturum geçersiz/süresi dolmuş; yeniden giriş yapın.',
        ServerRejection.none => '$code: sunucu hatası.',
      };
    }
    if (msg.isNotEmpty) text = '$text Sunucu mesajı: "$msg"';
    return _ServerFailure(
      status: status,
      message: msg.isEmpty ? null : msg,
      rejection: rejection,
      text: text,
    );
  }

  /// En ağır reddi seçer (deviceVerification > forbidden > unauthorized).
  static _ServerFailure _worst(List<_ServerFailure> list) {
    var best = list.first;
    for (final f in list) {
      if (f.rejection.index > best.rejection.index) best = f;
    }
    return best;
  }

  static String _describeSuccess(UnverifiedResponse r) {
    final data = r.data;
    if (data == null) return 'başarılı (2xx), boş yanıt';
    final items = data[CertificateService.listKey];
    if (items is List) {
      return 'başarılı (2xx), ${items.length} kayıt (içerik gösterilmez)';
    }
    return 'başarılı (2xx), ${data.length} alan (içerik gösterilmez)';
  }

  void _failServer(String message, _ServerFailure f) {
    if (!mounted) return;
    state = state.copyWith(
      step: ProvisioningStep.error,
      message: message,
      lastHttpStatus: f.status,
      serverMessage: f.message,
      serverRejection: f.rejection,
    );
  }

  void _fail(String message) {
    if (!mounted) return;
    state = state.copyWith(step: ProvisioningStep.error, message: message);
  }

  static List<ProvisioningBlocker> _withFlagBlocker(
    List<ProvisioningBlocker> list,
  ) {
    if (list.any((b) => b.id == BlockerIds.featureFlagDisabled)) return list;
    return <ProvisioningBlocker>[
      ProvisioningBlockers.featureFlagDisabled,
      ...list,
    ];
  }

  static List<ProvisioningBlocker> _withoutFlagBlocker(
    List<ProvisioningBlocker> list,
  ) {
    return <ProvisioningBlocker>[
      for (final b in list)
        if (b.id != BlockerIds.featureFlagDisabled) b,
    ];
  }

  static final RegExp _hexRe = RegExp(r'^[0-9a-f]+$');

  static bool _looksLikeUncompressedP256Hex(String key) {
    return key.length == SecureKeyContract.uncompressedPublicKeyLength * 2 &&
        key.startsWith('04') &&
        _hexRe.hasMatch(key);
  }
}

/// Sınıflandırılmış sunucu/ağ hatası (değer içermez).
class _ServerFailure {
  const _ServerFailure({
    required this.status,
    required this.message,
    required this.rejection,
    required this.text,
  });

  final int? status;
  final String? message;
  final ServerRejection rejection;
  final String text;
}

/// certificateCreate/ownerClaim yanıtının güvenli özeti.
class _StepResult {
  const _StepResult({
    required this.summary,
    required this.message,
    required this.failure,
    this.enumName,
  });

  /// `resultEnum(resultIndex)` + HTTP + maskeli sunucu mesajı.
  final String summary;

  /// Maskeli sunucu mesajı (boş olabilir).
  final String message;

  /// Başarı dışıysa hata; başarıysa null.
  final _ServerFailure? failure;

  /// Sunucudan gelen ham `resultEnum` (ör. OverwriteDetection). Yalnızca akış
  /// kararı için kullanılır; state'e/log'a bu haliyle yazılmaz.
  final String? enumName;

  bool get isSuccess => failure == null;

  String? get messageOrNull => message.isEmpty ? null : message;
}
