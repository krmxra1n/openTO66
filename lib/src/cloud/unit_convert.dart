/// Telemetri birim çevirileri (saf Dart).
library;

/// Birimli değer: gösterim değeri + birim + ham (SI) değer.
class UnitValue {
  const UnitValue({required this.value, required this.unit, required this.raw});

  /// Kullanıcı tercihine göre çevrilmiş değer.
  final double value;

  /// Gösterim birimi: kPa, psi, bar, °C, °F, km, mi.
  final String unit;

  /// Ham değer (kPa / °C / km).
  final double raw;

  @override
  String toString() => '$value $unit';

  @override
  bool operator ==(Object other) =>
      other is UnitValue &&
      other.value == value &&
      other.unit == unit &&
      other.raw == raw;

  @override
  int get hashCode => Object.hash(value, unit, raw);
}

/// JSON değerini sayıya çevirir; boş/geçersiz/sonsuz ise null.
double? numberOrNull(Object? value) {
  if (value == null) return null;
  if (value is num) {
    final d = value.toDouble();
    return d.isFinite ? d : null;
  }
  final text = value.toString().trim();
  if (text.isEmpty) return null;
  final d = double.tryParse(text);
  return (d != null && d.isFinite) ? d : null;
}

/// JS `Math.round(v * 10^digits) / 10^digits` karşılığı.
double roundTo(double value, [int digits = 1]) {
  var factor = 1.0;
  for (var i = 0; i < digits; i++) {
    factor *= 10;
  }
  return (value * factor).roundToDouble() / factor;
}

UnitValue? convertPressureFromKpa(Object? rawKpa, String? preferredUnit) {
  final raw = numberOrNull(rawKpa);
  if (raw == null) return null;
  final unit = (preferredUnit ?? '').toLowerCase();
  if (unit.contains('psi')) {
    return UnitValue(
      value: roundTo(raw * 0.1450377377, 1),
      unit: 'psi',
      raw: raw,
    );
  }
  if (unit.contains('bar')) {
    return UnitValue(value: roundTo(raw / 100, 2), unit: 'bar', raw: raw);
  }
  return UnitValue(value: roundTo(raw, 0), unit: 'kPa', raw: raw);
}

UnitValue? convertTemperatureFromCelsius(Object? rawC, String? preferredUnit) {
  final raw = numberOrNull(rawC);
  if (raw == null) return null;
  final unit = (preferredUnit ?? '').toLowerCase();
  if (unit.contains('fahrenheit') || unit == 'f') {
    return UnitValue(value: roundTo(raw * 9 / 5 + 32, 1), unit: '°F', raw: raw);
  }
  return UnitValue(value: roundTo(raw, 1), unit: '°C', raw: raw);
}

UnitValue? convertDistanceFromKm(Object? rawKm, String? preferredUnit) {
  final raw = numberOrNull(rawKm);
  if (raw == null) return null;
  final unit = (preferredUnit ?? '').toLowerCase();
  if (unit.contains('mile')) {
    return UnitValue(value: roundTo(raw * 0.621371, 0), unit: 'mi', raw: raw);
  }
  return UnitValue(value: roundTo(raw, 0), unit: 'km', raw: raw);
}

String? friendlyDriveMode(Object? value) {
  final raw = (value ?? '').toString().trim();
  if (raw.isEmpty) return null;
  const labels = {
    'DRIVEMODE_COMFORT': 'Konfor',
    'DRIVEMODE_ECO': 'Eko',
    'DRIVEMODE_SPORT': 'Spor',
    'DRIVEMODE_SNOW': 'Kar',
    'DRIVEMODE_OFFROAD': 'Arazi',
    'DRIVEMODE_INDIVIDUAL': 'Bireysel',
  };
  return labels[raw] ?? raw.replaceFirst(RegExp(r'^DRIVEMODE_'), '');
}

/// OBC şarj modu enum'u. Değer kümesi resmi uygulamanın derlenmiş
/// string'lerinden çıkarıldı (CHRGMODE_CHARGE, READY2CHARGE, PRECHARGE, INIT,
/// STANDBY, ERROR, SNA). Eski tahmini adlar (CHARGING/COMPLETE/FAULT) geriye
/// dönük uyumluluk için tutulur. Eşleşme büyük/küçük harfe duyarsızdır.
const Map<String, String> _chargeModeLabels = {
  'CHRGMODE_CHARGE': 'Şarj oluyor',
  'CHRGMODE_CHARGING': 'Şarj oluyor',
  'CHRGMODE_PRECHARGE': 'Şarj başlıyor',
  'CHRGMODE_READY2CHARGE': 'Şarja hazır',
  'CHRGMODE_INIT': 'Şarj hazırlanıyor',
  'CHRGMODE_STANDBY': 'Beklemede',
  'CHRGMODE_COMPLETE': 'Tamamlandı',
  'CHRGMODE_COMPLETED': 'Tamamlandı',
  'CHRGMODE_ERROR': 'Şarj hatası',
  'CHRGMODE_FAULT': 'Şarj hatası',
};

String? friendlyChargeMode(Object? value) {
  final raw = (value ?? '').toString().trim();
  if (raw.isEmpty) return null;
  final key = raw.toUpperCase();
  // SNA = sinyal yok; bilgi taşımaz.
  if (key == 'CHRGMODE_SNA') return null;
  return _chargeModeLabels[key] ??
      raw.replaceFirst(RegExp(r'^CHRGMODE_', caseSensitive: false), '');
}

/// Araç aktif olarak şarj oluyor mu (ön şarj dahil).
bool isChargingMode(Object? value) {
  final key = (value ?? '').toString().trim().toUpperCase();
  return key == 'CHRGMODE_CHARGE' ||
      key == 'CHRGMODE_CHARGING' ||
      key == 'CHRGMODE_PRECHARGE';
}

/// Araç durumu enum'u. Gerçek değerler resmi uygulamadan: VehStat_On,
/// _Driving, _PreDriving, _PreOn, _Awake, _Sleep, _DeepSleep,
/// _PartialNetwork, _Diagnostics, _SNA. Eşleşme büyük/küçük harfe duyarsızdır.
const Map<String, String> _vehicleStatusLabels = {
  'VEHSTAT_SNA': 'Bilinmiyor',
  'VEHSTAT_ON': 'Açık',
  'VEHSTAT_PREON': 'Açılıyor',
  'VEHSTAT_DRIVING': 'Sürüşte',
  'VEHSTAT_PREDRIVING': 'Sürüşe hazırlanıyor',
  'VEHSTAT_AWAKE': 'Uyanık',
  'VEHSTAT_SLEEP': 'Uykuda',
  'VEHSTAT_DEEPSLEEP': 'Derin uykuda',
  'VEHSTAT_PARTIALNETWORK': 'Kısmi uyanık',
  'VEHSTAT_DIAGNOSTICS': 'Teşhis modu',
  'VEHSTAT_OFF': 'Kapalı',
  'VEHSTAT_READY': 'Hazır',
  'VEHSTAT_PARKED': 'Park halinde',
};

String? friendlyVehicleStatus(Object? value) {
  final raw = (value ?? '').toString().trim();
  if (raw.isEmpty) return null;
  return _vehicleStatusLabels[raw.toUpperCase()] ??
      raw.replaceFirst(RegExp(r'^VehStat_', caseSensitive: false), '');
}
