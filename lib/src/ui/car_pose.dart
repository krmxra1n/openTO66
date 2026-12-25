/// Araç görselinin duruşu: kapılar, bagaj, ışıklar.
///
/// Kaynak: bu bağlantıda aracın ONAYLADIĞI son komutlar. Bağlantı kesilince
/// sıfırlanır, çünkü aracın o andaki gerçek durumu bilinmez.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_config.dart';

@immutable
class CarPose {
  const CarPose({this.locked, this.trunkOpen = false, this.started = false});

  /// `null` → bilinmiyor.
  final bool? locked;
  final bool trunkOpen;
  final bool started;

  /// Kilit açılınca kapılar açık çizilir.
  bool get doorsOpen => locked == false;

  /// Onaylanan komuttan sonraki duruş.
  CarPose after(int command) => switch (command) {
    CarCommand.doorOpen => _copy(locked: false),
    CarCommand.doorClose => _copy(locked: true, started: false),
    CarCommand.etgOpen => _copy(trunkOpen: true),
    CarCommand.etgClose => _copy(trunkOpen: false),
    CarCommand.carStart => _copy(started: true),
    _ => this,
  };

  CarPose _copy({bool? locked, bool? trunkOpen, bool? started}) => CarPose(
    locked: locked ?? this.locked,
    trunkOpen: trunkOpen ?? this.trunkOpen,
    started: started ?? this.started,
  );

  @override
  bool operator ==(Object other) =>
      other is CarPose &&
      other.locked == locked &&
      other.trunkOpen == trunkOpen &&
      other.started == started;

  @override
  int get hashCode => Object.hash(locked, trunkOpen, started);
}

class CarPoseNotifier extends StateNotifier<CarPose> {
  CarPoseNotifier() : super(const CarPose());

  void applyConfirmed(int command) => state = state.after(command);
  void reset() => state = const CarPose();
}

final carPoseProvider = StateNotifierProvider<CarPoseNotifier, CarPose>(
  (ref) => CarPoseNotifier(),
);
