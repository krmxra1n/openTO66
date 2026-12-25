/// Ana ekran açıkken araca kendiliğinden bağlanır, koparsa yeniden dener.
///
/// Araca hiçbir komut göndermez ve eşleştirme başlatmaz; kurallar
/// `VehicleLinkController.connectQuietly` içindedir.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'appearance/appearance_providers.dart';
import 'vehicle_link.dart';

/// Ayarlar > "Yakınken bağlan".
final autoConnectProvider = StateNotifierProvider<AutoConnectSetting, bool>(
  (ref) => AutoConnectSetting(ref.watch(sharedPreferencesProvider)),
);

class AutoConnectSetting extends StateNotifier<bool> {
  AutoConnectSetting(this._prefs) : super(_prefs?.getBool(key) ?? true);

  static const key = 'ui.autoConnect';

  final SharedPreferences? _prefs;

  void toggle() {
    state = !state;
    unawaited(_prefs?.setBool(key, state));
  }
}

class AutoConnectHost extends ConsumerStatefulWidget {
  const AutoConnectHost({super.key, required this.child});

  final Widget child;

  /// Araç yakında değilken iki deneme arasındaki en uzun bekleme.
  static const Duration interval = Duration(seconds: 3);

  @override
  ConsumerState<AutoConnectHost> createState() => _AutoConnectHostState();
}

class _AutoConnectHostState extends ConsumerState<AutoConnectHost> {
  late final AppLifecycleListener _lifecycle;
  Timer? _timer;
  bool _visible = true;
  bool _foreground = true;

  VehicleLinkController get _link => ref.read(vehicleLinkProvider.notifier);

  @override
  void initState() {
    super.initState();
    final app = WidgetsBinding.instance.lifecycleState;
    _foreground = app == null || app == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(onStateChange: _onAppState);
    ref.listenManual(autoConnectProvider, (_, _) => _sync());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Başka bir ekran üstteyse (Navigator bu rotayı ticker'sız tutar) beklenir.
    _visible = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _onAppState(AppLifecycleState app) {
    switch (app) {
      case AppLifecycleState.resumed:
        _foreground = true;
        _link.allowQuiet();
      case AppLifecycleState.inactive:
        _link.onAppInactive();
      case AppLifecycleState.paused:
        _foreground = false;
        if (ref.read(autoConnectProvider)) unawaited(_link.release());
      case AppLifecycleState.hidden || AppLifecycleState.detached:
        _foreground = false;
    }
    _sync();
  }

  void _sync() {
    if (!_visible || !_foreground || !ref.read(autoConnectProvider)) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer != null) return;
    _timer = Timer.periodic(AutoConnectHost.interval, (_) => _connect());
    scheduleMicrotask(_connect);
  }

  void _connect() {
    if (mounted && _timer != null) unawaited(_link.connectQuietly());
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
