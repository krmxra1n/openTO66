/// Bildirim tercihleri (olay türü başına aç/kapa, canlı şarj, sessiz saatler).
///
/// Hassas veri saklanmaz. Arka plan izolatı da okuyabilsin diye
/// `shared_preferences`'ta tutulur; okumadan önce [reloadNotificationPrefs]
/// ile diskten tazelenir.
library;

import 'package:shared_preferences/shared_preferences.dart';

import '../background/monitor_engine.dart';

class NotifyKeys {
  NotifyKeys._();

  /// Ana anahtar: kullanıcı açıklama kartındaki butonla açar; varsayılan KAPALI.
  static const enabled = 'notify.enabled';
  static String event(VehicleEventType t) => 'notify.event.${t.name}';
  static const liveCharge = 'notify.liveCharge';
  static const quietEnabled = 'notify.quiet.enabled';
  static const quietStart = 'notify.quiet.startMin';
  static const quietEnd = 'notify.quiet.endMin';

  /// Seçili aracın `vehicleKey` değeri (sha256(vin) ilk 12 hex; VIN DEĞİL).
  static const vehicleKey = 'notify.vehicleKey';

  /// Ön plan "yaşıyorum" zamanı (ms); arka plan turu uygulama açıkken atlanır.
  static const foregroundAt = 'notify.foregroundAt';
}

/// Sessiz saatler: yalnızca `alwaysLoud` olaylar sesli, diğerleri sessiz teslim.
class QuietHours {
  const QuietHours({
    this.enabled = false,
    this.startMinutes = 23 * 60,
    this.endMinutes = 7 * 60,
  });

  final bool enabled;

  /// Gün içi dakika (0–1439).
  final int startMinutes;
  final int endMinutes;

  /// [at] sessiz aralıkta mı? Aralık geceyi aşabilir (23:00–07:00).
  bool isQuietAt(DateTime at) {
    if (!enabled || startMinutes == endMinutes) return false;
    final m = at.hour * 60 + at.minute;
    return startMinutes < endMinutes
        ? (m >= startMinutes && m < endMinutes)
        : (m >= startMinutes || m < endMinutes);
  }

  /// Bu olay şimdi sessiz mi teslim edilmeli.
  bool silentFor(VehicleEventType type, DateTime at) =>
      isQuietAt(at) && !type.alwaysLoud;

  QuietHours copyWith({bool? enabled, int? startMinutes, int? endMinutes}) =>
      QuietHours(
        enabled: enabled ?? this.enabled,
        startMinutes: startMinutes ?? this.startMinutes,
        endMinutes: endMinutes ?? this.endMinutes,
      );
}

class NotificationPrefs {
  const NotificationPrefs({
    this.enabled = false,
    this.events = const {},
    this.liveCharge = true,
    this.quiet = const QuietHours(),
  });

  /// Ana anahtar (izin verilip kullanıcı açınca true).
  final bool enabled;

  /// Açıkça ayarlanmış olay tercihleri; yoksa varsayılan geçerlidir.
  final Map<VehicleEventType, bool> events;

  /// "Şarjı canlı takip et" (yalnızca Android).
  final bool liveCharge;
  final QuietHours quiet;

  bool isOn(VehicleEventType t) {
    if (!t.canDisable) return true;
    return events[t] ?? t.defaultEnabled;
  }

  NotificationPrefs copyWith({
    bool? enabled,
    Map<VehicleEventType, bool>? events,
    bool? liveCharge,
    QuietHours? quiet,
  }) => NotificationPrefs(
    enabled: enabled ?? this.enabled,
    events: events ?? this.events,
    liveCharge: liveCharge ?? this.liveCharge,
    quiet: quiet ?? this.quiet,
  );

  /// [prefs]'ten okur (önce [reloadNotificationPrefs] çağrılmış olmalı).
  static NotificationPrefs read(SharedPreferences? p) {
    if (p == null) return const NotificationPrefs();
    final ev = <VehicleEventType, bool>{};
    for (final t in VehicleEventType.values) {
      final v = p.getBool(NotifyKeys.event(t));
      if (v != null) ev[t] = v;
    }
    int minutes(String k, int d) {
      final v = p.getInt(k);
      return (v != null && v >= 0 && v < 1440) ? v : d;
    }

    return NotificationPrefs(
      enabled: p.getBool(NotifyKeys.enabled) ?? false,
      events: ev,
      liveCharge: p.getBool(NotifyKeys.liveCharge) ?? true,
      quiet: QuietHours(
        enabled: p.getBool(NotifyKeys.quietEnabled) ?? false,
        startMinutes: minutes(NotifyKeys.quietStart, 23 * 60),
        endMinutes: minutes(NotifyKeys.quietEnd, 7 * 60),
      ),
    );
  }
}

/// Başka izolatın yazdığı değerleri görmek için diskten tazeler.
Future<void> reloadNotificationPrefs(SharedPreferences prefs) => prefs.reload();
