import 'dart:typed_data';

/// Gerçek düzende (docs: `certificate_dates.dart`) ama sentetik içerikli 247
/// baytlık araç sertifikası. [fill] ayrı sertifikaları birbirinden ayırır.
Uint8List testCertificate({
  required DateTime issued,
  DateTime? expires,
  int fill = 7,
}) {
  final from = issued.toUtc();
  final to = (expires ?? DateTime.utc(from.year + 1, from.month, from.day))
      .toUtc();
  List<int> date(DateTime d) => [
    d.minute, d.hour, d.day, d.month, d.year & 0xff, d.year >> 8, //
  ];
  return Uint8List(247)
    ..fillRange(0, 247, fill)
    ..setAll(34, date(from))
    ..setAll(40, date(to))
    ..setAll(54, [0x04, for (var i = 0; i < 64; i++) 0xab]);
}
