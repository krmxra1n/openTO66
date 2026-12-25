/// Uygulama kökünde: ön plan "yaşıyorum" damgası, öne dönünce disk tazeleme,
/// seçili aracın `vehicleKey`'i (VIN değil) ve bildirim dokunma yönlendirmesi.
///
/// Ön plan damgası arka plan turlarının uygulama açıkken atlanmasını sağlar.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../charging/charging_providers.dart';
import '../home_widget/widget_launch.dart';
import '../home_widget/widget_providers.dart';
import '../notifications/notification_prefs.dart';
import '../notifications/notification_providers.dart';
import 'appearance/appearance_providers.dart';
import 'ui_providers.dart';
import 'route_send.dart';

class MonitorLifecycleHost extends ConsumerStatefulWidget {
  const MonitorLifecycleHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<MonitorLifecycleHost> createState() =>
      _MonitorLifecycleHostState();
}

class _MonitorLifecycleHostState extends ConsumerState<MonitorLifecycleHost> {
  late final AppLifecycleListener _lifecycle;
  final WidgetLaunchBridge _widgetLaunch = WidgetLaunchBridge();
  final ShareBridge _share = const ShareBridge();
  Timer? _beat;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: _onState);
    ref.listenManual(selectedVehicleProvider, (_, entry) {
      final prefs = ref.read(sharedPreferencesProvider);
      if (entry == null) {
        prefs?.remove(NotifyKeys.vehicleKey);
      } else {
        prefs?.setString(NotifyKeys.vehicleKey, entry.vehicleKey);
        ref.read(notificationNavigatorProvider).flushPending();
        ref.read(shareInboxProvider).flush();
      }
    });
    // Model/renk tercihi değişince widget görseli de güncellenir (tahmini model
    // ağ isteği tetiklemesin diye yalnızca kullanıcı seçimleri dinlenir).
    ref.listenManual(carModelChoiceProvider, (_, _) => _syncWidgetAppearance());
    ref.listenManual(carColorChoiceProvider, (_, _) => _syncWidgetAppearance());
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) _startBeat();
    Future<void>.microtask(_bootstrap);
    Future<void>.microtask(_bootstrapWidgetLaunch);
  }

  void _syncWidgetAppearance() {
    unawaited(
      ref
          .read(widgetPublisherProvider)
          ?.publishAppearance(
            ref.read(carModelProvider),
            ref.read(carColorProvider),
          ),
    );
  }

  /// Widget'a dokunarak açıldıysa hedef ekrana gider (bildirimle aynı yol).
  Future<void> _bootstrapWidgetLaunch() async {
    if (!mounted || ref.read(sharedPreferencesProvider) == null) return;
    final nav = ref.read(notificationNavigatorProvider);
    _widgetLaunch.listen((t) => nav.handlePayload(t.payload));
    unawaited(
      _share.start((text) {
        if (mounted) ref.read(shareInboxProvider).receive(text);
      }),
    );
    final initial = await _widgetLaunch.consumeInitial();
    if (initial != null && mounted) nav.handlePayload(initial.payload);
  }

  /// Bildirimler açıksa: eklentiyi başlat (izin İSTEMEZ), soğuk açılış
  /// payload'ını işle. Her durumda izleme planı yenilenir: bildirimler açık
  /// VEYA widget kurulu ise planlı, ikisi de yoksa iptal.
  Future<void> _bootstrap() async {
    if (!mounted) return;
    try {
      if (ref.read(notificationPrefsProvider).enabled) {
        final notifier = ref.read(notifierProvider);
        await notifier.initialize(
          onTap: ref.read(notificationNavigatorProvider).handlePayload,
        );
        await ref.read(monitoringSyncProvider).sync();
        final launch = await notifier.launchPayload();
        if (launch != null) {
          ref.read(notificationNavigatorProvider).handlePayload(launch);
        }
      } else if (ref.read(sharedPreferencesProvider) != null) {
        await ref.read(monitoringSyncProvider).sync();
      }
    } on Exception {
      // Eklenti/platform yoksa (test, masaüstü) sessizce devam.
    }
  }

  Future<void> _syncMonitoring() async {
    if (ref.read(sharedPreferencesProvider) == null) return;
    try {
      await ref.read(monitoringSyncProvider).sync();
    } on Exception {
      // En iyi çaba.
    }
  }

  void _startBeat() {
    // Tercih deposu yoksa (test/önizleme) damga ve zamanlayıcı yok.
    if (ref.read(sharedPreferencesProvider) == null) return;
    _writeBeat();
    _beat ??= Timer.periodic(const Duration(seconds: 30), (_) => _writeBeat());
  }

  void _stopBeat() {
    _beat?.cancel();
    _beat = null;
    ref.read(sharedPreferencesProvider)?.remove(NotifyKeys.foregroundAt);
  }

  void _writeBeat() => ref
      .read(sharedPreferencesProvider)
      ?.setInt(NotifyKeys.foregroundAt, DateTime.now().millisecondsSinceEpoch);

  void _onState(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.resumed:
        _startBeat();
        // Arka plan izolatı örnek/durum yazmış olabilir: diskten tazele.
        unawaited(ref.read(notificationPrefsProvider.notifier).refresh());
        unawaited(ref.read(chargeSessionStoreProvider).refreshFromDisk());
        ref.invalidate(monitorStateProvider);
        ref.invalidate(notificationPermissionProvider);
        // Kullanıcı widget eklemiş/kaldırmış olabilir.
        unawaited(_syncMonitoring());
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _stopBeat();
        unawaited(ref.read(foregroundMonitorProvider)?.onAppBackgrounded());
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        break;
    }
  }

  @override
  void dispose() {
    _beat?.cancel();
    _widgetLaunch.dispose();
    _share.stop();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
