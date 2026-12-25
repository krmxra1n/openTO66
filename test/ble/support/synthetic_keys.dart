/// SADECE TEST İÇİN: sentetik P-256 anahtar/imza üretimi.
///
/// GÜVENLİK: Buradaki anahtarlar test için ÜRETİLMİŞTİR; gerçek VIN, gerçek
/// anahtar veya gerçek capture ASLA kullanılmaz. Bu dosya `lib/` altına
/// taşınmamalıdır (uygulama kodu imzalamaz; imza secure_key modülündedir).
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

final ECDomainParameters _domain = ECCurve_secp256r1();

/// Sentetik P-256 anahtar çifti.
class SyntheticKeyPair {
  SyntheticKeyPair._(this._priv, this.publicKey65);

  final ECPrivateKey _priv;

  /// `04‖X‖Y` (65 bayt).
  final Uint8List publicKey65;

  /// `X‖Y` (64 bayt, native `verifySignature` biçimi).
  Uint8List get publicKey64 => Uint8List.fromList(publicKey65.sublist(1));

  /// Etiketten DETERMİNİSTİK anahtar: d = SHA-256(etiket) mod (n-1) + 1.
  factory SyntheticKeyPair.fromLabel(String label) {
    final digest = SHA256Digest().process(
      Uint8List.fromList(utf8.encode('opento66-synthetic:$label')),
    );
    final d = _toBigInt(digest) % (_domain.n - BigInt.one) + BigInt.one;
    return SyntheticKeyPair._fromD(d);
  }

  /// pointycastle `ECKeyGenerator` ile üretilmiş anahtar. [random] verilirse
  /// (örn. `Random(42)`) sonuç tekrarlanabilir; testte güvenlik gerekmez.
  factory SyntheticKeyPair.generate([Random? random]) {
    final rnd = random ?? Random(1234);
    final seed = Uint8List.fromList(
      List<int>.generate(32, (_) => rnd.nextInt(256)),
    );
    final fortuna = FortunaRandom()..seed(KeyParameter(seed));
    final gen = ECKeyGenerator()
      ..init(ParametersWithRandom(ECKeyGeneratorParameters(_domain), fortuna));
    final pair = gen.generateKeyPair();
    final priv = pair.privateKey as ECPrivateKey;
    final pub = pair.publicKey as ECPublicKey;
    return SyntheticKeyPair._(priv, _encodePoint(pub.Q!));
  }

  factory SyntheticKeyPair._fromD(BigInt d) {
    final q = (_domain.G * d)!;
    return SyntheticKeyPair._(ECPrivateKey(d, _domain), _encodePoint(q));
  }

  /// SHA-256/ECDSA-P256, deterministik (RFC 6979); 64 bayt ham `r‖s` döner.
  Uint8List sign(Uint8List data) {
    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64));
    signer.init(true, PrivateKeyParameter<ECPrivateKey>(_priv));
    final sig = signer.generateSignature(data) as ECSignature;
    return Uint8List.fromList(<int>[..._to32(sig.r), ..._to32(sig.s)]);
  }

  /// `signMsg` benzeri: 128 karakter küçük harf hex.
  String signHex(Uint8List data) => toHex(sign(data));
}

Uint8List _encodePoint(ECPoint q) => Uint8List.fromList(<int>[
  0x04,
  ..._to32(q.x!.toBigInteger()!),
  ..._to32(q.y!.toBigInteger()!),
]);

BigInt _toBigInt(Uint8List bytes) {
  var v = BigInt.zero;
  for (final b in bytes) {
    v = (v << 8) | BigInt.from(b);
  }
  return v;
}

List<int> _to32(BigInt v) {
  final out = List<int>.filled(32, 0);
  var x = v;
  for (var i = 31; i >= 0; i--) {
    out[i] = (x & BigInt.from(0xFF)).toInt();
    x = x >> 8;
  }
  return out;
}

/// Küçük harf hex.
String toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Hex → bayt (yalnızca testte sabit vektörler için).
Uint8List fromHex(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(2 * i, 2 * i + 2), radix: 16);
  }
  return out;
}
