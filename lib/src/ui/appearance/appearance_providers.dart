/// Görünüm tercihleri: tema modu, araç modeli, araç rengi.
///
/// GÜVENLİK: Yalnızca `themeMode`, `carModel`, `carColor` saklanır. VIN, plaka,
/// token gibi HİÇBİR hassas veri tercihlere yazılmaz; tercih araç bazlı değil,
/// tek ve geneldir. `shared_preferences` verilmezse (ör. test) tercihler yalnız
/// bellekte tutulur.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui_providers.dart';
import 'car_catalog.dart';

/// Tercih anahtarları (hassas olmayan).
class PrefKeys {
  PrefKeys._();

  static const themeMode = 'ui.themeMode';
  static const carModel = 'ui.carModel';
  static const carColor = 'ui.carColor';
}

/// `main()`'de `await SharedPreferences.getInstance()` ile alınıp override edilir.
/// Varsayılan null: tercihler bellekte kalır (kalıcı olmaz).
final sharedPreferencesProvider = Provider<SharedPreferences?>((ref) => null);

// ---------------------------------------------------------------------------
// Tema modu
// ---------------------------------------------------------------------------

String _themeModeToString(ThemeMode m) => switch (m) {
  ThemeMode.light => 'light',
  ThemeMode.dark => 'dark',
  ThemeMode.system => 'system',
};

ThemeMode _themeModeFromString(String? s) => switch (s) {
  'light' => ThemeMode.light,
  'dark' => ThemeMode.dark,
  _ => ThemeMode.system,
};

class ThemeModeNotifier extends StateNotifier<ThemeMode> {
  ThemeModeNotifier(this._prefs)
    : super(_themeModeFromString(_prefs?.getString(PrefKeys.themeMode)));

  final SharedPreferences? _prefs;

  Future<void> set(ThemeMode mode) async {
    state = mode;
    await _prefs?.setString(PrefKeys.themeMode, _themeModeToString(mode));
  }
}

/// Sistem / Açık / Koyu (varsayılan Sistem).
final themeModeProvider = StateNotifierProvider<ThemeModeNotifier, ThemeMode>(
  (ref) => ThemeModeNotifier(ref.watch(sharedPreferencesProvider)),
);

// ---------------------------------------------------------------------------
// Araç modeli
// ---------------------------------------------------------------------------

/// Kullanıcının elle seçtiği model; `null` = otomatik tahmin.
class CarModelChoiceNotifier extends StateNotifier<CarModel?> {
  CarModelChoiceNotifier(this._prefs)
    : super(CarModel.fromId(_prefs?.getString(PrefKeys.carModel)));

  final SharedPreferences? _prefs;

  Future<void> select(CarModel model) async {
    state = model;
    await _prefs?.setString(PrefKeys.carModel, model.id);
  }
}

final carModelChoiceProvider =
    StateNotifierProvider<CarModelChoiceNotifier, CarModel?>(
      (ref) => CarModelChoiceNotifier(ref.watch(sharedPreferencesProvider)),
    );

/// Seçili aracın özetinden/kaydından model tahmini: sedan kodu geçerse
/// Sedan, yoksa SUV. Yalnızca model adı okunur; VIN/plaka kullanılmaz.
final carModelGuessProvider = Provider<CarModel>((ref) {
  final entry = ref.watch(selectedVehicleProvider);
  final summary = ref.watch(vehicleSummaryProvider).valueOrNull;
  return guessCarModel([summary?.model, entry?.model, entry?.name]);
});

/// Etkin model: kullanıcı seçimi tahmini ezer.
final carModelProvider = Provider<CarModel>(
  (ref) =>
      ref.watch(carModelChoiceProvider) ?? ref.watch(carModelGuessProvider),
);

// ---------------------------------------------------------------------------
// Araç rengi
// ---------------------------------------------------------------------------

class CarColorChoiceNotifier extends StateNotifier<String?> {
  CarColorChoiceNotifier(this._prefs)
    : super(_prefs?.getString(PrefKeys.carColor));

  final SharedPreferences? _prefs;

  Future<void> select(String colorId) async {
    state = colorId;
    await _prefs?.setString(PrefKeys.carColor, colorId);
  }
}

final carColorChoiceProvider =
    StateNotifierProvider<CarColorChoiceNotifier, String?>(
      (ref) => CarColorChoiceNotifier(ref.watch(sharedPreferencesProvider)),
    );

/// Etkin renk: seçili model bu rengi içermiyorsa varsayılan renk.
final carColorProvider = Provider<CarColorSpec>((ref) {
  final model = ref.watch(carModelProvider);
  return model.resolveColor(ref.watch(carColorChoiceProvider));
});

/// Modeli kullanıcı seçimi olarak kaydeder; renk yeni modelde yoksa varsayılana düşer.
Future<void> selectCarModel(WidgetRef ref, CarModel model) async {
  final currentColor = ref.read(carColorChoiceProvider);
  await ref.read(carModelChoiceProvider.notifier).select(model);
  if (model.resolveColor(currentColor).id != currentColor) {
    await ref
        .read(carColorChoiceProvider.notifier)
        .select(model.defaultColor.id);
  }
}
