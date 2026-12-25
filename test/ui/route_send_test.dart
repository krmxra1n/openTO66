// Paylaş menüsünden araca gönderme: otomatik gönderim, belirsiz yer, hata,
// giriş/araç bekleme ve süre aşımı. Gerçek ağ/telefon servisi yok.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/map_url_parser.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/route_payload.dart';
import 'package:opento66/src/cloud/route_service.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/route_send.dart';
import 'package:opento66/src/ui/route_share_screen.dart';
import 'package:opento66/src/ui/ui_providers.dart';

const _link = 'Örnek Kafe\nhttps://maps.app.goo.gl/x';

class _FakeRoute implements RouteService {
  bool certain = true;
  bool found = true;
  Object? shareError;
  final sent = <CompanionPayload>[];

  @override
  Future<MapDestination> preview(String text) async => MapDestination(
    provider: MapProvider.google,
    sourceUrl: 'x',
    name: 'Örnek Kafe',
    latitude: found ? 41.0 : null,
    longitude: found ? 29.0 : null,
    address: const RouteAddress(city: 'İzmir', district: 'Konak'),
    certain: certain,
  );

  @override
  Future<RoutePoint?> resolveStartingPoint(VinEntry vehicle) async =>
      const RoutePoint(placeName: 'Araç', latitude: 40, longitude: 28);

  @override
  CompanionPayload buildPayload({
    required RoutePoint? startingPoint,
    required MapDestination destination,
    List<RoutePoint> waypoints = const [],
  }) => buildCompanionPayload(
    startingPoint: startingPoint,
    destination: destination,
  );

  @override
  Future<void> shareVerified(CompanionPayload payload) async {
    sent.add(payload);
    if (shareError case final e?) throw e;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final _car = VinEntry(vin: 'TESTVIN0000000001', name: 'Test');

Future<ProviderContainer> _container(
  _FakeRoute route, {
  bool vehicle = true,
  DateTime Function()? clock,
}) async {
  final c = ProviderContainer(
    overrides: [
      routeServiceProvider.overrideWithValue(route),
      currentRouteProvider.overrideWith((ref) async => null),
      tokenStoreProvider.overrideWithValue(
        InMemoryTokenStore(
          TokenSet(
            accessToken: 'sentetik',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
          ),
        ),
      ),
      shareInboxProvider.overrideWith((ref) => ShareInbox(ref, clock: clock)),
      if (vehicle) selectedVehicleProvider.overrideWith((ref) => _car),
    ],
  );
  addTearDown(c.dispose);
  await c.read(authControllerProvider.notifier).restore();
  c.listen(routeSendProvider, (_, _) {});
  return c;
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('paylaşılan yer kendiliğinden bir kez gönderilir', () async {
    final route = _FakeRoute();
    final c = await _container(route);
    c.read(shareInboxProvider).receive(_link);
    await _settle();
    expect(route.sent, hasLength(1));
    expect(route.sent.single.arrivalPoint.placeName, 'Örnek Kafe');
    expect(route.sent.single.arrivalPoint.address.city, 'İzmir');
    final s = c.read(routeSendProvider);
    expect(s.phase, RouteSendPhase.sent);
    expect(s.canSend, isFalse);
    c.read(shareInboxProvider).flush();
    await _settle();
    expect(route.sent, hasLength(1));
  });

  test('kesin olmayan yer kullanıcı onayı bekler', () async {
    final route = _FakeRoute()..certain = false;
    final c = await _container(route);
    c.read(shareInboxProvider).receive(_link);
    await _settle();
    expect(route.sent, isEmpty);
    expect(c.read(routeSendProvider).canSend, isTrue);
    await c.read(routeSendProvider.notifier).send();
    expect(route.sent, hasLength(1));
  });

  test('konum bulunamazsa gönderilmez ve söylenir', () async {
    final route = _FakeRoute()..found = false;
    final c = await _container(route);
    c.read(shareInboxProvider).receive(_link);
    await _settle();
    expect(route.sent, isEmpty);
    expect(c.read(routeSendProvider).error, contains('konumu bulunamadı'));
  });

  test('sunucu reddi gösterilir, kendiliğinden yinelenmez', () async {
    final route = _FakeRoute()
      ..shareError = const ApiHttpException(
        'Servis hatası (HTTP 400).',
        statusCode: 400,
        serverMessage: 'alan eksik',
      );
    final c = await _container(route);
    c.read(shareInboxProvider).receive(_link);
    await _settle();
    expect(route.sent, hasLength(1));
    final s = c.read(routeSendProvider);
    expect(s.error, 'Servis hatası (HTTP 400). alan eksik');
    expect(s.canSend, isTrue);
  });

  test('araç seçilene kadar bekler, sonra gönderir', () async {
    final route = _FakeRoute();
    final c = await _container(route, vehicle: false);
    c.read(shareInboxProvider).receive(_link);
    await _settle();
    expect(route.sent, isEmpty);
    expect(c.read(pendingShareProvider), isNotNull);
    c.read(selectedVehicleProvider.notifier).state = _car;
    c.read(shareInboxProvider).flush();
    await _settle();
    expect(route.sent, hasLength(1));
    expect(c.read(pendingShareProvider), isNull);
  });

  test('uzun süre bekleyen paylaşım gönderilmez', () async {
    var now = DateTime(2026, 1, 1, 12);
    final route = _FakeRoute();
    final c = await _container(route, vehicle: false, clock: () => now);
    c.read(shareInboxProvider).receive(_link);
    now = now.add(const Duration(minutes: 11));
    c.read(selectedVehicleProvider.notifier).state = _car;
    c.read(shareInboxProvider).flush();
    await _settle();
    expect(route.sent, isEmpty);
    expect(c.read(pendingShareProvider), isNull);
  });

  test('boş paylaşım yok sayılır', () async {
    final c = await _container(_FakeRoute());
    c.read(shareInboxProvider).receive('  ');
    c.read(shareInboxProvider).receive(null);
    expect(c.read(pendingShareProvider), isNull);
    expect(c.read(routeSendProvider).phase, RouteSendPhase.idle);
  });

  Future<void> pumpScreen(WidgetTester tester, _FakeRoute route) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          routeServiceProvider.overrideWithValue(route),
          currentRouteProvider.overrideWith((ref) async => null),
          selectedVehicleProvider.overrideWith((ref) => _car),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const RouteShareScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  const sendButton = Key('route_share_button');

  testWidgets('"Araca gönder" boşken de görünür; tek dokunuşla gönderir', (
    tester,
  ) async {
    final route = _FakeRoute();
    await pumpScreen(tester, route);
    expect(find.text('Araca gönder'), findsOneWidget);
    expect(find.text('Aracımı bul'), findsNothing);
    await tester.tap(find.byKey(sendButton));
    await tester.pumpAndSettle();
    expect(route.sent, isEmpty);

    await tester.enterText(find.byKey(const Key('route_url_field')), _link);
    await tester.pump();
    await tester.tap(find.byKey(sendButton));
    await tester.pumpAndSettle();
    expect(route.sent, hasLength(1));
    expect(find.text('Örnek Kafe'), findsOneWidget);
    expect(find.text('Araca gönderildi'), findsOneWidget);
    expect(find.text('Araca gönder'), findsOneWidget);
  });

  testWidgets('kesin olmayan yerde ikinci dokunuş gerekir', (tester) async {
    final route = _FakeRoute()..certain = false;
    await pumpScreen(tester, route);
    await tester.enterText(find.byKey(const Key('route_url_field')), _link);
    await tester.pump();
    await tester.tap(find.byKey(sendButton));
    await tester.pumpAndSettle();
    expect(route.sent, isEmpty);
    expect(find.text('Konak, İzmir'), findsOneWidget);
    await tester.tap(find.byKey(sendButton));
    await tester.pumpAndSettle();
    expect(route.sent, hasLength(1));
  });

  testWidgets('yapıştırınca hedef gösterilir, gönderme kullanıcıya kalır', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': _link} : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final route = _FakeRoute();
    await pumpScreen(tester, route);
    await tester.tap(find.byKey(const Key('route_paste_button')));
    await tester.pumpAndSettle();
    expect(find.text('Örnek Kafe'), findsOneWidget);
    expect(route.sent, isEmpty);
    await tester.tap(find.byKey(sendButton));
    await tester.pumpAndSettle();
    expect(route.sent, hasLength(1));
  });

  test('Android: paylaş menüsü kaydı ve kanal adları eşleşir', () {
    const kt = 'android/app/src/main/kotlin/dev/opento66/app';
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final share = manifest.substring(manifest.indexOf('.ShareActivity'));
    final entry = share.substring(0, share.indexOf('</activity>'));
    expect(entry, contains('android.intent.action.SEND'));
    expect(entry, contains('text/plain'));
    final main = File('$kt/MainActivity.kt').readAsStringSync();
    expect(main, contains('"${ShareBridge.channel.name}"'));
    expect(main, contains('"dev.opento66/places"'));
  });
}
