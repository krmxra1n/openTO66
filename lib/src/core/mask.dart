/// Hassas veri maskeleme yardımcıları.
///
/// GÜVENLİK KURALI: Token, VIN, public key, sertifika, imza ve ham BLE payload
/// log/ekran çıktılarına açık yazılmamalıdır. Bu yardımcılar yalnızca
/// tanılama amaçlı kısaltılmış/maskelenmiş gösterim üretir.
library;

/// VIN'i maskeler: ilk 3 + son 2 karakter, arası yıldız.
String maskVin(String? vin) {
  if (vin == null || vin.isEmpty) return '—';
  final v = vin.trim();
  if (v.length <= 5) return '*' * v.length;
  return '${v.substring(0, 3)}${'*' * (v.length - 5)}${v.substring(v.length - 2)}';
}

/// Token/anahtar gibi uzun sırları maskeler: yalnızca uzunluk + son 4.
String maskSecret(String? secret) {
  if (secret == null || secret.isEmpty) return '—';
  final s = secret.trim();
  if (s.length <= 4) return '••••';
  return '•••• (${s.length}) …${s.substring(s.length - 4)}';
}

/// Ham bayt dizisini özetler: yalnızca uzunluk ve ilk bayt (komut id).
/// Payload içeriği (imza, challenge, public key) ASLA açılmaz.
String maskBytes(List<int>? bytes) {
  if (bytes == null || bytes.isEmpty) return 'len=0';
  final first = bytes.first.toRadixString(16).padLeft(2, '0');
  return 'len=${bytes.length} cmd=0x$first';
}

/// Plaka maskeleme: baştaki il kodu + sonu gizli.
String maskPlate(String? plate) {
  if (plate == null || plate.isEmpty) return '—';
  final p = plate.replaceAll(' ', '');
  if (p.length <= 2) return '*' * p.length;
  return '${p.substring(0, 2)} ${'*' * (p.length - 2)}';
}

/// Public key / sertifika hex'ini maskeler.
String maskHex(String? hex) {
  if (hex == null || hex.isEmpty) return '—';
  final h = hex.trim();
  if (h.length <= 8) return '•' * h.length;
  return '${h.substring(0, 4)}…${h.substring(h.length - 4)} (${h.length ~/ 2}B)';
}

/// Sunucudan gelen serbest metni (hata gövdesi vb.) ekrana/state'e koymadan önce
/// temizler: bilinen sırlar, Bearer/JWT, UUID, VIN benzeri, uzun hex ve uzun
/// base64 benzeri diziler maskelenir; boşluklar sadeleşir; en çok [maxLength]
/// karaktere kısaltılır. Ham değerler ASLA geri döndürülmez.
///
/// [secrets]: o anda bilinen ham değerler (VIN, kullanıcı kimliği, public key,
/// token). 4 karakterden kısa olanlar yok sayılır (yanlış eşleşmeyi önler).
String sanitizeServerText(
  String? text, {
  int maxLength = 160,
  Iterable<String> secrets = const <String>[],
}) {
  if (text == null) return '';
  var out = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (out.isEmpty) return '';

  // Bilinen sırlar önce (daha uzun olan önce: kısmi eşleşme artığı kalmasın).
  final known = secrets.where((s) => s.trim().length >= 4).toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  for (final s in known) {
    out = out.replaceAll(s, '<gizli>');
  }

  out = out
      .replaceAll(
        RegExp(r'bearer\s+\S+', caseSensitive: false),
        'Bearer <token>',
      )
      .replaceAll(
        RegExp(r'eyJ[A-Za-z0-9_-]{5,}(?:\.[A-Za-z0-9_-]+){1,2}'),
        '<jwt>',
      )
      .replaceAll(
        RegExp(
          r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b',
        ),
        '<kimlik>',
      )
      .replaceAll(
        // VIN benzeri: 17 alfanümerik, en az bir rakam (I/O/Q dışlaması yok:
        // sızıntıya karşı geniş tutulur).
        RegExp(r'\b(?=[A-Za-z0-9]*\d)[A-Za-z0-9]{17}\b'),
        '<VIN>',
      )
      .replaceAll(RegExp(r'\b[0-9a-fA-F]{32,}\b'), '<hex>')
      .replaceAll(RegExp(r'[A-Za-z0-9+/_=-]{40,}'), '<veri>');

  if (out.length > maxLength) {
    out = '${out.substring(0, maxLength - 1)}…';
  }
  return out;
}
