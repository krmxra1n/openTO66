// UI smoke testleri: giriş ekranı, bayrak varsayılanları, iklim komutunun tek
// dokunuşta bir kez gitmesi ve yönlendirme kararı. Gerçek ağ/BLE/native
// çağrısı YAPILMAZ.

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:opento66/main.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/cloud/climate_service.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/core/feature_flags.dart';
import 'package:opento66/src/router/app_router.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/climate_screen.dart';
import 'package:opento66/src/ui/settings_screen.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/widgets/primary_button.dart';

/// Gönderilen iklim komutlarını sayan sahte servis (ağa çıkmaz).
class _FakeClimateService implements ClimateService {
  int sendCount = 0;

  /// Doluysa gönderim, tamamlanana kadar askıda kalır.
  Completer<void>? gate;

  @override
  Future<ClimateStatus> fetchStatus(String vin) async =>
      const ClimateStatus(available: true, activate: false, temperatureC: 22);

  @override
  Future<void> sendCommand(String vin, bool activate, double tempC) async {
    sendCount++;
    await gate?.future;
  }
}

Widget _app(Widget home, {List<Override> overrides = const []}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(theme: AppTheme.dark(), home: home),
  );
}

void _bigScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

final _testVehicle = VinEntry(vin: 'TESTVIN0000000001', name: 'Test aracı');

void main() {
  group('giriş / yönlendirme', () {
    testWidgets('oturum yokken giriş ekranı render olur', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...buildWiringOverrides(),
            tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
          ],
          child: const OpenTo66App(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Bağımsız giriş'), findsOneWidget);
      expect(find.textContaining('resmi uygulaması DEĞİLDİR'), findsOneWidget);
    });

    test('decideRedirect kararları', () {
      String? r(AuthStatus s, String loc, {bool veh = false}) =>
          decideRedirect(status: s, location: loc, hasSelectedVehicle: veh);
      expect(r(AuthStatus.unknown, '/login'), AppRoutes.splash);
      expect(r(AuthStatus.unknown, '/splash'), isNull);
      expect(r(AuthStatus.unauthenticated, '/vehicles'), AppRoutes.login);
      expect(r(AuthStatus.error, '/vehicle/climate'), AppRoutes.login);
      expect(r(AuthStatus.unauthenticated, '/login'), isNull);
      expect(r(AuthStatus.authenticated, '/login'), AppRoutes.vehicles);
      expect(r(AuthStatus.authenticated, '/vehicle/ota'), AppRoutes.vehicles);
      expect(r(AuthStatus.authenticated, '/vehicle/ota', veh: true), isNull);
      expect(r(AuthStatus.authenticated, '/settings'), isNull);
    });
  });

  group('özellik bayrakları', () {
    test('dört özellik açık, paylaşılan anahtar kapalı başlar', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final f = c.read(featureFlagsProvider);
      expect(f.climateCommand, isTrue);
      expect(f.routeSharePost, isTrue);
      expect(f.bleVehicleCommands, isTrue);
      expect(f.digitalKeyProvisioning, isTrue);
      expect(f.sharedKeyExperimental, isFalse);
    });

    testWidgets('ayarlar ekranında "Yakınken bağlan" dışında anahtar yok', (
      tester,
    ) async {
      _bigScreen(tester);
      await tester.pumpWidget(_app(const SettingsScreen()));

      expect(find.byType(CupertinoSwitch), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
    });
  });

  group('iklim ekranı', () {
    testWidgets(
      'tek dokunuş bir komut gönderir; çift dokunuş ikinciyi göndermez',
      (tester) async {
        _bigScreen(tester);
        final fake = _FakeClimateService()..gate = Completer<void>();
        await tester.pumpWidget(
          _app(
            const ClimateScreen(),
            overrides: [
              selectedVehicleProvider.overrideWith((ref) => _testVehicle),
              climateServiceProvider.overrideWithValue(fake),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final button = find.byKey(const Key('climate_send_button'));
        // Yeniden çizimden önce art arda iki dokunuş.
        await tester.tap(button);
        await tester.tap(button);
        await tester.pump();
        expect(fake.sendCount, 1);
        expect(tester.widget<PrimaryButton>(button).loading, isTrue);

        // Gönderim sürerken dokunuş.
        await tester.tap(button, warnIfMissed: false);
        await tester.pump();
        expect(fake.sendCount, 1);

        fake.gate!.complete();
        await tester.pumpAndSettle();
        expect(tester.widget<PrimaryButton>(button).loading, isFalse);
        expect(fake.sendCount, 1);
      },
    );
  });
}
