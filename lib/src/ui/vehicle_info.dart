/// Araç bilgisi alt sayfaları ve özet metinleri (Araç ve Diğer sekmeleri).
library;

import 'package:flutter/material.dart';

import '../cloud/models.dart';
import 'info_sheet.dart';
import 'ui_utils.dart';

const _tireLabels = <TirePosition, String>{
  TirePosition.frontLeft: 'Sol ön',
  TirePosition.frontRight: 'Sağ ön',
  TirePosition.rearLeft: 'Sol arka',
  TirePosition.rearRight: 'Sağ arka',
};

/// En düşük lastik basıncı ("En az 2,4 bar"); veri yoksa "—".
String tiresLine(VehicleSummary? s) {
  UnitValue? low;
  for (final p in TirePosition.values) {
    final v = s?.tires[p]?.pressure;
    if (v != null && (low == null || v.value < low.value)) low = v;
  }
  return low == null ? '—' : 'En az ${fmtUnit(low, digits: 1)}';
}

void showTiresSheet(BuildContext context, VehicleSummary s) => showInfoSheet(
  context,
  title: 'Lastikler',
  rows: [
    for (final pos in TirePosition.values)
      (
        _tireLabels[pos]!,
        '${fmtUnit(s.tires[pos]?.pressure, digits: 1)} · '
            '${fmtUnit(s.tires[pos]?.temperature)}',
      ),
  ],
  footnote: 'Basınç · sıcaklık',
);

void showStatusSheet(BuildContext context, VehicleSummary s) => showInfoSheet(
  context,
  title: 'Araç durumu',
  rows: [
    ('Araç durumu', s.vehicleStatus ?? '—'),
    if (s.odometer case final o?) ('Toplam mesafe', fmtOdometer(o)),
    ('Sürüş modu', s.driveMode ?? '—'),
    ('Şarj modu', s.chargeMode ?? '—'),
    ('12V akü', fmtPercent(s.lowVoltagePercent)),
    ('Batarya sıcaklığı', fmtUnit(s.batteryTemperature, digits: 1)),
    ('İç sıcaklık', fmtUnit(s.insideTemp, digits: 1)),
    ('Dış sıcaklık', fmtUnit(s.outsideTemp, digits: 1)),
    ('Fren uyarısı', fmtBool(s.brakeWarning, yes: 'Var', no: 'Yok')),
    ('Motor uyarısı', fmtBool(s.engineWarning, yes: 'Var', no: 'Yok')),
    ('Yazılım sürümü', s.softwareVersion ?? '—'),
  ],
);
