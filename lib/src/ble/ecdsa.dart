/// ECDSA P-256 / SHA-256 DOĞRULAMA (saf Dart, pointycastle).
///
/// Sözleşme (kriptografi ve imza dilimleri):
///  * imza: 64 bayt ham `r‖s` (DER DEĞİL, ASCII hex DEĞİL),
///  * public key: 65 bayt `04‖X‖Y` ya da 64 bayt `X‖Y` (native `verifySignature`
///    biçimi — 0x04 öneki yok),
///  * özet: SHA-256, mesaj ham bayt olarak verilir (imzalanan bölge).
///
/// Bu dosya YALNIZCA doğrular. İmzalama (private key) secure_key modülündedir;
/// test imzaları `test/ble/support/synthetic_keys.dart` ile üretilir.
library;

import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'ble_errors.dart';

/// P-256 ECDSA doğrulama yardımcıları.
class EcdsaP256 {
  EcdsaP256._();

  /// Ham imza uzunluğu (r‖s).
  static const int signatureLength = 64;

  /// `04‖X‖Y` uzunluğu.
  static const int uncompressedPublicKeyLength = 65;

  /// `X‖Y` uzunluğu.
  static const int rawPublicKeyLength = 64;

  static final ECDomainParameters _domain = ECCurve_secp256r1();

  /// Public key'i (65 B `04‖X‖Y` veya 64 B `X‖Y`) çözer ve eğri üzerinde
  /// olduğunu doğrular. Geçersizse [BleMessageException].
  static ECPublicKey decodePublicKey(Uint8List pub) {
    final Uint8List xy;
    if (pub.length == uncompressedPublicKeyLength) {
      if (pub[0] != 0x04) {
        throw const BleMessageException('Public key 0x04 ile başlamalı.');
      }
      xy = Uint8List.sublistView(pub, 1);
    } else if (pub.length == rawPublicKeyLength) {
      xy = pub;
    } else {
      throw const BleMessageException(
        'Public key 64 (X‖Y) veya 65 (04‖X‖Y) bayt olmalı.',
      );
    }
    final x = _bytesToBigInt(Uint8List.sublistView(xy, 0, 32));
    final y = _bytesToBigInt(Uint8List.sublistView(xy, 32, 64));

    final curve = _domain.curve;
    final ECFieldElement fx;
    final ECFieldElement fy;
    try {
      // Alan dışı koordinat (>= p) için fromBigInteger ArgumentError fırlatır.
      fx = curve.fromBigInteger(x);
      fy = curve.fromBigInteger(y);
    } on ArgumentError {
      throw const BleMessageException('Public key koordinatı alan dışında.');
    }
    // y² == x³ + ax + b
    final lhs = fy * fy;
    final rhs = fx * fx * fx + curve.a! * fx + curve.b!;
    if (lhs.toBigInteger() != rhs.toBigInteger()) {
      throw const BleMessageException(
        'Public key P-256 eğrisi üzerinde değil.',
      );
    }
    final point = curve.createPoint(x, y);
    if (point.isInfinity) {
      throw const BleMessageException('Public key sonsuz noktası olamaz.');
    }
    return ECPublicKey(point, _domain);
  }

  /// [pub] (65 B veya 64 B) → 64 bayt `X‖Y` (secure_key `verifySignature`
  /// girdisi için; baştaki 0x04 atılır). Geçersizse [BleMessageException].
  static Uint8List toRawPublicKey(Uint8List pub) {
    decodePublicKey(pub); // biçim + eğri denetimi
    return Uint8List.fromList(
      pub.length == uncompressedPublicKeyLength ? pub.sublist(1) : pub,
    );
  }

  /// SHA-256/ECDSA-P256 doğrular. [data] imzalanan ham baytlardır; [sig64]
  /// ham `r‖s`; [pub] 65 B `04‖X‖Y` veya 64 B `X‖Y`.
  ///
  /// Biçim hatası dahil HER başarısız durumda `false` döner (güvenilmeyen
  /// araç verisi üzerinde istisna sızdırmaz). Anahtarın kendisini ayrıca
  /// doğrulamak için [decodePublicKey] kullanın.
  static bool verify(Uint8List data, Uint8List sig64, Uint8List pub) {
    if (sig64.length != signatureLength) return false;
    try {
      final key = decodePublicKey(pub);
      final r = _bytesToBigInt(Uint8List.sublistView(sig64, 0, 32));
      final s = _bytesToBigInt(Uint8List.sublistView(sig64, 32, 64));
      final signer = ECDSASigner(SHA256Digest());
      signer.init(false, PublicKeyParameter<ECPublicKey>(key));
      return signer.verifySignature(data, ECSignature(r, s));
    } on BleProtocolException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// `signMsg` çıktısını (128 karakter hex, küçük/büyük harf) 64 bayta çevirir.
  /// BLE'ye YAZMADAN ÖNCE çağrılmalıdır (payload'da ASCII hex yoktur).
  static Uint8List hexDecodeSignature(String hex) {
    final bytes = _hexDecode(hex.trim());
    if (bytes.length != signatureLength) {
      throw const BleMessageException('İmza hex dizesi 128 karakter olmalı.');
    }
    return bytes;
  }

  /// `getPublicKey` çıktısını (130 karakter hex, `04‖X‖Y`) 65 bayta çevirir.
  static Uint8List hexDecodePublicKey(String hex) {
    final bytes = _hexDecode(hex.trim());
    if (bytes.length != uncompressedPublicKeyLength) {
      throw const BleMessageException(
        'Public key hex dizesi 130 karakter olmalı.',
      );
    }
    return bytes;
  }

  // -- yardımcılar -----------------------------------------------------------

  static BigInt _bytesToBigInt(Uint8List bytes) {
    var v = BigInt.zero;
    for (final b in bytes) {
      v = (v << 8) | BigInt.from(b);
    }
    return v;
  }

  static Uint8List _hexDecode(String hex) {
    if (hex.isEmpty || hex.length.isOdd) {
      throw const BleMessageException('Geçersiz hex dizesi.');
    }
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final hi = _nibble(hex.codeUnitAt(2 * i));
      final lo = _nibble(hex.codeUnitAt(2 * i + 1));
      if (hi < 0 || lo < 0) {
        throw const BleMessageException('Geçersiz hex karakteri.');
      }
      out[i] = (hi << 4) | lo;
    }
    return out;
  }

  static int _nibble(int c) {
    if (c >= 0x30 && c <= 0x39) return c - 0x30; // 0-9
    if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10; // a-f
    if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10; // A-F
    return -1;
  }
}

/// Kısa yol: [EcdsaP256.hexDecodeSignature].
Uint8List hexDecodeSignature(String signMsgHex) =>
    EcdsaP256.hexDecodeSignature(signMsgHex);
