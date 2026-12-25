/// Ayarlar > Bildirimler: izin açıklama kartı, olay anahtarları, canlı şarj
/// (Android), sessiz saatler, son arka plan kontrolü, pil optimizasyonu.
///
/// İzin YALNIZCA açıklama kartındaki butonla istenir; ekran açılışı izin istemez.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoSwitch;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../background/monitor_engine.dart';
import '../notifications/notification_providers.dart';
import '../notifications/notifier.dart';
import '../theme/app_theme.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import '../widgets/primary_button.dart';
import 'ui_utils.dart';

/// Olay satırı metinleri (ekranda gösterilen ad + kısa açıklama).
const Map<VehicleEventType, (String, String)> kEventLabels = {
  VehicleEventType.chargeStarted: ('Şarj başladı', 'Şarj oturumu başlayınca.'),
  VehicleEventType.pluggedNotCharging: (
    'Fiş takılı, şarj başlamadı',
    'Fiş 10 dakikadan uzun süre takılı ama şarj yoksa.',
  ),
  VehicleEventType.chargeTargetReached: (
    'Şarj hedefine ulaşıldı',
    'Şarj ekranındaki hedef yüzdeye (%80/%90) varınca.',
  ),
  VehicleEventType.chargeCompleted: (
    'Şarj tamamlandı',
    'Şarj bitince; yüzde ve eklenen kWh ile.',
  ),
  VehicleEventType.chargeStoppedEarly: (
    'Şarj erken durdu',
    'Hedefe ulaşmadan hatasız sona erdiyse.',
  ),
  VehicleEventType.chargeError: (
    'Şarj hatası',
    'Hata 10 dakikadan uzun sürerse (yüksek öncelik).',
  ),
  VehicleEventType.chargeInterruptions: (
    'Şarjda sık kesinti',
    'Bir şarjda 3 veya daha fazla kısa kesinti olursa.',
  ),
  VehicleEventType.lowBattery12v: (
    '12V akü düşük',
    '%60 ve altında; günde en fazla bir kez.',
  ),
  VehicleEventType.lowHvBattery: (
    'Batarya düşük',
    'Şarjda değilken %15 ve altında; 12 saatte en fazla bir kez.',
  ),
  VehicleEventType.otaAvailable: (
    'Yazılım güncellemesi',
    'Araç için yeni güncelleme bekleyince.',
  ),
};

class NotificationsSettingsScreen extends ConsumerStatefulWidget {
  const NotificationsSettingsScreen({super.key});

  @override
  ConsumerState<NotificationsSettingsScreen> createState() =>
      _NotificationsSettingsScreenState();
}

class _NotificationsSettingsScreenState
    extends ConsumerState<NotificationsSettingsScreen> {
  bool _busy = false;

  /// Kullanıcı butona bastı ve sistem izni verilmedi.
  bool _denied = false;

  bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;
  bool get _isIos => defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> _enable() async {
    setState(() => _busy = true);
    try {
      final granted = await ref.read(notificationSetupProvider).enable();
      if (mounted) setState(() => _denied = !granted);
    } on Object {
      if (mounted) setState(() => _denied = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickTime(bool start) async {
    final prefs = ref.read(notificationPrefsProvider);
    final q = prefs.quiet;
    final cur = start ? q.startMinutes : q.endMinutes;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60),
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null) return;
    final m = picked.hour * 60 + picked.minute;
    await ref
        .read(notificationPrefsProvider.notifier)
        .setQuiet(
          start ? q.copyWith(startMinutes: m) : q.copyWith(endMinutes: m),
        );
  }

  static String _hhmm(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
      '${(minutes % 60).toString().padLeft(2, '0')}';

  static String _lastRunText(MonitorState s, DateTime now) {
    final ms = s.lastRunAtMs;
    if (ms == null) return 'Henüz yok';
    final at = DateTime.fromMillisecondsSinceEpoch(ms);
    final hm = _hhmm(at.hour * 60 + at.minute);
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(at.year, at.month, at.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Bugün $hm';
    if (diff == 1) return 'Dün $hm';
    return '${at.day.toString().padLeft(2, '0')}.'
        '${at.month.toString().padLeft(2, '0')} $hm';
  }

  static String _resultText(String? code) => switch (code) {
    'ok' => 'Başarılı',
    'offline' => 'Servise ulaşılamadı',
    'needsLogin' => 'Oturum yenilenmeli',
    'signedOut' => 'Oturum yok',
    _ => '—',
  };

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final prefs = ref.watch(notificationPrefsProvider);
    final notifier = ref.read(notificationPrefsProvider.notifier);
    final perm = ref.watch(notificationPermissionProvider).valueOrNull;
    final granted = perm == NotifyPermission.granted;
    final active = prefs.enabled && granted;
    final state = ref.watch(monitorStateProvider).valueOrNull;
    final battery = ref.watch(batteryOptimizationProvider).valueOrNull;

    Widget sw(bool v, ValueChanged<bool> on, {Key? key}) => CupertinoSwitch(
      key: key,
      value: v,
      activeTrackColor: t.green,
      onChanged: on,
    );

    return ScreenScaffold(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
          child: Text('Bildirimler', style: t.largeTitle),
        ),

        if (!active) ...[
          NoteCard(
            key: const Key('notify_permission_card'),
            icon: CupertinoIcons.bell_fill,
            iconColor: t.blue,
            title: 'Bildirimleri açın',
            text:
                'Şarj başladığında/bittiğinde, hata olduğunda, batarya '
                'düştüğünde veya güncelleme geldiğinde haber verebiliriz. '
                'Kontroller cihazınızda, yalnızca okuma amaçlı yapılır; '
                'bildirimlerde şasi numarası, plaka veya konum yer almaz. '
                'Sistem izni yalnızca aşağıdaki butonla istenir.',
          ),
          gap12,
          PrimaryButton(
            key: const Key('notify_enable_button'),
            label: 'Bildirimleri aç',
            icon: CupertinoIcons.bell,
            loading: _busy,
            onPressed: _busy ? null : _enable,
          ),
          if (_denied || (prefs.enabled && !granted)) ...[
            gap12,
            NoteCard(
              key: const Key('notify_denied_note'),
              icon: CupertinoIcons.exclamationmark_triangle_fill,
              text:
                  'Bildirim izni verilmedi. Sistem ayarlarından bu uygulama '
                  'için bildirimlere izin verebilirsiniz.',
              actionLabel: 'Sistem ayarlarını aç',
              onAction: () =>
                  ref.read(notificationSetupProvider).openSystemSettings(),
            ),
          ],
        ] else ...[
          GroupedList(
            children: [
              ListRow(
                icon: CupertinoIcons.bell_fill,
                iconColor: t.blue,
                title: 'Bildirimler',
                subtitle: 'Arka planda kontrol edilir.',
                trailing: sw(true, (v) {
                  if (!v) ref.read(notificationSetupProvider).disable();
                }, key: const Key('notify_master_switch')),
              ),
            ],
          ),
          const SectionLabel('Olaylar'),
          GroupedList(
            children: [
              for (final e in kEventLabels.entries)
                ListRow(
                  icon: CupertinoIcons.bolt_fill,
                  iconColor: e.key.highPriority
                      ? RowIconColors.danger
                      : RowIconColors.software,
                  title: e.value.$1,
                  subtitle: e.value.$2,
                  subtitleMaxLines: null,
                  trailing: sw(
                    prefs.isOn(e.key),
                    (v) => notifier.setEvent(e.key, v),
                    key: Key('notify_event_${e.key.name}'),
                  ),
                ),
              const ListRow(
                icon: CupertinoIcons.lock_fill,
                iconColor: RowIconColors.neutral,
                title: 'Oturum yenilenmeli',
                subtitle: 'Her zaman açık; kapatılamaz.',
              ),
            ],
          ),
          if (_isAndroid) ...[
            const SectionLabel('Canlı takip'),
            GroupedList(
              children: [
                ListRow(
                  icon: CupertinoIcons.battery_charging,
                  iconColor: RowIconColors.software,
                  title: 'Şarjı canlı takip et',
                  subtitle:
                      'Şarj sırasında sessiz, kalıcı bir bildirim ilerlemeyi '
                      'gösterir. Kapalıysa yalnızca ~15 dk\'lık kontrol yapılır.',
                  subtitleMaxLines: null,
                  trailing: sw(
                    prefs.liveCharge,
                    notifier.setLiveCharge,
                    key: const Key('notify_live_switch'),
                  ),
                ),
              ],
            ),
          ],
          const SectionLabel('Sessiz saatler'),
          GroupedList(
            children: [
              ListRow(
                icon: CupertinoIcons.moon_fill,
                iconColor: RowIconColors.key,
                title: 'Sessiz saatler',
                subtitle:
                    'Şarj hatası ve oturum uyarısı dışındakiler sessiz gelir.',
                subtitleMaxLines: null,
                trailing: sw(
                  prefs.quiet.enabled,
                  (v) => notifier.setQuiet(prefs.quiet.copyWith(enabled: v)),
                  key: const Key('notify_quiet_switch'),
                ),
              ),
              if (prefs.quiet.enabled) ...[
                ListRow(
                  key: const Key('notify_quiet_start'),
                  icon: CupertinoIcons.time,
                  iconColor: RowIconColors.neutral,
                  title: 'Başlangıç',
                  value: _hhmm(prefs.quiet.startMinutes),
                  chevron: true,
                  onTap: () => _pickTime(true),
                ),
                ListRow(
                  key: const Key('notify_quiet_end'),
                  icon: CupertinoIcons.time,
                  iconColor: RowIconColors.neutral,
                  title: 'Bitiş',
                  value: _hhmm(prefs.quiet.endMinutes),
                  chevron: true,
                  onTap: () => _pickTime(false),
                ),
              ],
            ],
          ),
          const SectionLabel('Arka plan kontrolü'),
          GroupedList(
            children: [
              ListRow(
                key: const Key('notify_last_run'),
                icon: CupertinoIcons.clock_fill,
                iconColor: RowIconColors.location,
                title: 'Son arka plan kontrolü',
                value: state == null
                    ? '—'
                    : _lastRunText(state, DateTime.now()),
                subtitle: state?.lastRunResult == null
                    ? null
                    : _resultText(state?.lastRunResult),
              ),
              if (_isAndroid && battery != null)
                ListRow(
                  key: const Key('notify_battery_row'),
                  icon: CupertinoIcons.battery_25,
                  iconColor: battery
                      ? RowIconColors.software
                      : RowIconColors.route,
                  title: 'Pil optimizasyonu',
                  subtitle: battery
                      ? 'Kısıtlama yok; kontroller zamanında çalışır.'
                      : 'Pil tasarrufu kontrolleri geciktirebilir. '
                            'Ayarlardan "kısıtlama yok" seçin.',
                  subtitleMaxLines: null,
                  chevron: !battery,
                  onTap: battery ? null : openBatteryOptimizationSettings,
                ),
            ],
          ),
          if (_isIos) ...[
            gap12,
            const NoteCard(
              key: Key('notify_ios_note'),
              icon: CupertinoIcons.info_circle_fill,
              text:
                  'iOS arka plan kontrollerinin zamanını kendisi belirler; '
                  'bildirimler gecikebilir.',
            ),
          ],
        ],
        gap16,
      ],
    );
  }
}
