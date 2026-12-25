/// Şarj tercihleri: tahmin hedefi (%) ve elektrik fiyatı (₺/kWh).
///
/// GÜVENLİK: `targetPercent` YALNIZCA tahmin hedefidir; araca HİÇBİR komut
/// göndermez ve araçtaki şarj limitini değiştirmez. Hassas veri saklanmaz.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'charge_session_store.dart';

/// Seçilebilir tahmin hedefleri.
const List<int> kChargeTargets = [80, 90, 100];

class ChargingPrefs {
  const ChargingPrefs({this.targetPercent = 100, this.pricePerKwh});

  /// Tahmin hedefi: 80 / 90 / 100 (varsayılan 100).
  final int targetPercent;

  /// Opsiyonel elektrik fiyatı (₺/kWh).
  final double? pricePerKwh;

  ChargingPrefs copyWith({int? targetPercent, double? pricePerKwh}) =>
      ChargingPrefs(
        targetPercent: targetPercent ?? this.targetPercent,
        pricePerKwh: pricePerKwh ?? this.pricePerKwh,
      );
}

class ChargingPrefsNotifier extends StateNotifier<ChargingPrefs> {
  ChargingPrefsNotifier(this._prefs) : super(_read(_prefs));

  final SharedPreferences? _prefs;

  static ChargingPrefs _read(SharedPreferences? p) {
    final target = p?.getInt(ChargePrefKeys.targetPercent);
    final price = p?.getDouble(ChargePrefKeys.pricePerKwh);
    return ChargingPrefs(
      targetPercent: kChargeTargets.contains(target) ? target! : 100,
      pricePerKwh: (price != null && price > 0) ? price : null,
    );
  }

  /// Tahmin hedefini değiştirir (yalnızca bu uygulamadaki tahmin).
  Future<void> setTarget(int percent) async {
    if (!kChargeTargets.contains(percent)) return;
    state = state.copyWith(targetPercent: percent);
    await _prefs?.setInt(ChargePrefKeys.targetPercent, percent);
  }

  /// Elektrik fiyatını ayarlar; null / geçersiz → temizler.
  Future<void> setPrice(double? price) async {
    final valid =
        (price != null && price.isFinite && price > 0 && price <= 1000)
        ? price
        : null;
    state = ChargingPrefs(
      targetPercent: state.targetPercent,
      pricePerKwh: valid,
    );
    if (valid == null) {
      await _prefs?.remove(ChargePrefKeys.pricePerKwh);
    } else {
      await _prefs?.setDouble(ChargePrefKeys.pricePerKwh, valid);
    }
  }
}

/// Virgüllü/noktalı kullanıcı girdisini sayıya çevirir; geçersizse null.
double? parsePrice(String input) {
  final text = input.trim().replaceAll(',', '.');
  if (text.isEmpty) return null;
  final v = double.tryParse(text);
  return (v != null && v.isFinite && v > 0 && v <= 1000) ? v : null;
}
