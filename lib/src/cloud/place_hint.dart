/// Google yer kimliğinden (`ftid`, `!1s0x…:0x…`) yaklaşık konum.
///
/// Telefondan paylaşılan Google bağlantıları koordinat taşımaz; yer adı ve bu
/// kimlik bulunur. Kimliğin ilk yarısı bir S2 hücresidir. Bilinen yerlerde
/// 100 m ile 2,5 km arası saptığı ölçüldü: hedef olarak KULLANILMAZ, yalnızca
/// adres aramasını yönlendirir ve bulunan yeri doğrular.
library;

import 'dart:math' as math;

typedef GeoPoint = ({double lat, double lng});

final RegExp _placeId = RegExp(r'(?:^|1s|ftid=)0x([0-9a-f]{1,16}):0x[0-9a-f]+');

/// Bağlantı metnindeki ilk yer kimliğinin yaklaşık konumu; yoksa null.
GeoPoint? placeHintFromUrl(String url) {
  final text = url.toLowerCase().replaceAll('%3a', ':');
  final m = _placeId.firstMatch(text);
  if (m == null) return null;
  return s2CellCenter(BigInt.parse(m.group(1)!, radix: 16));
}

/// S2 hücresinin merkezi; geçersiz kimlikte null.
GeoPoint? s2CellCenter(BigInt id) {
  if (id <= BigInt.zero || id.bitLength > 64) return null;
  final face = (id >> 61).toInt();
  if (face > 5) return null;
  var trailing = 0;
  while ((id >> trailing).isEven) {
    trailing++;
  }
  if (trailing.isOdd || trailing > 60) return null;
  final level = 30 - trailing ~/ 2;

  const posToIj = [
    [0, 1, 3, 2],
    [0, 2, 3, 1],
    [3, 2, 0, 1],
    [3, 1, 0, 2],
  ];
  const posToOrientation = [1, 0, 0, 3];
  var orientation = face & 1;
  var i = 0, j = 0;
  for (var k = 0; k < level; k++) {
    final pos = ((id >> (59 - 2 * k)) & BigInt.from(3)).toInt();
    final ij = posToIj[orientation][pos];
    i = (i << 1) | (ij >> 1);
    j = (j << 1) | (ij & 1);
    orientation ^= posToOrientation[pos];
  }
  final size = 1 << level;
  double uv(int v) {
    final s = (v + .5) / size;
    return s >= .5 ? (4 * s * s - 1) / 3 : (1 - 4 * (1 - s) * (1 - s)) / 3;
  }

  final u = uv(i), v = uv(j);
  final (x, y, z) = switch (face) {
    0 => (1.0, u, v),
    1 => (-u, 1.0, v),
    2 => (-u, -v, 1.0),
    3 => (-1.0, -v, -u),
    4 => (v, -1.0, -u),
    _ => (v, u, -1.0),
  };
  return (
    lat: math.atan2(z, math.sqrt(x * x + y * y)) * 180 / math.pi,
    lng: math.atan2(y, x) * 180 / math.pi,
  );
}

/// İki nokta arası kuş uçuşu uzaklık (km).
double distanceKm(GeoPoint a, GeoPoint b) {
  double rad(double d) => d * math.pi / 180;
  final h =
      math.pow(math.sin(rad(b.lat - a.lat) / 2), 2) +
      math.cos(rad(a.lat)) *
          math.cos(rad(b.lat)) *
          math.pow(math.sin(rad(b.lng - a.lng) / 2), 2);
  return 12742 * math.asin(math.min(1, math.sqrt(h)));
}
