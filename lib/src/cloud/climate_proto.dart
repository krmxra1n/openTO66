/// SAF DART manuel protobuf + gRPC çerçeveleme (iklim servisi).
///
/// Şema (docs/BULUT.md):
///   GetClimateControlRequest        { string vin = 1; }
///   ClimateControlCommandRequest    { string vin = 1; HvacInfo hvac = 2; }
///   HvacInfo                        { bool activate = 1; Temperature mainTemperature = 2; }
///   Temperature                     { float value = 1; }
///   ClimateControlStatusResponse    { HvacInfo hvac = 1; }
///
/// proto3: `activate=false` alanı YAZILMAZ (varsayılan değer).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'models.dart';

/// Protobuf / gRPC çerçeve çözümleme hatası.
class ClimateProtoException implements Exception {
  const ClimateProtoException([this.message = 'İklim yanıtı çözümlenemedi.']);

  final String message;

  @override
  String toString() => 'ClimateProtoException: $message';
}

// ---------------------------------------------------------------------------
// Encode
// ---------------------------------------------------------------------------

List<int> _varint(int value) {
  if (value < 0) throw RangeError('Geçersiz varint değeri.');
  final out = <int>[];
  var rest = value;
  do {
    var byte = rest & 0x7f;
    rest >>= 7;
    if (rest > 0) byte |= 0x80;
    out.add(byte);
  } while (rest > 0);
  return out;
}

List<int> _tag(int field, int wireType) => _varint((field << 3) | wireType);

List<int> _lengthDelimited(int field, List<int> bytes) => [
  ..._tag(field, 2),
  ..._varint(bytes.length),
  ...bytes,
];

List<int> _stringField(int field, String value) =>
    _lengthDelimited(field, utf8.encode(value));

List<int> _boolField(int field, bool value) =>
    value ? [..._tag(field, 0), 1] : const <int>[];

List<int> _floatField(int field, double value) {
  final data = ByteData(4)..setFloat32(0, value, Endian.little);
  return [..._tag(field, 5), ...data.buffer.asUint8List()];
}

/// `HvacInfo{activate=1, mainTemperature=2{value=1}}`.
Uint8List encodeHvacInfo({
  required bool activate,
  required double temperatureC,
}) {
  return Uint8List.fromList([
    ..._boolField(1, activate),
    ..._lengthDelimited(2, _floatField(1, temperatureC)),
  ]);
}

/// `GetClimateControlRequest{vin=1}`.
Uint8List encodeGetClimateControlRequest(String vin) =>
    Uint8List.fromList(_stringField(1, vin));

/// `ClimateControlCommandRequest{vin=1, HvacInfo=2}`.
Uint8List encodeClimateControlCommandRequest({
  required String vin,
  required bool activate,
  required double temperatureC,
}) {
  return Uint8List.fromList([
    ..._stringField(1, vin),
    ..._lengthDelimited(
      2,
      encodeHvacInfo(activate: activate, temperatureC: temperatureC),
    ),
  ]);
}

// ---------------------------------------------------------------------------
// gRPC çerçeve (1 bayt sıkıştırma bayrağı + 4 bayt BE uzunluk + yük)
// ---------------------------------------------------------------------------

/// Yükü gRPC mesaj çerçevesine sarar (sıkıştırma yok).
Uint8List grpcFrame(List<int> payload) {
  final out = Uint8List(5 + payload.length);
  final bd = ByteData.sublistView(out);
  bd.setUint8(0, 0);
  bd.setUint32(1, payload.length, Endian.big);
  out.setRange(5, out.length, payload);
  return out;
}

/// Parça parça gelen gRPC verisinden tam mesajları ayıklar.
class GrpcFrameDecoder {
  Uint8List _buf = Uint8List(0);

  /// [chunk] ekler; tamamlanan mesaj yüklerini sırayla döndürür.
  /// Sıkıştırılmış çerçevede [ClimateProtoException] fırlatır.
  List<Uint8List> add(List<int> chunk) {
    _buf = Uint8List.fromList([..._buf, ...chunk]);
    final messages = <Uint8List>[];
    var offset = 0;
    while (_buf.length - offset >= 5) {
      final bd = ByteData.sublistView(_buf, offset);
      final compressed = bd.getUint8(0);
      final length = bd.getUint32(1, Endian.big);
      if (_buf.length - offset < 5 + length) break;
      if (compressed != 0) {
        throw const ClimateProtoException(
          'İklim yanıtı sıkıştırılmış; çözümlenemedi.',
        );
      }
      messages.add(
        Uint8List.fromList(_buf.sublist(offset + 5, offset + 5 + length)),
      );
      offset += 5 + length;
    }
    if (offset > 0) _buf = Uint8List.fromList(_buf.sublist(offset));
    return messages;
  }
}

// ---------------------------------------------------------------------------
// Decode
// ---------------------------------------------------------------------------

/// Çözülmüş tek alan.
class ProtoField {
  const ProtoField(this.wireType, this.varint, this.bytes);

  final int wireType;

  /// wireType 0 değeri.
  final int varint;

  /// wireType 1/2/5 ham baytları.
  final Uint8List bytes;
}

/// Mesajı alan numarasına göre gruplar (`decodeFields`).
Map<int, List<ProtoField>> decodeProtoFields(Uint8List buffer) {
  final fields = <int, List<ProtoField>>{};
  var offset = 0;

  int readVarint() {
    var result = 0;
    var shift = 0;
    for (var i = offset; i < buffer.length && i < offset + 10; i++) {
      final byte = buffer[i];
      result |= (byte & 0x7f) << shift;
      if ((byte & 0x80) == 0) {
        offset = i + 1;
        return result;
      }
      shift += 7;
    }
    throw const ClimateProtoException();
  }

  Uint8List take(int n) {
    if (n < 0 || offset + n > buffer.length) {
      throw const ClimateProtoException();
    }
    final out = Uint8List.sublistView(buffer, offset, offset + n);
    offset += n;
    return out;
  }

  while (offset < buffer.length) {
    final tag = readVarint();
    final field = tag >> 3;
    final wire = tag & 7;
    ProtoField value;
    switch (wire) {
      case 0:
        value = ProtoField(0, readVarint(), Uint8List(0));
      case 1:
        value = ProtoField(1, 0, take(8));
      case 2:
        value = ProtoField(2, 0, take(readVarint()));
      case 5:
        value = ProtoField(5, 0, take(4));
      default:
        throw const ClimateProtoException();
    }
    fields.putIfAbsent(field, () => []).add(value);
  }
  return fields;
}

Uint8List? _messageField(Map<int, List<ProtoField>> f, int n) {
  final list = f[n];
  if (list == null) return null;
  for (final e in list) {
    if (e.wireType == 2) return e.bytes;
  }
  return null;
}

/// `ClimateControlStatusResponse` çözer.
///
/// HvacInfo yoksa `available=false`. `activate` yoksa false (proto3 varsayılanı).
/// Sıcaklık float32 LE; sonlu değilse null.
ClimateStatus decodeClimateStatus(Uint8List message) {
  final wrapper = decodeProtoFields(message);
  final hvacBytes = _messageField(wrapper, 1);
  if (hvacBytes == null) {
    return const ClimateStatus(available: false, reason: 'NO_HVAC_INFO');
  }
  final hvac = decodeProtoFields(hvacBytes);
  var activate = false;
  for (final e in hvac[1] ?? const <ProtoField>[]) {
    if (e.wireType == 0) {
      activate = e.varint != 0;
      break;
    }
  }
  double? temperature;
  final tempBytes = _messageField(hvac, 2);
  if (tempBytes != null) {
    final tf = decodeProtoFields(tempBytes);
    for (final e in tf[1] ?? const <ProtoField>[]) {
      if (e.wireType == 5 && e.bytes.length == 4) {
        final v = ByteData.sublistView(e.bytes).getFloat32(0, Endian.little);
        temperature = v.isFinite ? v : null;
        break;
      }
    }
  }
  return ClimateStatus(
    available: true,
    activate: activate,
    temperatureC: temperature,
  );
}
