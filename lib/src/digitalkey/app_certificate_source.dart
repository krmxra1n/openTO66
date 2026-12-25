/// Dijital anahtar sertifikasını telefondan, yoksa sunucudan verir.
///
/// Saklı sertifika varsa hemen döner; böylece araca bağlanmak internet
/// beklemez. Aynı anda arka planda sunucudan tazelenir: sunucu yeni bir
/// sertifika verirse o saklanır, anahtarı artık tanımıyorsa saklı kopya silinir.
///
/// Sertifika bir yıl geçerlidir. Süresinin dörtte biri geçince arka planda
/// yenilenir; yenisi araçta bir kez çalışana kadar eskisi yedekte kalır ve
/// çalışmazsa kendiliğinden eskisine dönülür (bkz. [report]).
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;

import '../cloud/api_client.dart';
import '../offline/offline_vault.dart';
import 'app_certificate_loader.dart';
import 'certificate_dates.dart';
import 'certificate_service.dart';

/// Yeni tarihli sertifikayı alır; olmazsa hata fırlatır.
typedef RenewCertificate = Future<Uint8List> Function({
  required String vin,
  required String phonePublicKey,
});

class AppCertificateSource {
  AppCertificateSource({
    required this._vault,
    required this._service,
    required this._getPublicKey,
    this._renew,
    this._onRevoked,
    this._refreshEvery = const Duration(minutes: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final OfflineVault _vault;
  final CertificateService _service;
  final PhonePublicKeyProvider _getPublicKey;

  final RenewCertificate? _renew;

  /// Olmayan yenileme ertesi gün, araçta çalışmayan ise bir ay sonra denenir.
  /// Süresi dolmuş anahtar zaten işe yaramaz; onun için uzun beklenmez.
  static const _retryAfter = Duration(days: 1);
  static const _retryAfterRejection = Duration(days: 30);
  static const _retryWhenExpired = Duration(hours: 1);

  /// Sunucu anahtarı tanımadığı için saklı kopya silindi.
  final void Function()? _onRevoked;

  /// Art arda bağlantı denemeleri sunucuyu yormasın.
  final Duration _refreshEvery;
  final DateTime Function() _clock;

  final _inFlight = <String, Future<Uint8List>>{};
  (String, DateTime)? _lastRefresh;

  /// Araca en son verilen sertifika; [report] yalnızca onun için geçerlidir.
  Uint8List? _handedOut;

  Future<Uint8List> load({
    required String vin,
    required String accountId,
  }) async => _handedOut = await _load(vin, accountId);

  Future<Uint8List> _load(String vin, String accountId) async {
    final String phoneKey;
    try {
      phoneKey = (await _getPublicKey(
        accountId,
        'PhoneKey',
      )).trim().toLowerCase();
    } catch (_) {
      throw DigitalKeyMissingError();
    }
    if (phoneKey.isEmpty) throw DigitalKeyMissingError();

    final stored = await _vault.readCertificate(
      accountId: accountId,
      vin: vin,
      phonePublicKey: phoneKey,
    );
    if (stored == null) return _fetch(vin, accountId, phoneKey);

    final last = _lastRefresh;
    final fresh =
        last != null &&
        last.$1 == _id(vin, accountId, phoneKey) &&
        _clock().difference(last.$2) < _refreshEvery;
    if (!fresh) unawaited(_refreshQuietly(vin, accountId, phoneKey));
    return stored;
  }

  static String _id(String vin, String accountId, String key) =>
      '$accountId|$vin|$key';

  /// Aynı anahtar için tek istek uçar; bekleyenler sonucu paylaşır.
  Future<Uint8List> _fetch(String vin, String accountId, String phoneKey) {
    final id = _id(vin, accountId, phoneKey);
    return _inFlight[id] ??= _fetchAndStore(vin, accountId, phoneKey)
        .whenComplete(() {
          // Kaldırılan Future döndürülmemeli: whenComplete onu (kendisini) bekler.
          _inFlight.remove(id);
        });
  }

  Future<Uint8List> _fetchAndStore(
    String vin,
    String accountId,
    String phoneKey,
  ) async {
    final session = _vault.session;
    final bytes = await loadBleAppCertificate(
      vin: vin,
      accountId: accountId,
      getPublicKey: (_, _) async => phoneKey,
      certificateService: _service,
    );
    _lastRefresh = (_id(vin, accountId, phoneKey), _clock());
    final stored = await _vault.readStoredCertificate(
      accountId: accountId,
      vin: vin,
      phonePublicKey: phoneKey,
    );
    if (stored != null && !_replaces(stored, bytes)) return stored.current;
    await _vault.saveCertificate(
      accountId: accountId,
      vin: vin,
      phonePublicKey: phoneKey,
      certificate: bytes,
      session: session,
    );
    return bytes;
  }

  /// Sunucudaki sertifika saklının yerine geçsin mi? Aynısı, araçta çalışmadığı
  /// görülen ve süresi daha önce dolan geçmez.
  static bool _replaces(StoredCertificate stored, Uint8List fetched) {
    if (_same(stored.current, fetched)) return false;
    if (_same(stored.rejected, fetched)) return false;
    final now = CertificateDates.read(stored.current)?.expiresAt;
    final next = CertificateDates.read(fetched)?.expiresAt;
    return now == null || next == null || !next.isBefore(now);
  }

  /// Kısa sertifikaları (ilk 183 bayt) aynı mı? Sunucu her istekte kuyruğu
  /// yeniden imzalayabilir; bu, yeni bir sertifika sayılmaz.
  static bool _same(Uint8List? a, Uint8List? b) =>
      a != null &&
      b != null &&
      listEquals(a.sublist(0, 183), b.sublist(0, 183));

  Future<void> _refreshQuietly(
    String vin,
    String accountId,
    String phoneKey,
  ) async {
    final session = _vault.session;
    try {
      await _fetch(vin, accountId, phoneKey);
    } catch (e) {
      // İnternet yok / geçici sorun: saklı sertifika geçerliliğini korur.
      if (!_isMissing(e) || session != _vault.session) return;
      await _vault.removeCertificate();
      _onRevoked?.call();
      return;
    }
    try {
      await _renewIfDue(vin, accountId, phoneKey);
    } catch (_) {
      // Yenileme hangi nedenle olmazsa olsun çalışan sertifikaya dokunulmaz;
      // sunucunun reddi "anahtar yok" demek değildir.
    }
  }

  Future<void> _renewIfDue(
    String vin,
    String accountId,
    String phoneKey, {
    bool now = false,
  }) async {
    final renew = _renew;
    final session = _vault.session;
    final stored = await _vault.readStoredCertificate(
      accountId: accountId,
      vin: vin,
      phonePublicKey: phoneKey,
    );
    if (renew == null || stored == null) return;
    final dates = CertificateDates.read(stored.current);
    if (dates == null) return;
    final at = _clock();
    if (now) {
      // Önceki yenileme araçta denenmeden bir yenisi istenmez.
      if (stored.previous != null) return;
    } else {
      if (!dates.needsRenewal(at)) return;
      final wait = dates.isExpired(at)
          ? _retryWhenExpired
          : stored.rejected == null
          ? _retryAfter
          : _retryAfterRejection;
      final tried = stored.renewalTriedAt;
      if (tried != null && at.difference(tried).abs() < wait) return;
    }

    Future<void> save(StoredCertificate certificate) =>
        _vault.saveStoredCertificate(
          accountId: accountId,
          vin: vin,
          phonePublicKey: phoneKey,
          certificate: certificate,
          session: session,
        );
    await save(
      StoredCertificate(
        stored.current,
        previous: stored.previous,
        rejected: stored.rejected,
        renewalTriedAt: at,
      ),
    );
    final fresh = await renew(vin: vin, phonePublicKey: phoneKey);
    final next = CertificateDates.read(fresh);
    if (next == null || !next.expiresAt.isAfter(dates.expiresAt)) return;
    await save(
      StoredCertificate(
        fresh,
        // Araçta en son çalıştığı bilinen; süresi dolmuşsa yedek olmaz.
        previous: _valid(stored.previous, at) ?? _valid(stored.current, at),
        renewalTriedAt: at,
      ),
    );
  }

  static Uint8List? _valid(Uint8List? certificate, DateTime at) {
    if (certificate == null) return null;
    final expired = CertificateDates.read(certificate)?.isExpired(at) ?? false;
    return expired ? null : certificate;
  }

  /// Kullanıcı isteğiyle hemen yeniler. `false`: yenilenemedi (ya da önceki
  /// yenileme araçta henüz denenmedi); eldeki sertifika geçerliliğini korur.
  Future<bool> renewNow({
    required String vin,
    required String accountId,
  }) async {
    final before = await dates(vin: vin, accountId: accountId);
    try {
      final phoneKey = (await _getPublicKey(
        accountId,
        'PhoneKey',
      )).trim().toLowerCase();
      await _renewIfDue(vin, accountId, phoneKey, now: true);
    } catch (_) {
      return false;
    }
    final after = await dates(vin: vin, accountId: accountId);
    return before != null &&
        after != null &&
        after.expiresAt.isAfter(before.expiresAt);
  }

  /// Araç bağlantısının sonucu. Yenilenen sertifika çalıştıysa yedeği atılır,
  /// çalışmadıysa yedeğe dönülür. Yenileme yoksa etkisizdir.
  Future<void> report({
    required String vin,
    required String accountId,
    required bool worked,
  }) async {
    final stored = await _vault.readStoredCertificate(
      accountId: accountId,
      vin: vin,
    );
    final previous = stored?.previous;
    // Yenileme, eski sertifikayla süren bir bağlantı sırasında bitmiş olabilir.
    if (stored == null ||
        previous == null ||
        !_same(_handedOut, stored.current)) {
      return;
    }
    if (!worked && _valid(previous, _clock()) == null) return;
    await _vault.saveStoredCertificate(
      accountId: accountId,
      vin: vin,
      phonePublicKey: (await _getPublicKey(
        accountId,
        'PhoneKey',
      )).trim().toLowerCase(),
      certificate: worked
          ? StoredCertificate(stored.current)
          : StoredCertificate(
              previous,
              rejected: stored.current,
              renewalTriedAt: _clock(),
            ),
      session: _vault.session,
    );
  }

  /// Saklı sertifikanın tarihleri; bilinmiyorsa `null`.
  Future<CertificateDates?> dates({
    required String vin,
    required String accountId,
  }) async {
    final stored = await _vault.readCertificate(accountId: accountId, vin: vin);
    return stored == null ? null : CertificateDates.read(stored);
  }

  static bool _isMissing(Object e) =>
      e is DigitalKeyMissingError ||
      (e is ApiHttpException && (e.statusCode == 400 || e.statusCode == 404));
}
