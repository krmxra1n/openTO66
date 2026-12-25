// İnternetsiz kullanım, uçtan uca: gerçek yönlendirici, oturum, API istemcisi,
// sertifika kaynağı ve modül bağlantıları; ağ, BLE ve native SAHTEDİR.
// Bütün değerler sentetiktir.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/main.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_lock.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/token_endpoint.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/ble/smart_access_providers.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/offline/offline_vault.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/router/app_router.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/offline_access.dart';
import 'package:opento66/src/ui/offline_note.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/ui/vehicle_link.dart';

import 'support/link_fakes.dart';

String _b64(Object o) =>
    base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');

/// Süresi [until] anında dolan sentetik oturum.
TokenSet _session(DateTime until) => TokenSet(
  accessToken:
      '${_b64({'alg': 'none'})}.'
      '${_b64({'sub': kLinkAccountId, 'exp': until.millisecondsSinceEpoch ~/ 1000})}.s',
  refreshToken: 'sentetik',
  expiresAt: until,
);

/// Telefon + sunucu. [open] uygulamayı baştan açar; kayıtlar korunur.
class _Phone implements TokenEndpoint {
  bool online = true;
  bool carInAccount = true;
  bool keyOnServer = true;
  int soc = 64;
  final requests = <String>[];
  final secrets = InMemorySecretStore();
  final tokens = InMemoryTokenStore(
    _session(DateTime.now().add(const Duration(hours: 1))),
  );
  late SharedPreferences prefs;
  late LinkEnv link;
  late ProviderContainer container;

  @override
  Future<TokenSet> refresh(TokenSet current) async {
    if (!online) {
      throw const TokenEndpointException(
        TokenEndpointFailure.unreachable,
        'yok',
      );
    }
    return _session(DateTime.now().add(const Duration(hours: 1)));
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);

  Future<http.Response> _serve(http.Request r) async {
    if (!online) throw http.ClientException('yok');
    requests.add(r.url.path);
    final Object? body = switch (r.url.path) {
      final p when p == ApiPaths.vehicleList => {
        'ownedVins': [
          if (carInAccount) {'vinNumber': kLinkVin, 'name': 'Sentetik araç'},
        ],
        'friendVins': <Object>[],
      },
      final p when p == ApiPaths.vehicleInfo => {
        'telemetry': {
          'odometerStatus': {
            'odometerStatusContent': {
              'odometer': {'odometerValue': 24517864},
            },
          },
          'battery': {
            'content': {
              'batteryStateOfCharge': {'batteryStateOfChargeValue': soc},
            },
          },
        },
      },
      final p when p == ApiPaths.fetchCertificate =>
        keyOnServer
            ? {'certificateBase64': base64Encode(Uint8List(247))}
            : {'resultEnum': 'NotFound'},
      _ => null,
    };
    return body == null
        ? http.Response('', 404)
        : http.Response(jsonEncode(body), 200);
  }

  /// Oturumun süresi dolar (uygulama uzun süre kapalı kaldı).
  Future<void> expireSession() =>
      tokens.write(_session(DateTime.now().subtract(const Duration(days: 2))));

  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(360, 1500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    link = LinkEnv()..bonded = true;
    await t.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          ...buildWiringOverrides(),
          sharedPreferencesProvider.overrideWithValue(prefs),
          tokenStoreProvider.overrideWithValue(tokens),
          tokenEndpointProvider.overrideWithValue(this),
          authLockProvider.overrideWithValue(const NoAuthLock()),
          offlineVaultProvider.overrideWithValue(OfflineVault(secrets)),
          apiClientProvider.overrideWith(
            (ref) => ApiClient(
              tokenProvider: ref.read(cloudAccessTokenProvider),
              httpClient: MockClient(_serve),
            ),
          ),
          secureKeyChannelProvider.overrideWithValue(link.keys),
          smartAccessControllerProvider.overrideWithValue(link.controller),
          bleTransportProvider.overrideWithValue(link.transport),
          blePermissionProvider.overrideWithValue(() async => link.permission),
          bleBondedProvider.overrideWithValue((_) async => link.bonded),
          climateStatusProvider.overrideWith(
            (ref) async => const ClimateStatus(available: false),
          ),
        ],
        child: Consumer(
          builder: (_, ref, _) => MaterialApp.router(
            theme: AppTheme.light(),
            routerConfig: ref.watch(appRouterProvider),
          ),
        ),
      ),
    );
    container = ProviderScope.containerOf(t.element(find.byType(MaterialApp)));
    await container.read(authControllerProvider.notifier).restore();
    await run(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump();
  }

  Future<void> run(WidgetTester t, [int ms = 1400]) async {
    for (var i = 0; i < ms; i += 50) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }
}

Finder _k(String k) => find.byKey(Key(k));

Future<_Phone> _phone() async {
  SharedPreferences.setMockInitialValues({});
  return _Phone()..prefs = await SharedPreferences.getInstance();
}

void main() {
  testWidgets(
    'bir kez internetle açıldıktan sonra internetsiz açılır ve kilitler',
    (t) async {
      final p = await _phone();
      await p.open(t);
      expect(_k('offline_note'), findsNothing);
      expect(find.textContaining('64'), findsWidgets);
      await p.close(t);

      // Günler sonra, kapalı otopark: internet yok, oturumun süresi dolmuş.
      p.online = false;
      await p.expireSession();
      p.requests.clear();
      await p.open(t);
      expect(_k('login_button'), findsNothing);
      expect(_k('offline_note'), findsOneWidget);
      expect(find.textContaining('kullanmaya devam edebilirsiniz'), findsOne);
      expect(find.textContaining('64'), findsWidgets, reason: 'son batarya');
      expect(find.textContaining('24.518 km'), findsOneWidget);

      await t.tap(_k('control_lock'));
      await p.run(t);
      expect(p.link.controller.commands, [CarCommand.doorClose]);
      expect(p.requests, isEmpty);
      await p.close(t);
    },
  );

  testWidgets('internet gelince uyarı kaybolur, veri tazelenir', (t) async {
    final p = await _phone();
    await p.open(t);
    await p.close(t);
    p
      ..online = false
      ..soc = 41;
    await p.expireSession();
    await p.open(t);
    expect(_k('offline_note'), findsOneWidget);

    p.online = true;
    await p.run(t, OfflineNote.retryEvery.inMilliseconds + 1500);
    expect(_k('offline_note'), findsNothing);
    expect(find.textContaining('41'), findsWidgets);
    await p.close(t);
  });

  testWidgets('anahtar telefona hiç inmediyse açıkça söylenir', (t) async {
    final p = await _phone();
    p.keyOnServer = false;
    await p.open(t);
    await p.close(t);
    p.online = false;
    await p.open(t);
    expect(find.textContaining('bir kez internete bağlıyken'), findsOne);

    await t.tap(_k('control_lock'));
    await p.run(t);
    expect(p.link.controller.connects, 0);
    expect(p.link.controller.commands, isEmpty);
    expect(find.textContaining('henüz indirilmemiş'), findsWidgets);
    await p.close(t);
  });

  testWidgets('araç hesaptan kaldırıldıysa internet gelince kayıtlar silinir', (
    t,
  ) async {
    final p = await _phone();
    await p.open(t);
    await p.close(t);
    expect(p.secrets.values, hasLength(3));

    p
      ..online = false
      ..carInAccount = false
      ..keyOnServer = false;
    await p.open(t);
    expect(_k('control_lock'), findsOneWidget);

    p.online = true;
    await p.run(t, OfflineNote.retryEvery.inMilliseconds + 1500);
    expect(p.container.read(selectedVehicleProvider), isNull);
    expect(p.secrets.values, isEmpty);
    await p.close(t);
  });

  testWidgets('çıkış telefondaki kayıtları siler; internetsiz açılmaz', (
    t,
  ) async {
    final p = await _phone();
    await p.open(t);
    expect(p.secrets.values, hasLength(3));
    await p.container.read(authControllerProvider.notifier).logout();
    await p.run(t);
    expect(p.secrets.values, isEmpty);
    await p.close(t);

    p.online = false;
    await p.open(t);
    expect(_k('login_button'), findsOneWidget);
    expect(_k('control_lock'), findsNothing);
    await p.close(t);
  });
}
