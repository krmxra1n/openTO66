/// Sürüş günlüğü biçimleyicileri (Türkçe, null → "—"; null 0'a ÇEVRİLMEZ).
library;

import '../cloud/drive_models.dart';
import 'ui_utils.dart' show fmtNum;

const _monthsShort = [
  'Oca',
  'Şub',
  'Mar',
  'Nis',
  'May',
  'Haz',
  'Tem',
  'Ağu',
  'Eyl',
  'Eki',
  'Kas',
  'Ara',
];
const _monthsLong = [
  'Ocak',
  'Şubat',
  'Mart',
  'Nisan',
  'Mayıs',
  'Haziran',
  'Temmuz',
  'Ağustos',
  'Eylül',
  'Ekim',
  'Kasım',
  'Aralık',
];
const _weekdays = ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];

String _two(int v) => v.toString().padLeft(2, '0');

String fmtClockHm(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

/// "21 Ara 2026"
String fmtDayMonthYear(DateTime d) =>
    '${d.day} ${_monthsShort[d.month - 1]} ${d.year}';

/// "21 Ara Pzt"
String fmtDayShort(DateTime d) =>
    '${d.day} ${_monthsShort[d.month - 1]} ${_weekdays[d.weekday - 1]}';

/// Dönem etiketi: Hafta "15–21 Ara 2026", Ay "Aralık 2026", Yıl "2026".
String fmtPeriodLabel(DrivePeriod p, DateTime start, DateTime end) {
  switch (p) {
    case DrivePeriod.year:
      return '${start.year}';
    case DrivePeriod.month:
      return '${_monthsLong[start.month - 1]} ${start.year}';
    case DrivePeriod.week:
      if (start.year != end.year) {
        return '${fmtDayMonthYear(start)} – ${fmtDayMonthYear(end)}';
      }
      if (start.month != end.month) {
        return '${start.day} ${_monthsShort[start.month - 1]} – '
            '${fmtDayMonthYear(end)}';
      }
      return '${start.day}–${fmtDayMonthYear(end)}';
  }
}

/// "21 Ara Pzt · 14:05–14:40" (gün değişirse iki tarih).
String fmtTimeRange(DateTime? a, DateTime? b) {
  if (a == null && b == null) return '—';
  if (a == null) return '${fmtDayShort(b!)} · –${fmtClockHm(b)}';
  if (b == null) return '${fmtDayShort(a)} · ${fmtClockHm(a)}';
  final sameDay = a.year == b.year && a.month == b.month && a.day == b.day;
  if (sameDay) return '${fmtDayShort(a)} · ${fmtClockHm(a)}–${fmtClockHm(b)}';
  return '${fmtDayShort(a)} ${fmtClockHm(a)} – ${fmtDayShort(b)} ${fmtClockHm(b)}';
}

String fmtKmOrDash(double? v) =>
    v == null ? '—' : '${fmtNum(v, digits: v.abs() < 100 ? 1 : 0)} km';

String fmtSpeedOrDash(double? v) => v == null ? '—' : '${fmtNum(v)} km/sa';

String fmtConsumptionOrDash(double? v) =>
    v == null ? '—' : '${fmtNum(v, digits: 1)} kWh/100 km';

String fmtKwhOrDash(double? v) =>
    v == null ? '—' : '${fmtNum(v, digits: 1)} kWh';

String fmtPctOrDash(double? v) => v == null ? '—' : '%${fmtNum(v)}';

String fmtScoreOrDash(double? v) => v == null ? '—' : fmtNum(v);

String fmtTempOrDash(double? v) =>
    v == null ? '—' : '${fmtNum(v, digits: 1)} °C';

/// Dakika → "1 sa 25 dk" / "25 dk"; büyük değerlerde "12 sa".
String fmtMinutesOrDash(double? minutes) {
  if (minutes == null) return '—';
  final m = minutes.round();
  if (m < 60) return '$m dk';
  final h = m ~/ 60, r = m % 60;
  return r == 0 || h >= 100 ? '$h sa' : '$h sa $r dk';
}

/// "%80 → %62"
String fmtSocRange(double? a, double? b) {
  if (a == null && b == null) return '—';
  return '${fmtPctOrDash(a)} → ${fmtPctOrDash(b)}';
}

/// Grafik kovası etiketi: hafta → gün (Pzt…), ay → gün aralığı (1–7),
/// yıl → ay (Oca…). Tarih yoksa ham etiket, o da yoksa sıra numarası.
String fmtBucketLabel(DrivePeriod p, DriveBucket b, int index) {
  final s = b.start;
  if (s != null) {
    switch (p) {
      case DrivePeriod.week:
        return _weekdays[s.weekday - 1];
      case DrivePeriod.year:
        return _monthsShort[s.month - 1];
      case DrivePeriod.month:
        final e = b.end;
        return e == null || e.day == s.day ? '${s.day}' : '${s.day}–${e.day}';
    }
  }
  return b.rawLabel ?? '${index + 1}';
}
