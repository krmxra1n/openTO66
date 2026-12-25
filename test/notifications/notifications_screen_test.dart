// Ayarlar > Bildirimler ekranı ve bildirime dokunma yönlendirmesi.
// Gerçek bildirim/WorkManager çağrısı YOK (sahte bildirici + zamanlayıcı).

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/oauth_browser.dart';
import 'package:opento66/src/auth/token_endpoint.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/background/monitor_engine.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/home_widget/widget_launch.dart';
import 'package:opento66/src/notifications/notification_content.dart';
import 'package:opento66/src/notifications/notification_prefs.dart';
import 'package:opento66/src/notifications/notification_providers.dart';
import 'package:opento66/src/notifications/notifier.dart';
import 'package:opento66/src/router/app_router.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/notifications_settings_screen.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/ui/vehicle_link.dart';

import '../background/support/fakes.dart';

class _CountingLink extends VehicleLinkController {
  _CountingLink(super.ref);

  int connects = 0;

  @override
  Future<bool> connect({bool setup = false}) async {
    connects++;
    return true;
  }
}

void main() {
  late SharedPreferences prefs;
  late FakeNotifier notifier;
  late FakeScheduler scheduler;

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 8000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          notifierProvider.overrideWithValue(notifier),
          monitorSchedulerProvider.overrideWithValue(scheduler),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const NotificationsSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    notifier = FakeNotifier()..perm = NotifyPermission.denied;
    scheduler = FakeScheduler();
  });

  testWidgets('açılış izin İSTEMEZ; açıklama kartı + buton görünür', (t) async {
    await pump(t);
    expect(find.byKey(const Key('notify_permission_card')), findsOneWidget);
    expect(find.byKey(const Key('notify_enable_button')), findsOneWidget);
    expect(find.byKey(const Key('notify_master_switch')), findsNothing);
    expect(notifier.permissionRequests, 0);
    expect(scheduler.enabled, 0);
    expect(prefs.getBool(NotifyKeys.enabled), isNull);
  });

  testWidgets('butona basınca izin istenir, ana anahtar açılır, plan kurulur', (
    t,
  ) async {
    await pump(t);
    await t.tap(find.byKey(const Key('notify_enable_button')));
    await t.pumpAndSettle();
    expect(notifier.permissionRequests, 1);
    expect(scheduler.enabled, 1);
    expect(prefs.getBool(NotifyKeys.enabled), isTrue);
    expect(find.byKey(const Key('notify_master_switch')), findsOneWidget);
    expect(find.byKey(const Key('notify_permission_card')), findsNothing);
  });

  testWidgets('izin reddedilirse ana anahtar açılmaz, ayarlara yönlendirir', (
    t,
  ) async {
    notifier.grantOnRequest = false;
    await pump(t);
    await t.tap(find.byKey(const Key('notify_enable_button')));
    await t.pumpAndSettle();
    expect(notifier.permissionRequests, 1);
    expect(scheduler.enabled, 0);
    expect(prefs.getBool(NotifyKeys.enabled), isNull);
    expect(find.byKey(const Key('notify_denied_note')), findsOneWidget);
    await t.tap(find.text('Sistem ayarlarını aç'));
    expect(notifier.settingsOpened, 1);
  });

  testWidgets('olay anahtarları: varsayılanlar ve kalıcılık', (t) async {
    SharedPreferences.setMockInitialValues({NotifyKeys.enabled: true});
    prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    notifier.perm = NotifyPermission.granted;
    await pump(t);
    bool on(VehicleEventType e) => t
        .widget<CupertinoSwitch>(find.byKey(Key('notify_event_${e.name}')))
        .value;
    expect(on(VehicleEventType.chargeStarted), isTrue);
    expect(
      on(VehicleEventType.chargeInterruptions),
      isFalse,
    ); // varsayılan kapalı
    await t.tap(
      find.byKey(
        Key('notify_event_${VehicleEventType.chargeInterruptions.name}'),
      ),
    );
    await t.pumpAndSettle();
    expect(on(VehicleEventType.chargeInterruptions), isTrue);
    expect(
      prefs.getBool(NotifyKeys.event(VehicleEventType.chargeInterruptions)),
      isTrue,
    );
    // Kapatılamaz satır anahtar taşımaz.
    expect(find.text('Oturum yenilenmeli'), findsOneWidget);
    // flutter_test varsayılan platformu Android: canlı takip anahtarı görünür.
    expect(find.byKey(const Key('notify_live_switch')), findsOneWidget);
  });

  testWidgets('sessiz saatler anahtarı saat satırlarını açar', (t) async {
    SharedPreferences.setMockInitialValues({NotifyKeys.enabled: true});
    prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    notifier.perm = NotifyPermission.granted;
    await pump(t);
    expect(find.byKey(const Key('notify_quiet_start')), findsNothing);
    await t.tap(find.byKey(const Key('notify_quiet_switch')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('notify_quiet_start')), findsOneWidget);
    expect(find.text('23:00'), findsOneWidget);
    expect(find.text('07:00'), findsOneWidget);
    expect(prefs.getBool(NotifyKeys.quietEnabled), isTrue);
  });

  testWidgets('son arka plan kontrolü satırı', (t) async {
    SharedPreferences.setMockInitialValues({
      NotifyKeys.enabled: true,
      'monitor.state':
          '{"init":1,"lr":${DateTime.now().millisecondsSinceEpoch},"lrr":"ok"}',
    });
    prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    notifier.perm = NotifyPermission.granted;
    await pump(t);
    expect(find.byKey(const Key('notify_last_run')), findsOneWidget);
    expect(find.textContaining('Bugün'), findsOneWidget);
    expect(find.text('Başarılı'), findsOneWidget);
  });

  group('bildirime dokununca yönlendirme', () {
    late List<String> visited;

    Future<ProviderContainer> setup() async {
      visited = [];
      final store = InMemoryTokenStore(
        TokenSet(
          accessToken: 'x',
          refreshToken: 'y',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(path: '/', builder: (_, _) => const SizedBox()),
          GoRoute(
            path: AppRoutes.vehicle,
            builder: (_, s) {
              visited.add(s.matchedLocation);
              return const SizedBox();
            },
            routes: [
              for (final page in [
                'charging',
                'climate',
                'route',
                'smart-access',
              ])
                GoRoute(
                  path: page,
                  builder: (_, s) {
                    visited.add(s.matchedLocation);
                    return const SizedBox();
                  },
                ),
            ],
          ),
        ],
      );
      final c = ProviderContainer(
        overrides: [
          appRouterProvider.overrideWithValue(router),
          vehicleLinkProvider.overrideWith(_CountingLink.new),
          authControllerProvider.overrideWith(
            (ref) => AuthController(
              store: store,
              endpoint: _NoEndpoint(),
              browser: _NoBrowser(),
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      await c.read(authControllerProvider.notifier).restore();
      return c;
    }

    testWidgets('araç seçili: Şarj ekranı açılır', (t) async {
      final c = await setup();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp.router(routerConfig: c.read(appRouterProvider)),
        ),
      );
      c.read(selectedVehicleProvider.notifier).state = VinEntry(vin: 'V');
      c
          .read(notificationNavigatorProvider)
          .handlePayload(NotifyTarget.charging.payload);
      await t.pumpAndSettle();
      expect(visited, contains(AppRoutes.charging));
    });

    testWidgets('widget düğmeleri kendi sayfasını açar; yalnızca Anahtar '
        'araca bağlanmayı başlatır', (t) async {
      final c = await setup();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp.router(routerConfig: c.read(appRouterProvider)),
        ),
      );
      c.read(selectedVehicleProvider.notifier).state = VinEntry(vin: 'V');
      final link = c.read(vehicleLinkProvider.notifier) as _CountingLink;
      Future<void> opens(String target, String page) async {
        visited.clear();
        c
            .read(notificationNavigatorProvider)
            .handlePayload(parseWidgetTarget(target)!.payload);
        await t.pumpAndSettle();
        expect(visited, contains(page));
      }

      await opens('climate', AppRoutes.climate);
      await opens('route', AppRoutes.route);
      expect(link.connects, 0);
      await opens('key', AppRoutes.smartAccess);
      expect(link.connects, 1);
    });

    testWidgets('araç seçili değilse hedef bekletilir, seçilince açılır', (
      t,
    ) async {
      final c = await setup();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp.router(routerConfig: c.read(appRouterProvider)),
        ),
      );
      final nav = c.read(notificationNavigatorProvider);
      nav.handlePayload(NotifyTarget.vehicle.payload);
      await t.pumpAndSettle();
      expect(visited, isEmpty);
      expect(c.read(pendingNotifyTargetProvider), NotifyTarget.vehicle);
      c.read(selectedVehicleProvider.notifier).state = VinEntry(vin: 'V');
      nav.flushPending();
      await t.pumpAndSettle();
      expect(visited, [AppRoutes.vehicle]);
      expect(c.read(pendingNotifyTargetProvider), isNull);
    });

    testWidgets('bilinmeyen/zararlı payload yok sayılır', (t) async {
      final c = await setup();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp.router(routerConfig: c.read(appRouterProvider)),
        ),
      );
      c.read(selectedVehicleProvider.notifier).state = VinEntry(vin: 'V');
      final nav = c.read(notificationNavigatorProvider);
      nav.handlePayload('/vehicle/charging?vin=ABC');
      nav.handlePayload('opento66:evil');
      nav.handlePayload(null);
      await t.pumpAndSettle();
      expect(visited, isEmpty);
      expect(c.read(pendingNotifyTargetProvider), isNull);
    });
  });
}

class _NoEndpoint implements TokenEndpoint {
  @override
  Future<TokenSet> refresh(TokenSet current) => throw UnimplementedError();

  @override
  Future<TokenSet> exchangeCode({
    required String code,
    required String codeVerifier,
    String? expectedNonce,
  }) => throw UnimplementedError();
}

class _NoBrowser implements AuthBrowser {
  @override
  Future<Uri> authorize(Uri url, {String? callbackScheme}) =>
      throw UnimplementedError();
}
