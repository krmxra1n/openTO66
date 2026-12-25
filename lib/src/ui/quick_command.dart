/// Tek dokunuşla araç komutu: gerekiyorsa önce bağlanır, sonra komutu BİR kez
/// gönderir. Ana ekran ve Dijital anahtar ekranı aynı durumu paylaşır.
///
/// Güvenlik: bağlantı uzun sürdüyse veya araya eşleştirme girdiyse komut
/// kendiliğinden GÖNDERİLMEZ; dokunuşun üzerinden zaman geçmişken kapının
/// açılması beklenmedik olurdu. Kullanıcıdan yeniden dokunması istenir.
/// Komut hiçbir durumda otomatik tekrarlanmaz.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/ble.dart';
import '../ble/smart_access_providers.dart';
import '../charging/charging_providers.dart' show clockProvider;
import '../core/app_config.dart';
import 'car_pose.dart';
import 'ui_providers.dart';
import 'vehicle_link.dart';

@immutable
class QuickCommandState {
  const QuickCommandState({
    this.busy = false,
    this.command,
    this.error,
    this.setupId = 0,
    this.notice,
    this.noticeId = 0,
  });

  final bool busy;

  /// Yürüyen komut (`null` + [busy] → yalnızca bağlanılıyor).
  final int? command;
  final String? error;

  /// Artınca dijital anahtar kurulumu önerilmelidir.
  final int setupId;

  /// Bir kez gösterilecek mesaj; [noticeId] artınca yenidir.
  final String? notice;
  final int noticeId;

  bool running(int code) => busy && command == code;
}

final quickCommandProvider =
    StateNotifierProvider<QuickCommandController, QuickCommandState>((ref) {
      ref.watch(selectedVehicleProvider.select((v) => v?.vin));
      return QuickCommandController(ref);
    });

class QuickCommandController extends StateNotifier<QuickCommandState> {
  QuickCommandController(this._ref) : super(const QuickCommandState());

  final Ref _ref;

  /// Dokunuştan sonra komutun kendiliğinden gidebileceği en uzun süre.
  static const Duration sendWindow = Duration(seconds: 20);

  static String _success(int command) => switch (command) {
    CarCommand.doorOpen => 'Kilit açma isteği araca iletildi.',
    CarCommand.doorClose => 'Kilitleme isteği araca iletildi.',
    CarCommand.etgOpen => 'Bagaj açma isteği araca iletildi.',
    CarCommand.etgClose => 'Bagaj kapatma isteği araca iletildi.',
    CarCommand.carStart => 'Çalıştırma isteği araca iletildi.',
    _ => 'İstek araca iletildi.',
  };

  /// Yalnızca bağlan.
  Future<void> connect() => _run(null);

  /// Bağlan (gerekirse) ve komutu gönder.
  Future<void> send(int command) => _run(command);

  void clearError() {
    if (state.error != null && !state.busy) _set();
  }

  Future<void> _run(int? command) async {
    if (state.busy) return; // Sürerken ikinci dokunuş yeni komut başlatmaz.
    _set(busy: true, command: command);
    final clock = _ref.read(clockProvider);
    final tapped = clock();
    if (!_ref.read(vehicleLinkProvider).connected) {
      var paired = false;
      final sub = _ref.listen<VehicleLinkState>(vehicleLinkProvider, (_, s) {
        if (s.phase == VehicleLinkPhase.pairing) paired = true;
      });
      final bool ok;
      try {
        ok = await _ref.read(vehicleLinkProvider.notifier).connect();
      } finally {
        sub.close();
      }
      if (!mounted) return;
      if (!ok) {
        final link = _ref.read(vehicleLinkProvider);
        _set(
          error: link.needsSetup ? null : link.error,
          setup: link.needsSetup,
        );
        return;
      }
      if (command == null) {
        _set(notice: 'Araca bağlandı.');
        return;
      }
      if (paired || clock().difference(tapped) > sendWindow) {
        _set(notice: 'Araca bağlandı. İşlem için yeniden dokunun.');
        return;
      }
    }
    if (command == null) {
      _set();
      return;
    }
    try {
      await _ref
          .read(smartAccessControllerProvider)
          .sendCommand(
            command,
            approval: const CommandApproval(
              userConfirmed: true,
              safeConditionConfirmed: true,
            ),
          );
      if (!mounted) return;
      _ref.read(carPoseProvider.notifier).applyConfirmed(command);
      _set(notice: _success(command));
    } catch (e) {
      if (mounted) _set(error: commandErrorText(e));
    }
  }

  void _set({
    bool busy = false,
    int? command,
    String? error,
    bool setup = false,
    String? notice,
  }) {
    state = QuickCommandState(
      busy: busy,
      command: command,
      error: error,
      setupId: state.setupId + (setup ? 1 : 0),
      notice: notice ?? state.notice,
      noticeId: state.noticeId + (notice == null ? 0 : 1),
    );
  }
}
