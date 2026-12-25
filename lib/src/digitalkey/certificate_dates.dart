/// Araç sertifikasının (0x21) geçerlilik tarihleri.
///
/// Kısa sertifikanın gövdesi: sürüm (1), kullanıcı (16), VIN (17), veriliş (6),
/// bitiş (6), bayraklar (8), açık anahtar (65). Geçerlilik tam bir yıldır.
/// Saatteki eşi: `CertificateDates` (OpenTo66WatchCore).
library;

class CertificateDates {
  const CertificateDates({required this.issuedAt, required this.expiresAt});

  final DateTime issuedAt;
  final DateTime expiresAt;

  static const int _issuedOffset = 34;
  static const int _expiresOffset = 40;

  /// Beklenen biçimde değilse `null`; o zaman tarihe dayalı karar verilmez.
  static CertificateDates? read(List<int> certificate) {
    final issued = _dateAt(certificate, _issuedOffset);
    final expires = _dateAt(certificate, _expiresOffset);
    if (issued == null || expires == null || !expires.isAfter(issued)) {
      return null;
    }
    return CertificateDates(issuedAt: issued, expiresAt: expires);
  }

  /// Saatin bildirdiği veya telefonda saklanan tarihler; eksik ya da tutarsızsa
  /// `null`.
  static CertificateDates? fromMillis(Object? issuedMs, Object? expiresMs) {
    if (issuedMs is! int || expiresMs is! int) return null;
    if (issuedMs < _earliestMs || expiresMs > _latestMs) return null;
    if (expiresMs <= issuedMs) return null;
    return CertificateDates(
      issuedAt: DateTime.fromMillisecondsSinceEpoch(issuedMs, isUtc: true),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expiresMs, isUtc: true),
    );
  }

  static final int _earliestMs = DateTime.utc(2020).millisecondsSinceEpoch;
  static final int _latestMs = DateTime.utc(2101).millisecondsSinceEpoch;

  /// Süresinin dörtte biri geçen sertifika yenilenir: bir yıllıkta yaklaşık üç
  /// ay. O gün olmazsa kalan dokuz ay boyunca yeniden denenir.
  DateTime get renewsAt => issuedAt.add(expiresAt.difference(issuedAt) ~/ 4);

  bool needsRenewal(DateTime now) => !now.isBefore(renewsAt);

  bool isExpired(DateTime now) => !now.isBefore(expiresAt);

  /// Dakika, saat, gün, ay, yıl (2 bayt, küçük uç önce); UTC.
  static DateTime? _dateAt(List<int> bytes, int offset) {
    if (bytes.length < offset + 6) return null;
    final minute = bytes[offset];
    final hour = bytes[offset + 1];
    final day = bytes[offset + 2];
    final month = bytes[offset + 3];
    final year = bytes[offset + 4] | bytes[offset + 5] << 8;
    if (year < 2020 || year > 2100 || month < 1 || month > 12) return null;
    final date = DateTime.utc(year, month, day, hour, minute);
    // DateTime taşan alanı sonraki güne/aya yuvarlar; bozuk tarih kabul edilmez.
    final exact =
        date.month == month &&
        date.day == day &&
        date.hour == hour &&
        date.minute == minute;
    return exact ? date : null;
  }
}
