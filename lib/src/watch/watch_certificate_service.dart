/// Saat public key'i için Smart Access sertifikası oluşturma.
///
/// Saatten gelen public key kullanıcı anahtar ilişkisine eklenir → bu anahtarı
/// taşıyan, owner imzalı kısa sertifikayla certificateCreate
/// (`isOwnerCertificate:true`) → timeToWaitBeforeFetch → certificateGet.
/// Sunucu aynı isteği `isOwnerCertificate:false` ile kabul etmez.
///
/// Telefonun PhoneKey sertifikası korunur; ownerClaim/overwrite çağrılmaz.
/// Hata halinde açık ve değer sızdırmayan bir [WatchCertificateException]
/// fırlatılır.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:convert/convert.dart' show hex;

import '../cloud/api_client.dart';
import '../digitalkey/certificate_service.dart';
import 'watch_models.dart';

class WatchCertificateException implements Exception {
  const WatchCertificateException(this.message);
  final String message;
  @override
  String toString() => 'WatchCertificateException($message)';
}

/// Sertifika üretimi için gereken dar bağımlılıklar (testte enjekte edilir).
class WatchCertificateService {
  WatchCertificateService({
    required this.certificates,
    required this.ownerShortCertificateBase64,
    required this.wait,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final CertificateService certificates;
  final Future<String?> Function() ownerShortCertificateBase64;
  final Future<void> Function(Duration) wait;
  final DateTime Function() _now;

  static const String missingOwnerCertificate =
      'Önce bu araç için dijital anahtar kurulumunu tamamlayın.';
  static const String failedMessage =
      'Saat sertifikası oluşturulamadı. Lütfen yeniden deneyin.';
  static const int certificateByteLength = 247;
  static const int certificateKeyOffset = 54;
  static const int uncompressedP256Length = 65;

  /// Ulaşılamayan veya reddedilen çağrı; yalnızca HTTP kodu eklenir.
  static WatchCertificateException _failedCall(String step, Object error) {
    final status = error is ApiException ? error.statusCode : null;
    final reason = status != null
        ? 'HTTP $status'
        : error is ApiNetworkException
        ? 'bağlantı yok'
        : 'yanıt alınamadı';
    return WatchCertificateException('$failedMessage (adım: $step, $reason)');
  }

  /// Hangi adımda kaldığını söyler; anahtar, sertifika veya ham yanıt içermez.
  static WatchCertificateException _failedAt(String step, [Object? reason]) {
    final code =
        reason is String && RegExp(r'^[A-Za-z]{1,40}$').hasMatch(reason)
        ? ', yanıt: $reason'
        : '';
    return WatchCertificateException('$failedMessage (adım: $step$code)');
  }

  /// Saat public key'i için 247 baytlık uygulama sertifikasını (base64) döner.
  Future<String> provision({
    required String vin,
    required String watchPublicKeyHex,
    String vehicleName = '',
  }) async {
    final key = watchPublicKeyHex.trim().toLowerCase();
    if (!isValidWatchPublicKeyHex(key)) {
      throw const WatchCertificateException('Saat anahtarı geçersiz.');
    }
    if (vin.trim().isEmpty) {
      throw const WatchCertificateException('Araç bilgisi eksik.');
    }
    final ownerShort = await ownerShortCertificateBase64();
    if (ownerShort == null || ownerShort.trim().isEmpty) {
      throw const WatchCertificateException(missingOwnerCertificate);
    }

    // Saat anahtarının kullanıcı ilişkisi, telefon akışındaki gibi sertifika
    // üretiminden önce yayınlanır. Bu çağrı saatin phone ilişkisini kurar.
    final UnverifiedResponse relation;
    try {
      relation = await certificates.publishPhoneRelation(phonePublicKey: key);
    } catch (e) {
      throw _failedCall('anahtar kaydı', e);
    }
    _ensureSuccess(
      'anahtar kaydı',
      relation.data,
      successEnums: const {'Success', 'Updated', 'Created'},
    );

    final UnverifiedResponse created;
    try {
      final body = buildCertificateRequest(
        vin: vin,
        shortCertificateBase64: ownerShort,
        // Sunucu saat anahtarı için de owner imzalı kısa sertifikayı yalnızca
        // `isOwnerCertificate:true` ile kabul eder.
        isOwnerCertificate: true,
      );
      // Saat isteğinde bu iki alanın da bulunması gerekir; sessionId null gider.
      body['vehicleName'] = vehicleName;
      body['sessionId'] = null;
      created = await certificates.requestCertificate(
        phonePublicKey: key,
        requestBody: body,
      );
    } catch (e) {
      throw _failedCall('oluşturma', e);
    }
    _ensureSuccess('oluşturma', created.data);

    final delay = parseTimeToWaitBeforeFetch(
      created.data?['timeToWaitBeforeFetch'],
      now: _now(),
    );
    if (delay > Duration.zero) {
      await wait(delay + certificateFetchSafetyMargin);
    }

    // Baytların istenen saat anahtarını taşıdığını doğrulamadan başarılı sayma.
    // Sunucu eski/başka bir sertifika döndürdüyse kısa aralıklarla son kez
    // yeniden oku; asla yanlış sertifikayı önbelleğe alma.
    final keyBytes = Uint8List.fromList(hex.decode(key));
    for (var attempt = 0; attempt < 3; attempt++) {
      final UnverifiedResponse fetched;
      try {
        fetched = await certificates.fetchCertificate(
          vin: vin,
          isOwner: true,
          phonePublicKey: key,
        );
      } catch (e) {
        throw _failedCall('indirme', e);
      }
      final data = fetched.data;
      if (data == null) throw _failedAt('indirme');
      _ensureSuccess('indirme', data);
      final raw = data['certificateBase64'];
      if (raw is! String || raw.trim().isEmpty) throw _failedAt('indirme');
      final Uint8List bytes;
      try {
        // Dart base64 çözücüsü boşluk/URL-safe biçimi kabul edebilir; saat
        // tarafına her zaman kanonik ve tek satırlık base64 gönder.
        final compact = raw.replaceAll(RegExp(r'\s+'), '');
        bytes = base64Decode(base64.normalize(compact));
      } on FormatException {
        throw _failedAt('biçim');
      }
      if (bytes.length != certificateByteLength) throw _failedAt('biçim');
      if (_certificateHasWatchKey(bytes, keyBytes)) {
        return base64Encode(bytes);
      }
      if (attempt < 2) {
        await wait(const Duration(seconds: 2));
      }
    }
    throw const WatchCertificateException(
      '$failedMessage (adım: doğrulama, sertifika bu saat anahtarına ait değil)',
    );
  }

  /// Sertifikanın gerçekten bu saat anahtarını taşıdığını doğrular.
  ///
  /// Anahtar 54. offsettedir. Sunucu ileride aynı
  /// anahtarı farklı bir offsette taşıyan aynı 247 baytlık biçimi üretirse
  /// anahtarın sertifika içinde tam eşleşmesi yine kabul edilir.
  static bool _certificateHasWatchKey(Uint8List cert, Uint8List watchKey) {
    if (cert.length != certificateByteLength ||
        watchKey.length != uncompressedP256Length ||
        watchKey[0] != 0x04) {
      return false;
    }
    if (cert[certificateKeyOffset] == 0x04 &&
        _rangeEquals(cert, certificateKeyOffset, watchKey)) {
      return true;
    }
    for (var i = 0; i <= cert.length - uncompressedP256Length; i++) {
      if (cert[i] == 0x04 && _rangeEquals(cert, i, watchKey)) return true;
    }
    return false;
  }

  static bool _rangeEquals(Uint8List cert, int offset, Uint8List expected) {
    for (var i = 0; i < expected.length; i++) {
      if (cert[offset + i] != expected[i]) return false;
    }
    return true;
  }

  static void _ensureSuccess(
    String step,
    Map<String, dynamic>? data, {
    Set<String> successEnums = const {'Success'},
  }) {
    if (data == null) throw _failedAt(step);
    final raw = data['resultEnum'];
    if (raw is String && successEnums.contains(raw)) return;
    // certificateGet bazen resultEnum olmadan doğrudan sertifika dönebilir.
    if (raw == null && data.containsKey('certificateBase64')) return;
    throw _failedAt(step, raw);
  }
}
