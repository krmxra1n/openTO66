/// Şarj takibi için ekran sarmalayıcısı:
///  * Her başarılı araç özetini [ChargeSessionStore]'a örnek olarak ekler
///    (aynı zaman damgası tekrar eklenmez).
///  * Her özet aynı zamanda olay motorunu çalıştırır ([ForegroundMonitor]).
///  * Araç ŞARJDAYKEN (aktif oturum; kısa kesintiler dahil), uygulama ön plandayken ve bu ekran en üstteyken özeti her
///    [kChargeRefreshInterval]'da (60 sn) bir yeniler. Şarj yokken, uygulama
///    arka plandayken veya ekran örtülüyken Timer KURULMAZ.
///
/// GÜVENLİK: Yenileme yalnızca mevcut salt okunur özet (GET) çağrısını tekrarlar;
/// araca HİÇBİR komut/POST gönderilmez.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../charging/charge_models.dart';
import '../charging/charging_providers.dart';
import '../home_widget/widget_providers.dart';
import '../notifications/notification_providers.dart';
import '../cloud/models.dart';
import 'appearance/appearance_providers.dart';
import 'ui_providers.dart';

class ChargingRefreshHost extends ConsumerStatefulWidget {
  const ChargingRefreshHost({super.key, required this.child, this.interval});

  final Widget child;

  /// Test için geçersiz kılınabilir; varsayılan [kChargeRefreshInterval].
  final Duration? interval;

  @override
  ConsumerState<ChargingRefreshHost> createState() =>
      _ChargingRefreshHostState();
}

class _ChargingRefreshHostState extends ConsumerState<ChargingRefreshHost> {
  late final AppLifecycleListener _lifecycle;
  AppLifecycleState? _appState;
  Timer? _timer;
  bool _charging = false;
  bool _visible = true;

  bool get _foreground =>
      _appState == null || _appState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    _appState = WidgetsBinding.instance.lifecycleState;
    _lifecycle = AppLifecycleListener(onStateChange: _onAppState);
    ref.listenManual<AsyncValue<VehicleSummary>>(
      vehicleSummaryProvider,
      _onSummary,
      fireImmediately: true,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Başka bir ekran üstteyse (Navigator bu rotayı ticker'sız tutar) kapalı.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _visible) {
      _visible = visible;
      _sync();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _lifecycle.dispose();
    super.dispose();
  }

  void _onAppState(AppLifecycleState state) {
    final wasForeground = _foreground;
    _appState = state;
    if (!wasForeground && _foreground && _charging && _visible) {
      // Öne dönünce şarjdaysa hemen tazele.
      _refreshNow();
    }
    _sync();
  }

  void _onSummary(
    AsyncValue<VehicleSummary>? previous,
    AsyncValue<VehicleSummary> next,
  ) {
    if (next is AsyncData<VehicleSummary>) {
      final summary = next.value;
      _record(summary);
      // Aktif oturum (kısa STANDBY/ERROR kesintileri dahil) süresince yenile.
      // Özetin kendi örneği analize sanal olarak eklenir; kayıt sırası önemsiz.
      _charging =
          ref.read(chargeSnapshotProvider)?.isCharging ?? summary.isCharging;
      _sync();
    }
  }

  /// Örneği build/layout dışında (mikro görev) depoya ekler.
  void _record(VehicleSummary summary) {
    scheduleMicrotask(() {
      if (!mounted) return;
      final clock = ref.read(clockProvider);
      final store = ref.read(chargeSessionStoreProvider);
      store.add(ChargeSample.fromSummary(summary, fallbackNow: clock()));
      // Olayların tek kaynağı monitor_engine: ön plan yenilemesi de onu çalıştırır
      // (bildirimler kapalıysa/izin yoksa hiçbir şey yapmaz).
      unawaited(_runMonitor(summary, store.samples));
      // Ana ekran widget'ları da aynı özetten beslenir (hassas veri yok).
      unawaited(_publishWidget(summary, clock()));
    });
  }

  Future<void> _publishWidget(VehicleSummary summary, DateTime now) async {
    try {
      final publisher = ref.read(widgetPublisherProvider);
      if (publisher == null) return;
      await publisher.publish(
        buildForegroundSnapshot(
          summary: summary,
          charge: ref.read(chargeSnapshotProvider),
          now: now,
          model: ref.read(carModelProvider),
          color: ref.read(carColorProvider),
        ),
      );
    } on Object {
      // Widget yazımı ana akışı bozmamalı.
    }
  }

  Future<void> _runMonitor(
    VehicleSummary summary,
    List<ChargeSample> samples,
  ) async {
    try {
      await ref.read(foregroundMonitorProvider)?.onSummary(summary, samples);
    } on Exception {
      // Bildirim hattı ana akışı bozmamalı.
    }
  }

  void _refreshNow() {
    if (!mounted) return;
    // Önceki yenileme sürüyorsa üst üste istek atma.
    if (ref.read(vehicleSummaryProvider).isLoading) return;
    ref.invalidate(vehicleSummaryProvider);
  }

  /// Timer yalnızca: şarjda + ön planda + ekran en üstte iken vardır.
  void _sync() {
    final shouldRun = _charging && _foreground && _visible;
    if (shouldRun && _timer == null) {
      _timer = Timer.periodic(
        widget.interval ?? kChargeRefreshInterval,
        (_) => _refreshNow(),
      );
    } else if (!shouldRun && _timer != null) {
      _timer!.cancel();
      _timer = null;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
