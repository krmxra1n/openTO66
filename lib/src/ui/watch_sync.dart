/// Akıllı saat oturumunun uygulama yaşam döngüsüne bağlanması.
///
/// Saat protokolü `WatchController`'dadır; burada yalnızca NE ZAMAN çağrılacağı
/// belirlenir: giriş yapılınca ve araç değişince başlatılır, ön plana dönünce
/// tazelenir, çıkışta saate haber verilir. Oturum yokken saate veri gitmez.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_controller.dart';
import '../auth/auth_models.dart';
import '../cloud/cloud_providers.dart';
import '../cloud/vin_service.dart';
import '../watch/watch_controller.dart';
import '../watch/watch_inbox.dart';
import '../watch/watch_providers.dart';
import 'offline_access.dart';
import 'ui_providers.dart';

final watchSyncProvider = Provider<WatchSync>(WatchSync.new);

class WatchSync {
  WatchSync(this._ref) {
    _inbox.onEvent(
      waiting: () => unawaited(_guard(_wake)),
      installed: () => unawaited(refresh()),
    );
  }

  final Ref _ref;

  WatchInbox get _inbox => _ref.read(watchInboxProvider);

  /// `initialize()` çağrılmış denetleyici. Araç değişince yenisi kurulur.
  WatchController? _started;

  WatchController? _runningFor;
  Future<void>? _running;

  bool get _signedIn => _ref.read(authControllerProvider).isAuthenticated;

  WatchController get _controller =>
      _ref.read(watchControllerProvider.notifier);

  /// Saat oturumunu bir kez başlatır; başlamışsa yalnızca tazeler.
  /// (`initialize()` yinelenirse biten paylaşımın durumu sıfırlanırdı.)
  Future<void> start() {
    if (!_signedIn) return Future<void>.value();
    final c = _controller;
    if (identical(_started, c)) return refresh();
    _started = c;
    c.listen();
    unawaited(_guard(_openInbox));
    return _run(c, c.initialize);
  }

  /// Bekleyen saat isteklerini teslim alır. Araç seçilmeden alınmaz: yanıt
  /// verecek denetleyici araç seçilince yeniden kurulur.
  Future<void> _openInbox() async {
    final ready = _ref.read(selectedVehicleProvider) != null;
    await _inbox.setListening(ready);
    if (!ready && await _inbox.hasMessages()) await _wake();
  }

  /// Saat isteği bekliyor ama araç seçili değil. Aracı normalde ekran seçer;
  /// saat için arka planda açılan uygulamada ekran çizilmez, bu yüzden son
  /// kullanılan araç burada seçilir. Bekleyen istek yoksa seçim ekrana kalır.
  Future<void> _wake() async {
    // Ekran çizilmezken Riverpod değişikliği kendiliğinden duyurmaz.
    if (await _selectLastVehicle()) await start();
  }

  /// Araç seçiliyse ya da seçilecek araç yoksa `false`.
  Future<bool> _selectLastVehicle() async {
    if (!_signedIn || _ref.read(selectedVehicleProvider) != null) return false;
    final entry = await _lastUsedVehicle();
    if (entry == null || !_signedIn) return false;
    final selected = _ref.read(selectedVehicleProvider.notifier);
    if (selected.state != null) return false;
    selected.state = entry;
    return true;
  }

  Future<VinEntry?> _lastUsedVehicle() async =>
      await _ref.read(offlineAccessProvider).storedVehicle() ??
      _ref
          .read(lastVehicleProvider)
          .pick(await _ref.read(vinListsProvider.future));

  /// Bağlantı durumunu yeniden okur ve eşli saate güncel bağlamı yollar.
  /// Ekran ile uygulama kökü aynı anda isterse tek çağrı yapılır.
  Future<void> refresh() {
    if (!_signedIn) return Future<void>.value();
    final c = _controller;
    if (!identical(_started, c)) return start();
    return _run(c, c.refreshCapabilities);
  }

  Future<void> _run(WatchController c, Future<void> Function() job) {
    final running = _running;
    if (running != null && identical(_runningFor, c)) return running;
    late final Future<void> mine;
    mine = _guard(job).whenComplete(() {
      if (identical(_running, mine)) {
        _running = null;
        _runningFor = null;
      }
    });
    _runningFor = c;
    return _running = mine;
  }

  /// Dinlemeye başlamadan güncel bağlamı bir kez yollar (arka plan yenilemesi).
  Future<void> pushOnce() async {
    await _selectLastVehicle();
    if (!_signedIn || _ref.read(selectedVehicleProvider) == null) return;
    await _controller.refreshCapabilities();
  }

  /// Çıkışı saate bildirir.
  ///
  /// Çıkışta araç seçimi de kapandığı için denetleyici yeniden kurulabilir ve
  /// yenisi saatin eşli olduğunu henüz bilmez; bu yüzden önce durum okunur.
  Future<void> signOut() => _guard(() async {
    for (var i = 0; i < 3; i++) {
      final c = _controller;
      await c.refreshCapabilities(syncContext: false);
      if (_signedIn) return; // Bu arada yeniden giriş yapıldı.
      if (!c.mounted) continue;
      await c.signOut();
      return;
    }
  });

  /// Saat işlemleri en iyi çabadır; hata uygulamayı ve çıkışı etkilemez.
  static Future<void> _guard(Future<void> Function() job) async {
    try {
      await job();
    } catch (_) {
      // İçerik (oturum, sertifika) sızmasın diye hata yazılmaz.
    }
  }
}

/// Uygulama kökünde görünmez bağlantı noktası; saat ekranı kapalıyken de çalışır.
class WatchLifecycleHost extends ConsumerStatefulWidget {
  const WatchLifecycleHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<WatchLifecycleHost> createState() => _WatchLifecycleHostState();
}

class _WatchLifecycleHostState extends ConsumerState<WatchLifecycleHost> {
  late final AppLifecycleListener _lifecycle;
  bool _watching = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(ref.read(watchSyncProvider).refresh()),
    );
    ref.listenManual(authControllerProvider.select((s) => s.status), (
      previous,
      next,
    ) {
      if (next == AuthStatus.authenticated) {
        // Sağlayıcı kurulurken durum değiştirilmesin.
        Future<void>.microtask(_begin);
      } else if (previous == AuthStatus.authenticated) {
        unawaited(ref.read(watchSyncProvider).signOut());
      }
    }, fireImmediately: true);
  }

  void _begin() {
    if (!mounted) return;
    final sync = ref.read(watchSyncProvider);
    if (!_watching) {
      _watching = true;
      // Araç seçimi değişince kurulan yeni denetleyici de başlatılır.
      ref.listenManual(watchControllerProvider.notifier, (_, _) {
        Future<void>.microtask(() {
          if (mounted) unawaited(sync.start());
        });
      });
    }
    unawaited(sync.start());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
