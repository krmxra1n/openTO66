// Görünüm tercihleri: tema modu, araç modeli/rengi kalıcılığı ve model tahmini.
// Hassas veri (VIN/plaka/token) tercihlere ASLA yazılmaz.

import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/appearance/car_catalog.dart';
import 'package:opento66/src/ui/settings_screen.dart';
import 'package:opento66/src/ui/ui_providers.dart';

const _allowedKeys = {PrefKeys.themeMode, PrefKeys.carModel, PrefKeys.carColor};

Future<SharedPreferences> _prefs([
  Map<String, Object> initial = const {},
]) async {
  SharedPreferences.setMockInitialValues(initial);
  return SharedPreferences.getInstance();
}

VehicleSummary _summaryWithModel(String model) => VehicleSummary(
  vehicleKey: vehicleKeyFor('TESTVIN0000000001'),
  name: 'Test',
  model: model,
);

void main() {
  group('tema modu', () {
    test('varsayılan Sistem; seçim kalıcıdır', () async {
      final prefs = await _prefs();
      var c = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      expect(c.read(themeModeProvider), ThemeMode.system);

      await c.read(themeModeProvider.notifier).set(ThemeMode.dark);
      expect(c.read(themeModeProvider), ThemeMode.dark);
      c.dispose();

      // Uygulama yeniden açılırken aynı tercihler okunur.
      c = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(c.dispose);
      expect(c.read(themeModeProvider), ThemeMode.dark);
      expect(prefs.getKeys().difference(_allowedKeys), isEmpty);
    });

    test('SharedPreferences verilmezse bellekte çalışır', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(themeModeProvider), ThemeMode.system);
      await c.read(themeModeProvider.notifier).set(ThemeMode.light);
      expect(c.read(themeModeProvider), ThemeMode.light);
    });
  });

  group('araç modeli', () {
    test('model tahmini: sedan kodu geçerse Sedan, yoksa SUV', () {
      expect(guessCarModel(['Test MODELS V2']), CarModel.sedan);
      expect(guessCarModel(['models']), CarModel.sedan);
      expect(guessCarModel(['MODELX', null]), CarModel.suv);
      expect(guessCarModel([null, '']), CarModel.suv);
    });

    test(
      'VehicleSummary.model → tahmin; kullanıcı seçimi tahmini ezer',
      () async {
        final prefs = await _prefs();
        final c = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            selectedVehicleProvider.overrideWith(
              (ref) => VinEntry(vin: 'TESTVIN0000000001'),
            ),
            vehicleSummaryProvider.overrideWith(
              (ref) async => _summaryWithModel('Test MODELS'),
            ),
          ],
        );
        addTearDown(c.dispose);

        await c.read(vehicleSummaryProvider.future);
        expect(c.read(carModelProvider), CarModel.sedan); // tahmin

        await c.read(carModelChoiceProvider.notifier).select(CarModel.suv);
        expect(c.read(carModelProvider), CarModel.suv); // elle seçim ezer
        expect(prefs.getString(PrefKeys.carModel), 'suv');
      },
    );

    test('model bilgisi yoksa SUV, renk Gri', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(carModelProvider), CarModel.suv);
      expect(c.read(carColorProvider).id, 'gri');
    });

    test('renk o modelde yoksa Gri\'ya düşer; katalog dosyaları tutarlı', () {
      expect(CarModel.suv.resolveColor('mavi').id, 'gri');
      expect(CarModel.sedan.resolveColor('mavi').id, 'mavi');
      expect(CarModel.suv.colors, hasLength(7));
      expect(CarModel.sedan.colors, hasLength(7));
      expect(
        carAssetPath(CarModel.sedan, CarModel.sedan.resolveColor('adacayi')),
        'assets/cars/sedan_adacayi.png',
      );
    });
  });

  testWidgets('Ayarlar: model/renk/tema seçimi kalıcı ve hassas veri yazmaz', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final prefs = await _prefs();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
          selectedVehicleProvider.overrideWith(
            (ref) => VinEntry(vin: 'TESTVIN0000000001', plate: '34TEST123'),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsScreen)),
    );

    // Sedan + Mavi
    await tester.tap(find.text('Sedan'));
    await tester.pumpAndSettle();
    expect(container.read(carModelProvider), CarModel.sedan);
    await tester.tap(find.byKey(const Key('car_color_mavi')));
    await tester.pump();
    expect(container.read(carColorProvider).id, 'mavi');

    // SUV'a dönünce Mavi yok → Gri.
    await tester.tap(find.text('SUV'));
    await tester.pumpAndSettle();
    expect(container.read(carModelProvider), CarModel.suv);
    expect(container.read(carColorProvider).id, 'gri');

    // Tema: Koyu
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('theme_mode_segment')),
        matching: find.text('Koyu'),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(
      find.byType(CupertinoSlidingSegmentedControl<ThemeMode>),
      findsOneWidget,
    );

    // Yalnızca 3 görünüm anahtarı; VIN/plaka/token değeri yok.
    expect(prefs.getKeys().difference(_allowedKeys), isEmpty);
    for (final k in prefs.getKeys()) {
      final v = '${prefs.get(k)}';
      expect(v.contains('TESTVIN'), isFalse);
      expect(v.contains('34TEST'), isFalse);
    }
  });
}
