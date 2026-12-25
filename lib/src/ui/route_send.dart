/// Hedefi bulup araca gönderme akışı. Rota sekmesi ve paylaş menüsü aynı
/// denetleyiciyi kullanır.
library;

import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, immutable, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_controller.dart';
import '../cloud/api_client.dart';
import '../cloud/cloud_providers.dart';
import '../cloud/map_url_parser.dart';
import '../router/app_router.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';

enum RouteSendPhase {
  idle,
  finding,

  /// Hedef bulundu, gönderilmeyi bekliyor.
  found,
  sending,
  sent,
}

@immutable
class RouteSendState {
  const RouteSendState({
    this.phase = RouteSendPhase.idle,
    this.text = '',
    this.destination,
    this.error,
  });

  final RouteSendPhase phase;

  /// Yapıştırılan veya paylaşılan metin.
  final String text;
  final MapDestination? destination;
  final String? error;

  bool get busy =>
      phase == RouteSendPhase.finding || phase == RouteSendPhase.sending;
  bool get canSend =>
      !busy &&
      phase != RouteSendPhase.sent &&
      (destination?.hasCoordinates ?? false);
}

final routeSendProvider =
    StateNotifierProvider<RouteSendController, RouteSendState>((ref) {
      // Araç veya hesap değişince eski hedef taşınmaz.
      ref.watch(selectedVehicleProvider.select((v) => v?.vin));
      return RouteSendController(ref);
    });

class RouteSendController extends StateNotifier<RouteSendState> {
  RouteSendController(this._ref) : super(const RouteSendState());

  final Ref _ref;
  int _epoch = 0;

  /// Metin değişti: önceki hedef geçersizdir. Süren gönderim etkilenmez.
  void edit(String text) {
    if (state.phase == RouteSendPhase.sending) return;
    _epoch++;
    state = RouteSendState(text: text);
  }

  Future<void> find(String text) async {
    final input = text.trim();
    if (input.isEmpty || state.phase == RouteSendPhase.sending) return;
    final epoch = ++_epoch;
    state = RouteSendState(phase: RouteSendPhase.finding, text: input);
    try {
      final d = await _ref.read(routeServiceProvider).preview(input);
      if (!mounted || epoch != _epoch) return;
      state = RouteSendState(
        phase: d.hasCoordinates ? RouteSendPhase.found : RouteSendPhase.idle,
        text: input,
        destination: d,
        error: d.hasCoordinates ? null : 'Bu yerin konumu bulunamadı. Haritada yeri açıp yeniden paylaşın.',
      );
    } catch (e) {
      if (!mounted || epoch != _epoch) return;
      state = RouteSendState(text: input, error: friendlyError(e));
    }
  }

  /// Hedefi bir kez gönderir; otomatik yineleme yoktur.
  Future<void> send() async {
    final d = state.destination;
    final entry = _ref.read(selectedVehicleProvider);
    if (!state.canSend || d == null || entry == null) return;
    final epoch = ++_epoch;
    final text = state.text;
    state = RouteSendState(
      phase: RouteSendPhase.sending,
      text: text,
      destination: d,
    );
    try {
      final svc = _ref.read(routeServiceProvider);
      final start = await svc.resolveStartingPoint(entry);
      await svc.shareVerified(
        svc.buildPayload(startingPoint: start, destination: d),
      );
      if (!mounted || epoch != _epoch) return;
      state = RouteSendState(phase: RouteSendPhase.sent, destination: d);
    } catch (e) {
      if (!mounted || epoch != _epoch) return;
      state = RouteSendState(
        phase: RouteSendPhase.found,
        text: text,
        destination: d,
        error: routeErrorText(e),
      );
    } finally {
      if (mounted) _ref.invalidate(currentRouteProvider);
    }
  }

  /// Bul ve gönder (paylaş menüsü ve "Araca gönder" düğmesi). Yer kesin
  /// değilse gönderilmez; kullanıcı adresi görüp bir kez daha onaylar.
  Future<void> findAndSend(String text) async {
    await find(text);
    if (!mounted || state.phase != RouteSendPhase.found) return;
    if (state.text != text.trim()) return;
    if (state.destination?.certain ?? false) await send();
  }
}

/// Rota hatası; sunucunun kısa açıklaması varsa eklenir.
String routeErrorText(Object e) {
  final base = friendlyError(e);
  final server = e is ApiHttpException ? e.serverMessage : null;
  return server == null || server.isEmpty ? base : '$base $server';
}

/// Paylaşılan ama henüz işlenmeyen konum (giriş veya araç seçimi bekleniyor).
@immutable
class PendingShare {
  const PendingShare(this.text, this.at);

  final String text;
  final DateTime at;

  /// Bu süreden sonra gönderilmez: kullanıcı paylaştığını unutmuş olabilir.
  static const Duration maxAge = Duration(minutes: 10);
}

final pendingShareProvider = StateProvider<PendingShare?>((ref) => null);

/// Paylaş menüsünden gelen metni Rota sekmesine taşır.
class ShareInbox {
  ShareInbox(this._ref, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Ref _ref;
  final DateTime Function() _clock;

  void receive(String? text) {
    final t = text?.trim() ?? '';
    if (t.isEmpty) return;
    _ref.read(pendingShareProvider.notifier).state = PendingShare(t, _clock());
    flush();
  }

  /// Oturum ve araç hazırsa bekleyen konumu işler.
  void flush() {
    final share = _ref.read(pendingShareProvider);
    if (share == null) return;
    if (!_ref.read(authControllerProvider).isAuthenticated ||
        _ref.read(selectedVehicleProvider) == null) {
      return;
    }
    _ref.read(pendingShareProvider.notifier).state = null;
    if (_clock().difference(share.at) > PendingShare.maxAge) return;
    _ref.read(appRouterProvider).go(AppRoutes.route);
    unawaited(_ref.read(routeSendProvider.notifier).findAndSend(share.text));
  }
}

final shareInboxProvider = Provider<ShareInbox>(ShareInbox.new);

/// Android paylaş menüsü köprüsü (`ShareActivity` → `MainActivity`).
class ShareBridge {
  const ShareBridge();

  static const MethodChannel channel = MethodChannel('dev.opento66/share');

  bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> start(void Function(String? text) onText) async {
    if (!_supported) return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'open') onText(call.arguments as String?);
      return null;
    });
    try {
      onText(await channel.invokeMethod<String>('consume'));
    } on Object {
      // Platform köprüsü yoksa (test) paylaşım da yoktur.
    }
  }

  void stop() {
    if (_supported) channel.setMethodCallHandler(null);
  }
}
