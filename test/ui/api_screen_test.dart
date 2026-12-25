// API sayfası: dosya ekleme, hatalı dosya, değiştirme ve kaldırma.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/main.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/core/api_profile.dart';
import 'package:opento66/src/home_widget/widget_providers.dart';
import 'package:opento66/src/notifications/notification_providers.dart';
import 'package:opento66/src/router/app_router.dart';
import 'package:opento66/src/ui/api_profile_providers.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _example = File('docs/api-ornek.json').readAsStringSync();

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

/// Oturum silinirken hangi API dosyasının etkin olduğunu kaydeder.
class _Tokens extends InMemoryTokenStore {
  _Tokens([super.tokens]);
  final activeAtClear = <String?>[];
  bool failClear = false;

  @override
  Future<void> clear() async {
    if (failClear) throw StateError('silinemedi');
    activeAtClear.add(ApiProfile.active?.name);
    await super.clear();
  }
}

void main() {
  late SharedPreferences prefs;
  Uint8List? picked;

  setUp(() async {
    final before = ApiProfile.active;
    addTearDown(() => ApiProfile.active = before);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    picked = _bytes(_example);
  });

  Future<ProviderContainer> open(WidgetTester tester, _Tokens tokens) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...buildWiringOverrides(),
          sharedPreferencesProvider.overrideWithValue(prefs),
          tokenStoreProvider.overrideWithValue(tokens),
          // Platform eklentileri testte yok.
          widgetPublisherProvider.overrideWithValue(null),
          foregroundMonitorProvider.overrideWithValue(null),
          apiFilePickerProvider.overrideWithValue(() async => picked),
        ],
        child: const OpenTo66App(),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  }

  testWidgets(
    'dosya yokken giriş yerine ekleme istenir; ekleyince giriş açılır',
    (tester) async {
      ApiProfile.active = null;
      await open(tester, _Tokens());
      expect(find.byKey(const Key('login_button')), findsNothing);

      await tester.tap(find.byKey(const Key('login_add_api')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('api_pick')));
      await tester.pumpAndSettle();
      // Onaydan önce adresler görünür ve hiçbir şey değişmez.
      expect(find.textContaining('login.example.com'), findsOneWidget);
      expect(find.textContaining('vehicle.example.com'), findsOneWidget);
      expect(ApiProfile.active, isNull);

      await tester.tap(find.byKey(const Key('api_confirm')));
      await tester.pumpAndSettle();
      expect(ApiProfile.active?.name, 'Örnek araç bulutu');
      expect(ApiProfileStore(prefs).load()?.name, 'Örnek araç bulutu');
      expect(find.byKey(const Key('login_button')), findsOneWidget);
    },
  );

  testWidgets('hatalı dosya, vazgeçme ve onaylamama hiçbir şeyi değiştirmez', (
    tester,
  ) async {
    ApiProfile.active = null;
    await open(tester, _Tokens());
    await tester.tap(find.byKey(const Key('login_add_api')));
    await tester.pumpAndSettle();

    picked = _bytes('{"a":1}');
    await tester.tap(find.byKey(const Key('api_pick')));
    await tester.pumpAndSettle();
    expect(find.text('Bu dosya bir API dosyası değil.'), findsOneWidget);

    picked = null;
    await tester.tap(find.byKey(const Key('api_pick')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('api_error')), findsNothing);

    picked = _bytes(_example);
    await tester.tap(find.byKey(const Key('api_pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(ApiProfile.active, isNull);
    expect(prefs.getString(ApiProfileStore.key), isNull);
  });

  final session = TokenSet(
    accessToken: 'sentetik',
    refreshToken: 'sentetik',
    expiresAt: DateTime.now().add(const Duration(hours: 1)),
  );

  testWidgets('oturum açıkken değiştirme: önce oturum kapanır', (tester) async {
    final tokens = _Tokens(session);
    final c = await open(tester, tokens);
    expect(c.read(authControllerProvider).status, AuthStatus.authenticated);
    c.read(appRouterProvider).push(AppRoutes.api);
    await tester.pumpAndSettle();

    picked = _bytes(_example.replaceFirst('Örnek araç bulutu', 'Yeni'));
    await tester.tap(find.byKey(const Key('api_pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('api_confirm')));
    await tester.pumpAndSettle();

    expect(tokens.activeAtClear, ['Örnek araç bulutu']);
    expect(ApiProfile.active?.name, 'Yeni');
    expect(await tokens.read(), isNull);
    expect(find.byKey(const Key('login_button')), findsOneWidget);
  });

  testWidgets('oturum kapatılamazsa dosya değişmez', (tester) async {
    final tokens = _Tokens(session);
    final c = await open(tester, tokens);
    c.read(appRouterProvider).push(AppRoutes.api);
    await tester.pumpAndSettle();
    tokens.failClear = true;
    await tester.tap(find.byKey(const Key('api_remove')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('api_confirm')));
    await tester.pumpAndSettle();
    expect(ApiProfile.active?.name, 'Örnek araç bulutu');
    expect(await tokens.read(), isNotNull);
    expect(find.byKey(const Key('api_error')), findsOneWidget);
  });

  testWidgets('eski API dosyasıyla yeni ekranlar ne yapılacağını söyler', (
    tester,
  ) async {
    final j = jsonDecode(_example) as Map<String, dynamic>;
    for (final k in ['driveInsights', 'serviceCards', 'supportTickets']) {
      (j['paths'] as Map).remove(k);
    }
    (j['hosts'] as Map).remove('support');
    ApiProfile.active = ApiProfile.parse(jsonEncode(j));
    final c = await open(tester, _Tokens(session));
    c.read(appRouterProvider).push(AppRoutes.supportTickets);
    await tester.pumpAndSettle();
    expect(find.text(ApiFeatureMissingException.message), findsOneWidget);
  });

  testWidgets('kaldırınca kayıt silinir ve giriş kapanır', (tester) async {
    final c = await open(tester, _Tokens(session));
    await ApiProfileStore(prefs).save(ApiProfile.active!);
    c.read(appRouterProvider).push(AppRoutes.api);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('api_remove')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('api_confirm')));
    await tester.pumpAndSettle();
    expect(ApiProfile.active, isNull);
    expect(prefs.getString(ApiProfileStore.key), isNull);
    expect(find.byKey(const Key('login_add_api')), findsOneWidget);
  });
}
