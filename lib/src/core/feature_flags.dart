import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Özellik bayrakları.
///
/// Oturum içidir (kalıcı değildir) ve paylaşılan anahtar dışında AÇIK başlar.
/// Kapalı bir bayrak ilgili yazma çağrısını en alt katmanda durdurur.
///
/// Bayrağın açık olması tek başına hiçbir şey göndermez: her yazma çağrısı
/// kullanıcının dokunuşunu bekler ve kendiliğinden yinelenmez.
class FeatureFlags {
  const FeatureFlags({
    this.climateCommand = true,
    this.routeSharePost = true,
    this.bleVehicleCommands = true,
    this.digitalKeyProvisioning = true,
    this.sharedKeyExperimental = false,
  });

  /// İklim aç/kapat + hedef sıcaklık komutu (gRPC `climateCommand`).
  final bool climateCommand;

  /// Rota paylaşımı canlı POST (rota ucu).
  final bool routeSharePost;

  /// BLE araç komutları (0x23: kilit/aç/bagaj/start). Her komut ayrıca onaylanır.
  final bool bleVehicleCommands;

  /// Dijital anahtar provisioning (certificateCreate/Claim). Riskli: diğer
  /// telefonlardaki anahtarları geçersiz kılabilir.
  final bool digitalKeyProvisioning;

  /// Paylaşılan anahtar / QR (0x24/0x25). Bu uygulamada YAZILMADI; bayrak hiçbir
  /// şeyi açmaz.
  final bool sharedKeyExperimental;

  FeatureFlags copyWith({
    bool? climateCommand,
    bool? routeSharePost,
    bool? bleVehicleCommands,
    bool? digitalKeyProvisioning,
    bool? sharedKeyExperimental,
  }) {
    return FeatureFlags(
      climateCommand: climateCommand ?? this.climateCommand,
      routeSharePost: routeSharePost ?? this.routeSharePost,
      bleVehicleCommands: bleVehicleCommands ?? this.bleVehicleCommands,
      digitalKeyProvisioning:
          digitalKeyProvisioning ?? this.digitalKeyProvisioning,
      sharedKeyExperimental:
          sharedKeyExperimental ?? this.sharedKeyExperimental,
    );
  }
}

class FeatureFlagsNotifier extends StateNotifier<FeatureFlags> {
  FeatureFlagsNotifier() : super(const FeatureFlags());

  void setClimateCommand(bool v) => state = state.copyWith(climateCommand: v);
  void setRouteSharePost(bool v) => state = state.copyWith(routeSharePost: v);
  void setBleVehicleCommands(bool v) =>
      state = state.copyWith(bleVehicleCommands: v);
  void setDigitalKeyProvisioning(bool v) =>
      state = state.copyWith(digitalKeyProvisioning: v);
  void setSharedKeyExperimental(bool v) =>
      state = state.copyWith(sharedKeyExperimental: v);
}

final featureFlagsProvider =
    StateNotifierProvider<FeatureFlagsNotifier, FeatureFlags>(
      (ref) => FeatureFlagsNotifier(),
    );
