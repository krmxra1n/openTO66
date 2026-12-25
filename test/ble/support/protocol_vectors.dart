/// SADECE TEST İÇİN: sentetik protokol yükleri (0x22/0x26 üreticileri).
///
/// Gerçek araç verisi içermez; imzalar sentetik anahtarla üretilir.
library;

import 'dart:typed_data';

import 'synthetic_keys.dart';

/// 6 bayt küçük-endian sayaç.
Uint8List counter6(int value) {
  final b = Uint8List(6);
  var v = value;
  for (var i = 0; i < 6; i++) {
    b[i] = v & 0xFF;
    v >>= 8;
  }
  return b;
}

/// Düzgün sıralı 15 bayt: 1, 2, ..., 15 (alan eşlemesi testleri için).
Uint8List sequentialStatus() =>
    Uint8List.fromList(List<int>.generate(15, (i) => i + 1));

/// 0x26 car→app (85 B): 15 B durum ‖ 6 B LE sayaç ‖ 64 B imza (signed=[0:21]).
Uint8List buildCarStatusPayload(
  SyntheticKeyPair sam, {
  required int counter,
  Uint8List? status,
}) {
  final st = status ?? sequentialStatus();
  assert(st.length == 15);
  final signed = Uint8List.fromList(<int>[...st, ...counter6(counter)]);
  final sig = sam.sign(signed);
  return Uint8List.fromList(<int>[...signed, ...sig]);
}

/// 0x22 car→app (80 B): 10 B app challenge ‖ 6 B LE sayaç ‖ 64 B imza (signed=[0:16]).
Uint8List buildCarSignedChallengePayload(
  SyntheticKeyPair sam, {
  required Uint8List appChallenge,
  required int counter,
}) {
  assert(appChallenge.length == 10);
  final signed = Uint8List.fromList(<int>[
    ...appChallenge,
    ...counter6(counter),
  ]);
  final sig = sam.sign(signed);
  return Uint8List.fromList(<int>[...signed, ...sig]);
}

/// GELEN (car→app) tek/çok bloklu HLc blokları: offset 2–3 = totalLength,
/// 4–5 = dataLength (statik asimetrik düzen). Bloklar `HlcCodec.encode`
/// çıktısından, alanlar yer değiştirilerek üretilir.
List<Uint8List> toIncomingOrder(List<Uint8List> outgoingBlocks) {
  return outgoingBlocks.map((b) {
    final c = Uint8List.fromList(b);
    final t0 = c[2], t1 = c[3];
    c[2] = c[4];
    c[3] = c[5];
    c[4] = t0;
    c[5] = t1;
    return c;
  }).toList();
}
