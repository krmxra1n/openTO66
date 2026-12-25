/// Klima kumandası: ana ekran ve iklim ekranı aynı durumu paylaşır.
///
///  * Aç/kapat tek dokunuştur; gönderim sürerken ikinci komut gitmez.
///  * Klima açıkken sıcaklık değişirse, kullanıcı durunca TEK komutla uygulanır.
///  * Komut otomatik tekrarlanmaz. Yalnızca durum (salt okunur) birkaç kez
///    yeniden okunur; araç komutu geç uygulayabilir.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/api_client.dart';
import '../cloud/climate_grpc.dart';
import '../cloud/cloud_providers.dart';
import '../cloud/models.dart';
import '../core/app_config.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';

@immutable
class ClimateControlState {
  const ClimateControlState({
    this.target = 21,
    this.reported,
    this.requested,
    this.sending = false,
    this.notice,
    this.noticeId = 0,
  });

  /// Hedef sıcaklık (°C, tam sayı).
  final double target;

  /// Aracın bildirdiği son durum (`null` → bilinmiyor).
  final bool? reported;

  /// Gönderilen ama araçta henüz görünmeyen istek.
  final bool? requested;
  final bool sending;

  /// Kullanıcıya bir kez gösterilecek mesaj; [noticeId] artınca yenidir.
  final String? notice;
  final int noticeId;

  /// Düğmenin göstereceği durum: istek varsa o, yoksa aracın bildirdiği.
  bool get on => requested ?? reported ?? false;

  /// İstek gönderildi, araç henüz uygulamadı.
  bool get pending => requested != null && requested != reported;

  String get label {
    if (sending) return 'Gönderiliyor…';
    if (pending) return requested! ? 'Açılıyor…' : 'Kapanıyor…';
    if (reported == null) return 'Durum yok';
    return reported! ? 'Açık' : 'Kapalı';
  }

  ClimateControlState _with({
    double? target,
    bool? Function()? reported,
    bool? Function()? requested,
    bool? sending,
    String? notice,
  }) => ClimateControlState(
    target: target ?? this.target,
    reported: reported == null ? this.reported : reported(),
    requested: requested == null ? this.requested : requested(),
    sending: sending ?? this.sending,
    notice: notice ?? this.notice,
    noticeId: notice == null ? noticeId : noticeId + 1,
  );
}

final climateControlProvider =
    StateNotifierProvider<ClimateControlController, ClimateControlState>((ref) {
      // Araç değişince eski aracın isteği taşınmaz.
      ref.watch(selectedVehicleProvider.select((v) => v?.vin));
      return ClimateControlController(ref);
    });

class ClimateControlController extends StateNotifier<ClimateControlState> {
  ClimateControlController(this._ref) : super(const ClimateControlState()) {
    _ref.listen<AsyncValue<ClimateStatus>>(
      climateStatusProvider,
      (_, next) => _onStatus(next.valueOrNull),
      fireImmediately: true,
    );
  }

  /// Sıcaklık ayarı durduktan sonra komuta kadar beklenen süre.
  static const Duration applyDelay = Duration(milliseconds: 1200);

  /// Araç bu sürede isteği bildirmezse gerçek duruma dönülür.
  static const Duration requestTimeout = Duration(minutes: 3);

  /// İlk ikisi, saatten gelen istekle arka planda açılan uygulamaya iOS'un
  /// verdiği süreye (yaklaşık 30 sn) sığar.
  static const List<Duration> _recheck = [
    Duration(seconds: 8),
    Duration(seconds: 18),
    Duration(seconds: 30),
    Duration(seconds: 75),
  ];

  final Ref _ref;
  Timer? _apply;
  Timer? _expire;
  final List<Timer> _checks = [];
  bool _seeded = false;

  void _onStatus(ClimateStatus? s) {
    if (!mounted || s == null || !s.available) return;
    var target = state.target;
    final t = s.temperatureC;
    // Kullanıcı ayarlamaya başlamadıysa aracın hedefini göster.
    if (t != null && !_seeded && _apply == null) {
      _seeded = true;
      target = _clamp(t);
    }
    final done = state.requested != null && s.activate == state.requested;
    if (done) _cancelChecks();
    state = state._with(
      target: target,
      reported: () => s.activate,
      requested: done ? () => null : null,
    );
  }

  static double _clamp(double v) => v
      .clamp(RouteShareConfig.minTempC, RouteShareConfig.maxTempC)
      .roundToDouble();

  /// Klimayı aç/kapat.
  Future<void> toggle() => _send(!state.on);

  /// Hedefi değiştirir; klima açıksa kısa süre sonra uygular.
  void setTarget(double v) {
    final t = _clamp(v);
    if (t == state.target) return;
    _seeded = true;
    state = state._with(target: t);
    if (!state.on) return;
    _apply?.cancel();
    _apply = Timer(applyDelay, () {
      _apply = null;
      unawaited(_send(true));
    });
  }

  void nudge(int delta) => setTarget(state.target + delta);

  /// Saatten gelen istek: hedefi ve durumu birlikte, tek komutla uygular.
  /// Komut gönderilemediyse `false`.
  Future<bool> request({required bool on, required double target}) {
    if (state.sending) return Future<bool>.value(false);
    _seeded = true;
    state = state._with(target: _clamp(target));
    return _send(on);
  }

  Future<bool> _send(bool activate) async {
    if (state.sending) return false;
    final vin = _ref.read(selectedVehicleProvider)?.vin;
    if (vin == null) return false;
    _apply?.cancel();
    _apply = null;
    final target = state.target;
    state = state._with(sending: true);
    try {
      await _ref
          .read(climateServiceProvider)
          .sendCommand(vin, activate, target);
      if (!mounted) return true;
      state = state._with(
        sending: false,
        requested: () => activate,
        notice: activate
            ? 'Klima ${target.round()}° için açılıyor.'
            : 'Klima kapatılıyor.',
      );
      _scheduleChecks();
      // Gönderim sürerken sıcaklık değiştiyse son hâli de uygulanır.
      if (activate && state.target != target) {
        _apply = Timer(applyDelay, () {
          _apply = null;
          unawaited(_send(true));
        });
      }
      return true;
    } catch (e) {
      if (!mounted) return false;
      state = state._with(
        sending: false,
        notice: e is ClimateException || e is ApiException
            ? friendlyError(e)
            : 'Klima komutu gönderilemedi. Lütfen yeniden deneyin.',
      );
      return false;
    }
  }

  void _scheduleChecks() {
    _cancelChecks();
    for (final d in _recheck) {
      _checks.add(Timer(d, _readStatus));
    }
    _expire = Timer(requestTimeout, () {
      if (mounted) state = state._with(requested: () => null);
    });
  }

  void _readStatus() {
    _ref.invalidate(climateStatusProvider);
    // Ekran çizilmezken Riverpod yeniden okumayı erteler; saatten istenen
    // klimanın sonucu gecikmesin diye hemen okunur.
    _ref.read(climateStatusProvider.future).ignore();
  }

  void _cancelChecks() {
    for (final t in _checks) {
      t.cancel();
    }
    _checks.clear();
    _expire?.cancel();
    _expire = null;
  }

  @override
  void dispose() {
    _apply?.cancel();
    _cancelChecks();
    super.dispose();
  }
}
