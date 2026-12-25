// Şarj testleri için sentetik örnek üreticileri (gerçek VIN/plaka/konum YOK).

import 'package:opento66/src/charging/charge_models.dart';

/// Sabit başlangıç zamanı (yerel saat; test makinesinden bağımsız).
final DateTime t0 = DateTime(2026, 12, 21, 14, 0);

/// [minutes] dakika sonraki örnek.
ChargeSample sample(
  num minutes, {
  int? soc,
  double? kwh,
  double? km,
  bool charging = true,
  String? mode,
}) => ChargeSample(
  at: t0.add(Duration(seconds: (minutes * 60).round())),
  soc: soc,
  energyKwh: kwh,
  rangeKm: km,
  charging: charging,
  chargeModeRaw: mode ?? (charging ? 'CHRGMODE_CHARGE' : 'CHRGMODE_STANDBY'),
);

/// Sabit güçle şarj: her [stepMin] dakikada bir örnek. Enerji [e0]'dan başlar;
/// yüzde = enerji / [capacity] (yuvarlanır); menzil = 2.4 km / %.
List<ChargeSample> linearCharge({
  double kw = 11,
  int count = 16,
  int stepMin = 3,
  double e0 = 30.4,
  double capacity = 80,
  num startMin = 0,
  bool withEnergy = true,
  bool withRange = true,
}) {
  return [
    for (var i = 0; i < count; i++)
      () {
        final minutes = startMin + i * stepMin;
        final e = e0 + kw * (i * stepMin) / 60;
        final pct = e / capacity * 100;
        return sample(
          minutes,
          soc: pct.round(),
          kwh: withEnergy ? double.parse(e.toStringAsFixed(2)) : null,
          km: withRange ? double.parse((pct * 2.4).toStringAsFixed(1)) : null,
        );
      }(),
  ];
}

/// GERÇEK araçta görülen örüntü (sentetik zamanlarla): araç kesintisiz şarj
/// olurken (≈8,3 kW AC, 32,5 dk'da 37,44 → 41,92 kWh) kısa süreliğine
/// STANDBY ve ERROR bildirip tekrar CHARGE'a dönüyor.
///
/// Kesinti: 18. dk son CHARGE, 19,5 STANDBY, 21 ERROR, 22 CHARGE → 4 dk.
/// Enerji HAM (yuvarlanmamış) değerlerdir; kesinti örneklerinde de akar.
List<ChargeSample> realInterrupted() {
  const rows = <(double, String)>[
    (0, 'CHRGMODE_CHARGE'),
    (3, 'CHRGMODE_CHARGE'),
    (6, 'CHRGMODE_CHARGE'),
    (9, 'CHRGMODE_CHARGE'),
    (12, 'CHRGMODE_CHARGE'),
    (15, 'CHRGMODE_CHARGE'),
    (18, 'CHRGMODE_CHARGE'),
    (19.5, 'CHRGMODE_STANDBY'),
    (21, 'CHRGMODE_ERROR'),
    (22, 'CHRGMODE_CHARGE'),
    (25, 'CHRGMODE_CHARGE'),
    (28, 'CHRGMODE_CHARGE'),
    (31, 'CHRGMODE_CHARGE'),
    (32.5, 'CHRGMODE_CHARGE'),
  ];
  return [
    for (final (min, mode) in rows)
      () {
        final e = 37.44 + (41.92 - 37.44) * min / 32.5; // ≈ 8,27 kW
        return sample(
          min,
          soc: (e / 77.6 * 100).round(),
          kwh: double.parse(e.toStringAsFixed(2)),
          km: double.parse((e / 77.6 * 100 * 2.2).toStringAsFixed(1)),
          charging: mode == 'CHRGMODE_CHARGE',
          mode: mode,
        );
      }(),
  ];
}
