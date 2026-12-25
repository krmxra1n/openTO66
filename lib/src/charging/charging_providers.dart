/// Şarj takibi provider'ları (salt okunur; araca komut GÖNDERMEZ).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/appearance/appearance_providers.dart';
import '../ui/ui_providers.dart';
import 'charge_estimator.dart';
import 'charge_session_store.dart';
import 'charging_prefs.dart';

/// Şarj açıkken özetin otomatik yenilenme aralığı.
const Duration kChargeRefreshInterval = Duration(seconds: 60);

/// Şimdiki zaman kaynağı (testlerde sabitlenebilir).
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Örnek + oturum deposu. `shared_preferences` yoksa yalnızca bellekte.
final chargeSessionStoreProvider = ChangeNotifierProvider<ChargeSessionStore>(
  (ref) => ChargeSessionStore(prefs: ref.watch(sharedPreferencesProvider)),
);

/// Hedef % (yalnızca tahmin) ve elektrik fiyatı.
final chargingPrefsProvider =
    StateNotifierProvider<ChargingPrefsNotifier, ChargingPrefs>(
      (ref) => ChargingPrefsNotifier(ref.watch(sharedPreferencesProvider)),
    );

/// Özet + saklı örneklerden hesaplanan şarj çözümlemesi (özet yoksa null).
final chargeSnapshotProvider = Provider.autoDispose<ChargeSnapshot?>((ref) {
  final summary = ref.watch(vehicleSummaryProvider).valueOrNull;
  if (summary == null) return null;
  final store = ref.watch(chargeSessionStoreProvider);
  final prefs = ref.watch(chargingPrefsProvider);
  final now = ref.watch(clockProvider)();
  return ChargeEstimator.analyze(
    summary: summary,
    samples: store.samples,
    now: now,
    targetPercent: prefs.targetPercent,
    pricePerKwh: prefs.pricePerKwh,
  );
});
