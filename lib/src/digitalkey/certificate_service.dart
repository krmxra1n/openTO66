/// Smart Access sertifika / sahiplik servisi.
///
/// Host `ApiHosts.vehicle`, taban yol `ApiPaths`. Aşağıdaki uçlar
/// canlı sunucuyla DOĞRULANMIŞ sözleşmeye göre çağrılır:
///   - certificateList (GET): sorgu `phonePublicKey`; yanıt JSON dizi.
///   - certificateGet (GET): sorgu `vin`, `isOwner`, `phonePublicKey`; yanıt
///     `{certificateBase64, shortCertificateBase64, resultEnum, resultIndex}`.
///   - certificateCreate (POST): `phonePublicKey` (04||X||Y, 130 hex) SORGU
///     parametresidir (gövdede DEĞİL); gövde
///     `{vin, shortCertificateBase64, isOwnerCertificate}`; yanıt
///     `{timeToWaitBeforeFetch, resultEnum, resultIndex, timestamp}`.
///     Resmi uygulamanın canlı yakalamasında bu uç, telefon anahtarı için
///     sunucu sertifikasını üretir; gövdedeki kısa sertifika, yerel owner
///     anahtarıyla imzalanmış 183 baytlık owner kısa sertifikasıdır.
///   - ownerClaim (POST): `ownerPublicKey`, `vin` ve
///     `overwritePhoneRelation` SORGUDADIR; gövde `{}`'dir. Resmi uygulama
///     önce `overwritePhoneRelation=false` dener, `OverwriteDetection`
///     dönerse kullanıcı onayından sonra `true` ile tekrar eder. Bu çağrı geri
///     dönüşü olmayabilen bir SAHİPLİK DEĞİŞİKLİĞİDİR; açık onay olmadan
///     çağrılmaz.
///   - phoneRelation (POST, canlı doğrulandı): `publicKey=SORGUDA`
///     (telefon public key); gövde
///     `{publicKey: [phone], Platform: [platform], Language: [language],
///     PushNotificationToken: [token]}`. Telefon anahtarının kullanıcı
///     ilişkisini yayınlar/günceller. certificateCreate'DEN ÖNCE
///     çağrılmadığında sunucu certificateCreate'te Failure(2) döndürür; bu
///     yüzden "publish PhoneKey" adımı zorunludur. Başarılı yanıtlar
///     `Updated`, `Created` veya `Success` olabilir.
///
/// Anahtar kodlaması HEX'tir (`04`+X+Y, 130 karakter). base64 yalnızca
/// sertifika gövdesi için kullanılır; anahtar hiçbir zaman base64 taşınmaz.
/// Sunucu cihaz doğrulaması (attestation) isterse çağrı dürüstçe başarısız olur;
/// bu servis hiçbir doğrulama belirteci üretmez/taklit etmez.
///
/// Servis cloud modülüne bağlı değildir: kimlikli HTTP çağrısı constructor'a
/// enjekte edilen bir fonksiyonla yapılır. Ham public key / sertifika hiçbir
/// yere loglanmaz; `toString`/hata mesajları değer içermez.
library;

import '../core/app_config.dart';

/// Kimlikli JSON çağrısı. Cloud modülündeki ApiClient benzeri bir sarmalayıcıdan
/// beklenen imza. Başarısızlıkta `null` dönebilir (200 + boş gövde ile
/// ayırt edilemeyebilir — DOĞRULANMADI).
typedef AuthedJsonCall = Future<Map<String, dynamic>?> Function(
  String method,
  String path, {
  Map<String, String>? query,
  Map<String, dynamic>? body,
});

/// Sunucu çağrısının yorumlanmamış sonucu. Başarı burada bilinmez, `resultEnum`
/// değerine bakılır; bu yüzden `verified` DAİMA `false`'tur.
class UnverifiedResponse {
  const UnverifiedResponse({
    required this.method,
    required this.endpoint,
    required this.data,
  });

  /// Kullanılan HTTP metodu.
  final String method;

  /// Çağrılan yol (host hariç).
  final String endpoint;

  /// Ham yanıt. HASSAS olabilir (sertifika); loglamayın/ekrana açmayın.
  final Map<String, dynamic>? data;

  /// HTTP 200 tek başına başarı demek değildir.
  bool get verified => false;

  /// Kullanıcıya/log'a gösterilebilir sabit uyarı.
  static const String warning =
      'DOĞRULANMADI: Yanıtın resultEnum değeri denetlenmeden başarı sayılmamalıdır.';

  @override
  String toString() =>
      'UnverifiedResponse($method $endpoint, '
      '${data == null ? 'yanıt yok' : 'alan sayısı=${data!.length}'}, doğrulanmadı)';
}

class CertificateService {
  /// JSON kökü liste ise (örn. certificateList) `data` içinde bu anahtar
  /// altında taşınır. İçerik yine ekrana/loga açılmaz; yalnızca sayı bilinir.
  static const String listKey = 'items';

  CertificateService({
    required this._call,
    this.createMethod = 'POST',
    this.claimMethod = 'POST',
  });

  final AuthedJsonCall _call;

  /// certificateCreate HTTP metodu (canlı doğrulanmış: POST).
  final String createMethod;

  /// ownerClaim HTTP metodu (canlı doğrulanmış: POST).
  final String claimMethod;

  /// GET certificateList?phonePublicKey=HEX (canlı doğrulanmış).
  ///
  /// `phonePublicKey` = getPublicKey çıktısı (04||X||Y, 130 küçük harf hex).
  Future<UnverifiedResponse> listCertificates(String phonePublicKey) {
    _requireNonEmpty(phonePublicKey, 'phonePublicKey');
    return _send(
      'GET',
      ApiPaths.listCertificates,
      query: <String, String>{'phonePublicKey': phonePublicKey},
    );
  }

  /// GET certificateGet?vin=&isOwner=&phonePublicKey= (canlı
  /// doğrulanmış). `isOwner` sorguda 'true'/'false' olarak gider.
  Future<UnverifiedResponse> fetchCertificate({
    required String vin,
    required bool isOwner,
    required String phonePublicKey,
  }) {
    _requireNonEmpty(vin, 'vin');
    _requireNonEmpty(phonePublicKey, 'phonePublicKey');
    return _send(
      'GET',
      ApiPaths.fetchCertificate,
      query: <String, String>{
        'vin': vin,
        'isOwner': isOwner.toString(),
        'phonePublicKey': phonePublicKey,
      },
    );
  }

  /// POST certificateCreate?phonePublicKey=HEX (canlı doğrulanmış).
  ///
  /// `phonePublicKey` SORGU parametresidir; [requestBody] gövdedir
  /// (`{vin, shortCertificateBase64, isOwnerCertificate}`, boş olamaz).
  /// Gövdeye phonePublicKey KONMAZ. Resmi uygulama da telefon anahtarı için
  /// sertifika isterken `isOwnerCertificate:true` + yerel owner kısa
  /// sertifikasını gönderir; ayrı bir `isOwner:false` çağrısı YAPMAZ.
  ///
  /// RİSK: Yeni PhoneKey kaydı diğer telefonlardaki dijital anahtarları geçersiz
  /// kılabilir. Cihaz bütünlüğü reddi atlatılmaz.
  Future<UnverifiedResponse> requestCertificate({
    required String phonePublicKey,
    required Map<String, dynamic> requestBody,
  }) {
    _requireNonEmpty(phonePublicKey, 'phonePublicKey');
    if (requestBody.isEmpty) {
      throw ArgumentError(
        'requestBody boş olamaz (sunucu boş gövdeyi reddeder).',
      );
    }
    return _send(
      createMethod,
      ApiPaths.requestCertificate,
      query: <String, String>{'phonePublicKey': phonePublicKey},
      body: requestBody,
    );
  }

  /// POST phoneRelation — telefon anahtarını
  /// kullanıcı ilişkisine yayınlar/günceller.
  ///
  /// Canlı doğrulama: Sunucu bu çağrı olmadan certificateCreate'te
  /// `Failure(2)` döndürüyordu. Çağrıdan sonra certificateCreate `Success(0)`
  /// döndü. Sözleşme:
  ///   - SORGU: `publicKey` (tek telefon public key; zorunlu),
  ///   - GÖVDE: `publicKey`, `Platform`, `Language`,
  ///     `PushNotificationToken` — DÖRDÜ de `List<String>`.
  ///
  /// [platform] Android'de varsayılan `android`, iOS'ta `ios` verilmelidir.
  /// [pushNotificationToken] boş bırakılabilir; uygulama push bildirimi
  /// kullanmıyorsa boş liste elemanı gönderilir. Yanıt `Updated`, `Created`
  /// veya `Success` olabilir; bu metot ham yanıtı döndürür, başarı kararı
  /// çağıranın sorumluluğundadır.
  Future<UnverifiedResponse> publishPhoneRelation({
    required String phonePublicKey,
    String platform = 'android',
    String language = 'tr',
    String pushNotificationToken = '',
  }) {
    _requireNonEmpty(phonePublicKey, 'phonePublicKey');
    return _send(
      'POST',
      ApiPaths.publishPhoneRelation,
      query: <String, String>{'publicKey': phonePublicKey},
      body: <String, dynamic>{
        'publicKey': <String>[phonePublicKey],
        'Platform': <String>[platform],
        'Language': <String>[language],
        'PushNotificationToken': <String>[pushNotificationToken],
      },
    );
  }

  /// ownerClaim — aracı kullanıcıya / sahiplik anahtarına bağlar.
  ///
  /// Resmi uygulama canlı yakalaması: `ownerPublicKey`, `vin` ve
  /// `overwritePhoneRelation` SORGUDA; gövde `{}`. `overwritePhoneRelation:true`
  /// mevcut telefon ilişkisini ezebilir; varsayılan `false`'tur ve yalnızca
  /// açık kullanıcı onayıyla `true` verilmelidir. Bu uç GERİ DÖNÜŞÜ
  /// OLMAYABİLEN bir sahiplik değişikliğidir.
  Future<UnverifiedResponse> claimOwner({
    required String ownerPublicKey,
    required String vin,
    bool overwritePhoneRelation = false,
  }) {
    _requireNonEmpty(ownerPublicKey, 'ownerPublicKey');
    _requireNonEmpty(vin, 'vin');
    return _send(
      claimMethod,
      ApiPaths.claimOwner,
      query: <String, String>{
        'ownerPublicKey': ownerPublicKey,
        'vin': vin,
        'overwritePhoneRelation': overwritePhoneRelation.toString(),
      },
      body: const <String, dynamic>{},
    );
  }

  Future<UnverifiedResponse> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) async {
    final data = await _call(method, path, query: query, body: body);
    return UnverifiedResponse(method: method, endpoint: path, data: data);
  }

  // Değeri mesaja KOYMAZ (public key/VIN sızmasın).
  static void _requireNonEmpty(String value, String name) {
    if (value.trim().isEmpty) {
      throw ArgumentError('$name boş olamaz.');
    }
  }
}

/// certificateCreate istek gövdesi (resmi uygulama canlı yakalaması):
/// `{vin, shortCertificateBase64, isOwnerCertificate}`. `phonePublicKey`
/// gövdede YOKTUR; sorgu parametresi olarak
/// [CertificateService.requestCertificate] ile gider. Resmi uygulama da telefon
/// anahtarı için sertifika isterken bu gövdeyi `isOwnerCertificate:true` ve
/// yerel owner kısa sertifikasıyla gönderir.
Map<String, dynamic> buildCertificateRequest({
  required String vin,
  required String shortCertificateBase64,
  bool isOwnerCertificate = true,
}) {
  if (vin.trim().isEmpty) {
    throw ArgumentError('vin boş olamaz.');
  }
  if (shortCertificateBase64.trim().isEmpty) {
    throw ArgumentError('shortCertificateBase64 boş olamaz.');
  }
  return <String, dynamic>{
    'vin': vin,
    'shortCertificateBase64': shortCertificateBase64,
    'isOwnerCertificate': isOwnerCertificate,
  };
}

/// `timeToWaitBeforeFetch` için güvenli üst sınır.
const Duration maxWaitBeforeFetch = Duration(seconds: 10);

/// Sunucunun verdiği `timeToWaitBeforeFetch` anına eklenen küçük güvenlik
/// payı. Sunucu saati ile cihaz saati arasındaki küçük fark ve ağ gecikmesi
/// sertifikanın henüz hazır olmamasına yol açabilir; certificateGet'ten önce
/// bu pay kadar daha beklenir.
const Duration certificateFetchSafetyMargin = Duration(milliseconds: 500);

/// `timeToWaitBeforeFetch` değerini güvenle ayrıştırır. Sunucu "ISO süre/zaman"
/// döner; biçim kesin olmadığından desteklenenler:
///   - ISO 8601 süre (`PT5S`, `PT1M30S`, `P0DT0H0M5S`),
///   - `[g.]ss:dd:ss[.ffff]` (.NET TimeSpan),
///   - ISO 8601 mutlak zaman (gelecekteyse [now]'a göre fark),
///   - sayı (saniye).
/// Geçersiz/negatif/anlaşılmaz → [Duration.zero]; üst sınır [maxWaitBeforeFetch].
Duration parseTimeToWaitBeforeFetch(Object? raw, {DateTime? now}) {
  Duration? d;
  if (raw is num) {
    if (raw.isFinite && raw > 0) {
      d = Duration(milliseconds: (raw * 1000).round());
    }
  } else if (raw is String) {
    final t = raw.trim();
    if (t.isNotEmpty) {
      d = _parseIsoDuration(t) ?? _parseTimeSpan(t) ?? _parseAbsolute(t, now);
    }
  }
  if (d == null || d <= Duration.zero) return Duration.zero;
  return d > maxWaitBeforeFetch ? maxWaitBeforeFetch : d;
}

Duration? _parseIsoDuration(String t) {
  final m = RegExp(
    r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?)?$',
    caseSensitive: false,
  ).firstMatch(t);
  if (m == null || t.length < 3) return null;
  double g(int i) => m.group(i) == null ? 0 : double.parse(m.group(i)!);
  final secs = g(1) * 86400 + g(2) * 3600 + g(3) * 60 + g(4);
  if (!(secs < 3600)) return maxWaitBeforeFetch; // taşma/aşırı değer
  return Duration(milliseconds: (secs * 1000).round());
}

Duration? _parseTimeSpan(String t) {
  final m = RegExp(r'^(?:(\d+)\.)?(\d{1,2}):(\d{2}):(\d{2}(?:\.\d+)?)$')
      .firstMatch(t);
  if (m == null) return null;
  final days = m.group(1) == null ? 0 : (int.tryParse(m.group(1)!) ?? 99999);
  final total =
      days * 86400.0 +
      int.parse(m.group(2)!) * 3600 +
      int.parse(m.group(3)!) * 60 +
      double.parse(m.group(4)!);
  if (!(total < 3600)) return maxWaitBeforeFetch; // taşma/aşırı değer
  return Duration(milliseconds: (total * 1000).round());
}

Duration? _parseAbsolute(String t, DateTime? now) {
  final at = DateTime.tryParse(t);
  if (at == null) return null;
  // Mutlak zaman: şimdiden ne kadar sonra (difference anı karşılaştırır).
  return at.difference(now ?? DateTime.now());
}
