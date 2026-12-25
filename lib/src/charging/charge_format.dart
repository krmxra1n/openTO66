/// Şarj ekranları için Türkçe biçimleme yardımcıları (saf Dart).
library;

String _comma(String s) => s.replaceAll('.', ',');

/// 11.24 → "11,2".
String fmtDecimal(double v, {int digits = 1}) =>
    _comma(v.toStringAsFixed(digits));

/// "11,2 kW".
String fmtKw(double kw) => '${fmtDecimal(kw)} kW';

/// "+8,4 kWh" (işaret [signed] ile).
String fmtKwh(double kwh, {bool signed = false, int digits = 1}) =>
    '${signed && kwh >= 0 ? '+' : ''}${fmtDecimal(kwh, digits: digits)} kWh';

/// "+27 km".
String fmtKmDelta(double km) => '${km >= 0 ? '+' : ''}${km.round()} km';

/// "3 sa 40 dk", "46 dk", "1 dk" (en az 1 dk), "—" (null).
String fmtDuration(Duration? d) {
  if (d == null) return '—';
  var minutes = (d.inSeconds / 60).round();
  if (minutes < 1) minutes = d.inSeconds > 0 ? 1 : 0;
  if (minutes < 60) return '$minutes dk';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h sa' : '$h sa $m dk';
}

/// "15:05" (yerel saat).
String fmtClock(DateTime t) {
  final l = t.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

const _months = [
  'Oca', 'Şub', 'Mar', 'Nis', 'May', 'Haz',
  'Tem', 'Ağu', 'Eyl', 'Eki', 'Kas', 'Ara', //
];

/// "bugün 18:40", "dün 18:40", "14 Ara 18:40".
String fmtDayTime(DateTime t, {required DateTime now}) {
  final l = t.toLocal();
  final n = now.toLocal();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(l.year, l.month, l.day);
  final diff = today.difference(day).inDays;
  final clock = fmtClock(l);
  if (diff == 0) return 'bugün $clock';
  if (diff == 1) return 'dün $clock';
  return '${l.day} ${_months[l.month - 1]} $clock';
}

/// "az önce", "5 dk önce", "3 sa önce", "2 gün önce".
String fmtAgoAt(DateTime then, {required DateTime now}) {
  final d = now.difference(then);
  if (d.inSeconds < 60) return 'az önce';
  if (d.inMinutes < 60) return '${d.inMinutes} dk önce';
  if (d.inHours < 24) return '${d.inHours} sa önce';
  return '${d.inDays} gün önce';
}

/// "4,50 ₺".
String fmtLira(double v) => '${fmtDecimal(v, digits: 2)} ₺';
