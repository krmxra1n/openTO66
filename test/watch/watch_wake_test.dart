// Saatten gelen istek kapalı telefon uygulamasını arka planda açar: ekran
// çizilmez, aracı seçen olmaz ve istek uygulama hazır olmadan önce gelir.

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/cloud/climate_service.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/core/api_profile.dart';
import 'package:opento66/src/offline/offline_vault.dart';
import 'package:opento66/src/ui/offline_access.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/ui/watch_sync.dart';
import 'package:opento66/src/watch/watch_inbox.dart';
import 'package:opento66/src/watch/watch_models.dart';
import 'package:opento66/src/watch/watch_providers.dart';
import 'package:opento66/src/watch/watch_wake.dart';

import 'support/fake_watch_transport.dart';

const _in = AuthState(status: AuthStatus.authenticated);
const _out = AuthState(status: AuthStatus.unauthenticated);
const _accountId = 'sentetik-kimlik';

class _FakeAuth extends StateNotifier<AuthState> implements AuthController {
  _FakeAuth(super.state);

  void emit(AuthState s) => state = s;

  int restores = 0;

  @override
  Future<void> restore() async => restores++;

  @override
  Future<String?> validAccessToken() async =>
      state.isAuthenticated ? 'sentetik' : null;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeClimate implements ClimateService {
  final sent = <(String, bool, double)>[];
  ClimateStatus status = const ClimateStatus(
    available: true,
    activate: false,
    temperatureC: 21,
  );

  @override
  Future<ClimateStatus> fetchStatus(String vin) async => status;

  @override
  Future<void> sendCommand(String vin, bool activate, double tempC) async =>
      sent.add((vin, activate, tempC));
}

/// `ios/Runner/WatchInbox.swift` gibi davranır: dinleyen yokken saklar.
class _FakeInbox implements WatchInbox {
  _FakeInbox(this._deliver);

  final void Function(WatchMessage) _deliver;
  final waiting = <WatchMessage>[];
  bool listening = false;
  void Function()? _notify;

  void receive(WatchMessage m) {
    waiting.add(m);
    listening ? _flush() : _notify?.call();
  }

  void _flush() {
    final all = [...waiting];
    waiting.clear();
    all.forEach(_deliver);
  }

  void Function()? installed;

  @override
  Stream<Object?> get messages => const Stream<Object?>.empty();

  @override
  Future<bool> updateContext(Map<String, dynamic> context) async => false;

  @override
  void onEvent({
    required void Function() waiting,
    required void Function() installed,
  }) {
    _notify = waiting;
    this.installed = installed;
  }

  @override
  Future<bool> hasMessages() async => waiting.isNotEmpty;

  @override
  Future<void> setListening(bool value) async {
    listening = value;
    if (value) _flush();
  }
}

final _stored = VinEntry(vin: 'TESTVIN0000000001');
final _other = VinEntry(vin: 'TESTVIN0000000002');

class _Env {
  _Env({
    AuthState auth = _in,
    this.account = const VinLists(ownedVins: [], friendVins: []),
  }) : auth = _FakeAuth(auth);

  final _FakeAuth auth;
  final VinLists account;
  int accountReads = 0;
  final transport = FakeWatchTransport();
  final climate = _FakeClimate();
  final vault = OfflineVault(InMemorySecretStore());
  late final inbox = _FakeInbox(transport.emit);

  List<Override> get overrides => [
    authControllerProvider.overrideWith((ref) => auth),
    tokenStoreProvider.overrideWithValue(
      InMemoryTokenStore(const TokenSet(accessToken: 'sentetik')),
    ),
    accountIdProvider.overrideWithValue(_accountId),
    offlineVaultProvider.overrideWithValue(vault),
    vinListsProvider.overrideWith((ref) async {
      accountReads++;
      return account;
    }),
    vehicleSummaryProvider.overrideWith((ref) async {
      if (ref.watch(selectedVehicleProvider) == null) {
        throw StateError('Önce bir araç seçin.');
      }
      return const VehicleSummary(vehicleKey: 'k', name: 'Test');
    }),
    climateServiceProvider.overrideWithValue(climate),
    watchTransportProvider.overrideWithValue(transport),
    watchInboxProvider.overrideWithValue(inbox),
  ];

  void askClimate({bool on = true, num target = 22}) => inbox.receive(
    WatchMessage(
      type: WatchMessageType.climate,
      climate: {'on': on, 'target': target},
    ),
  );

  List<Object?> get answers => [
    for (final m in transport.sent)
      if (m.type == WatchMessageType.climate) m.climate,
  ];
}

/// Ekransız motordaki gibi: yalnızca sağlayıcılar vardır, arayüz yoktur.
Future<ProviderContainer> _headless(_Env e) async {
  final c = ProviderContainer(overrides: e.overrides);
  addTearDown(c.dispose);
  await c.read(watchSyncProvider).start();
  await pumpEventQueue();
  return c;
}

void main() {
  test('uygulama hazır olmadan gelen klima isteği bir kez uygulanır', () async {
    final e = _Env();
    await e.vault.saveVehicle(_accountId, _stored);
    e.askClimate(target: 24);
    final c = await _headless(e);

    expect(c.read(selectedVehicleProvider)?.vin, _stored.vin);
    expect(e.climate.sent, [(_stored.vin, true, 24.0)]);
    expect(e.answers.last, {'on': true, 'pending': true, 'target': 24});
    expect(e.inbox.listening, isTrue);

    // Sonraki istek beklemeden işlenir.
    e.askClimate(on: false, target: 24);
    await pumpEventQueue();
    expect(e.climate.sent, hasLength(2));
  });

  test('telefonda saklı araç yoksa hesaptaki tek araç kullanılır', () async {
    final e = _Env(
      account: VinLists(ownedVins: [_other], friendVins: const []),
    );
    e.askClimate();
    await _headless(e);
    expect(e.climate.sent.single.$1, _other.vin);
  });

  test('bekleyen istek yokken araç seçimi ekrana kalır', () async {
    final e = _Env();
    await e.vault.saveVehicle(_accountId, _stored);
    final c = await _headless(e);
    expect(c.read(selectedVehicleProvider), isNull);
    expect(e.inbox.listening, isFalse);

    // İstek sonradan gelirse araç o zaman seçilir.
    e.askClimate();
    await pumpEventQueue();
    expect(e.climate.sent.single.$1, _stored.vin);
  });

  test('saat uygulaması sonradan kurulursa oturum yeniden yollanır', () async {
    final e = _Env()..transport.contextError = StateError('kurulu değil');
    await e.vault.saveVehicle(_accountId, _stored);
    e.askClimate(); // Araç seçilsin.
    await _headless(e);
    expect(e.transport.contexts, isEmpty);

    e.transport.contextError = null;
    e.inbox.installed!();
    await pumpEventQueue();
    expect(e.transport.contexts.single.type, WatchMessageType.initialContext);
  });

  test('arka plan yenilemesi veriyi yollar, istekleri dinlemez', () async {
    final e = _Env();
    await e.vault.saveVehicle(_accountId, _stored);
    final c = ProviderContainer(overrides: e.overrides);
    addTearDown(c.dispose);
    await c.read(watchSyncProvider).pushOnce();
    expect(e.transport.contexts.single.type, WatchMessageType.initialContext);
    expect(e.transport.contexts.single.vehicleData, isNotNull);
    expect(e.transport.contexts.single.bluetooth, {
      'namePrefix': 'Example Car',
      'service': '00000000-0000-4000-8000-000000000001',
      'command': '00000000-0000-4000-8000-000000000002',
      'status': '00000000-0000-4000-8000-000000000003',
    });

    e.transport.emit(
      const WatchMessage(
        type: WatchMessageType.climate,
        climate: {'on': true, 'target': 22},
      ),
    );
    await pumpEventQueue();
    expect(e.climate.sent, isEmpty);

    // Çıkış yapılmışsa ya da araç yoksa hiçbir şey gitmez.
    for (final other in [_Env(auth: _out), _Env()]) {
      final d = ProviderContainer(overrides: other.overrides);
      addTearDown(d.dispose);
      await d.read(watchSyncProvider).pushOnce();
      expect(other.transport.contexts, isEmpty);
    }
  });

  test('oturum yokken istek alınmaz ve komut gitmez', () async {
    final e = _Env(auth: _out);
    await e.vault.saveVehicle(_accountId, _stored);
    e.askClimate();
    final c = await _headless(e);
    expect(c.read(selectedVehicleProvider), isNull);
    expect(e.climate.sent, isEmpty);
    expect(e.inbox.waiting, hasLength(1));
  });

  testWidgets('ekran çizilmese de istek uygulanır ve sonucu saate döner', (
    t,
  ) async {
    final e = _Env(auth: _out);
    await e.vault.saveVehicle(_accountId, _stored);
    await t.pumpWidget(
      ProviderScope(
        overrides: e.overrides,
        child: const WatchLifecycleHost(child: SizedBox()),
      ),
    );
    // Buradan sonra hiç kare çizilmez (`pump` yok): uygulama arka planda.
    Future<void> elapse(Duration d) => t.binding.delayed(d);

    e.askClimate(target: 23);
    e.auth.emit(_in);
    await elapse(const Duration(milliseconds: 100));
    expect(e.climate.sent, [(_stored.vin, true, 23.0)]);
    expect(e.answers.last, {'on': true, 'pending': true, 'target': 23});

    e.climate.status = const ClimateStatus(
      available: true,
      activate: true,
      temperatureC: 23,
    );
    await elapse(const Duration(seconds: 9));
    expect(e.answers.last, {'on': true, 'target': 23});

    // Kalan zamanlayıcılar kapanır.
    await t.pumpWidget(const SizedBox());
  });

  test('Android: eşli saat yoksa periyodik yenileme buluta gitmez', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      ApiProfileStore.key: ApiProfile.active!.source,
    });

    for (final paired in [false, true]) {
      final e = _Env(
        account: VinLists(ownedVins: [_other], friendVins: const []),
      );
      e.transport.capabilities = WatchCapabilities(
        supported: true,
        paired: paired,
      );
      await refreshWatchInBackground(overrides: e.overrides);
      expect(e.auth.restores, paired ? 1 : 0);
      expect(e.accountReads, paired ? 1 : 0);
      expect(e.transport.contexts, hasLength(paired ? 1 : 0));
    }
  });

  test(
    'API dosyası yoksa ekransız açılış oturumu açmaz, saate yazmaz',
    () async {
      final sample = ApiProfile.active;
      addTearDown(() => ApiProfile.active = sample);
      SharedPreferences.setMockInitialValues({});

      final e = _Env();
      await e.vault.saveVehicle(_accountId, _stored);
      e.askClimate();
      await runWatchWake(overrides: e.overrides);
      await refreshWatchInBackground(overrides: e.overrides);
      expect(ApiProfile.active, isNull);
      expect(e.auth.restores, 0);
      expect(e.climate.sent, isEmpty);
      expect(e.transport.contexts, isEmpty);
    },
  );

  testWidgets('gelen kutusu olmayan telefonda hiçbir şey değişmez', (t) async {
    // Kanal yanıtı gerçek zamanda gelir; sahte saatte beklenirse test takılır.
    await t.runAsync(() async {
      final inbox = WatchInbox();
      expect(await inbox.hasMessages(), isFalse);
      await inbox.setListening(true);
    });
  });
}
