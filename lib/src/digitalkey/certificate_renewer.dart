/// Telefonun araç sertifikasını yeni tarihle yeniden alır.
///
/// Kurulumun son adımıyla aynı istektir: bu telefondaki owner anahtarı yeni
/// tarihli kısa sertifikayı imzalar, sunucu tamamlar. Yeni anahtar üretilmez,
/// sahiplik değişmez (ownerClaim çağrılmaz). Ne zaman yenileneceğine ve eski
/// sertifikaya ne olacağına `AppCertificateSource` karar verir.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;

import 'certificate_service.dart';

class CertificateRenewer {
  CertificateRenewer({
    required this._certificates,
    required this._ownerShortCertificate,
    Future<void> Function(Duration)? wait,
    DateTime Function()? clock,
  }) : _wait = wait ?? Future<void>.delayed,
       _clock = clock ?? DateTime.now;

  final CertificateService _certificates;

  /// Owner imzalı, bugünün tarihini taşıyan kısa sertifika (base64). Owner
  /// anahtarı bu telefonda değilse `null`.
  final Future<String?> Function() _ownerShortCertificate;
  final Future<void> Function(Duration) _wait;
  final DateTime Function() _clock;

  static const int _certificateLength = 247;
  static const int _keyStart = 54;
  static const int _keyEnd = 119;

  /// Yeni sertifika (247 bayt). Olmazsa hata fırlatır; ileti anahtar ya da
  /// sertifika içermez.
  Future<Uint8List> renew({
    required String vin,
    required String phonePublicKey,
  }) async {
    final short = await _ownerShortCertificate();
    if (short == null) {
      throw StateError('Araç sahibinin anahtarı bu telefonda yok.');
    }
    _requireSuccess(
      'anahtar kaydı',
      await _certificates.publishPhoneRelation(phonePublicKey: phonePublicKey),
      const {'Success', 'Updated', 'Created'},
    );
    final created = _requireSuccess(
      'oluşturma',
      await _certificates.requestCertificate(
        phonePublicKey: phonePublicKey,
        requestBody: buildCertificateRequest(
          vin: vin,
          shortCertificateBase64: short,
        ),
      ),
      const {'Success'},
    );
    final delay = parseTimeToWaitBeforeFetch(
      created['timeToWaitBeforeFetch'],
      now: _clock(),
    );
    if (delay > Duration.zero) {
      await _wait(delay + certificateFetchSafetyMargin);
    }
    final fetched = await _certificates.fetchCertificate(
      vin: vin,
      isOwner: true,
      phonePublicKey: phonePublicKey,
    );
    final raw = fetched.data?['certificateBase64'];
    if (raw is! String) throw StateError('Sertifika yenilenemedi (indirme).');
    final bytes = base64Decode(base64.normalize(raw.trim()));
    if (bytes.length != _certificateLength ||
        !listEquals(
          bytes.sublist(_keyStart, _keyEnd),
          base64Decode(short).sublist(_keyStart, _keyEnd),
        )) {
      throw StateError('Sertifika yenilenemedi (anahtar uyuşmuyor).');
    }
    return bytes;
  }

  static Map<String, dynamic> _requireSuccess(
    String step,
    UnverifiedResponse response,
    Set<String> accepted,
  ) {
    final data = response.data;
    if (data == null || !accepted.contains(data['resultEnum'])) {
      throw StateError('Sertifika yenilenemedi ($step).');
    }
    return data;
  }
}
