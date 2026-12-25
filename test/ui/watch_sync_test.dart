// Saat oturumunun giriş, araç değişimi, ön plan ve çıkışa bağlanması.
// Sağlayıcı bağlantısı gerçektir; yalnızca taşıma, oturum ve veri sahtedir.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/cloud/climate_service.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/climate_control.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/ui/watch_sync.dart';
import 'package:opento66/src/watch/watch_models.dart';
import 'package:opento66/src/watch/watch_providers.dart';

import '../watch/support/fake_watch_transport.dart';

const _in = AuthState(status: AuthStatus.authenticated);
const _out = AuthState(status: AuthStatus.unauthenticated);

class _FakeAuth extends StateNotifier<AuthState> implements AuthController {
  _FakeAuth(super.state);

  void emit(AuthState s) => state = s;

  @override
  Future<String?> validAccessToken() async =>
      state.isAuthenticated ? 'sentetik' : null;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeClimate implements ClimateService {
  final sent = <(String, bool, double)>[];
  Object? error;
  ClimateStatus status = const ClimateStatus(
    available: true,
    activate: false,
    temperatureC: 21,
  );

  @override
  Future<ClimateStatus> fetchStatus(String vin) async => status;

  @override
  Future<void> sendCommand(String vin, bool activate, double tempC) async {
    sent.add((vin, activate, tempC));
    if (error != null) throw error!;
  }
}

final _a = VinEntry(vin: 'TESTVIN0000000001');
final _b = VinEntry(vin: 'TESTVIN0000000002');

class _Env {
  _Env({AuthState auth = _in, this.vehicle}) : auth = _FakeAuth(auth);

  final _FakeAuth auth;
  final VinEntry? vehicle;
  final transport = FakeWatchTransport();
  final climate = _FakeClimate();

  /// Doluysa araç özeti bu tamamlanana kadar bekler.
  Completer<void>? summaryGate;
  late ProviderContainer container;

  Future<void> start(WidgetTester t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith((ref) {
            return auth;
          }),
          tokenStoreProvider.overrideWithValue(
            InMemoryTokenStore(const TokenSet(accessToken: 'sentetik')),
          ),
          accountIdProvider.overrideWithValue('sentetik-kimlik'),
          selectedVehicleProvider.overrideWith((ref) => vehicle),
          vehicleSummaryProvider.overrideWith((ref) async {
            await summaryGate?.future;
            return const VehicleSummary(vehicleKey: 'k', name: 'Test');
          }),
          climateServiceProvider.overrideWithValue(climate),
          watchTransportProvider.overrideWithValue(transport),
        ],
        child: const WatchLifecycleHost(child: SizedBox()),
      ),
    );
    container = ProviderScope.containerOf(t.element(find.byType(SizedBox)));
    await settle(t);
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 10));
    }
  }

  void select(VinEntry? e) =>
      container.read(selectedVehicleProvider.notifier).state = e;

  /// Çıkışta araç seçimi de kapanır. Uygulamada yönlendirici oturumu daha
  /// erken dinlediği için seçim, saat bağlantısından ÖNCE kapanır.
  void logout({bool vehicleFirst = true}) {
    if (vehicleFirst) select(null);
    auth.emit(_out);
    if (!vehicleFirst) select(null);
  }

  /// Saatten gelen klima isteği.
  Future<void> askClimate(WidgetTester t, Object? climate) async {
    transport.emit(
      WatchMessage(type: WatchMessageType.climate, climate: climate),
    );
    await settle(t);
  }

  Iterable<WatchMessage> answers(WatchMessageType type) =>
      transport.sent.where((m) => m.type == type);

  List<Object?> get climateAnswers => [
    for (final m in answers(WatchMessageType.climate)) m.climate,
  ];

  Object? inContext(String key) =>
      (transport.contexts.last.vehicleData! as Map)[key];

  List<WatchMessageType> get types => [
    for (final m in transport.contexts) m.type,
  ];
}

Future<void> _resume(WidgetTester t) async {
  for (final s in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    t.binding.handleAppLifecycleStateChanged(s);
  }
}

void main() {
  const context = WatchMessageType.initialContext;
  const bye = WatchMessageType.signOutContext;

  testWidgets('oturum yokken saate hiçbir şey sorulmaz ve gönderilmez', (
    t,
  ) async {
    final e = _Env(auth: const AuthState());
    await e.start(t);
    e.auth.emit(_out);
    await e.settle(t);
    await _resume(t);
    await e.settle(t);
    expect(e.transport.capabilityReads, 0);
    expect(e.transport.contexts, isEmpty);
    expect(e.transport.sent, isEmpty);
  });

  testWidgets('giriş yapılınca kendiliğinden başlar', (t) async {
    final e = _Env(auth: _out, vehicle: _a);
    await e.start(t);
    expect(e.types, isEmpty);
    e.auth.emit(_in);
    await e.settle(t);
    expect(e.types, [context]);
    expect(e.container.read(watchStateProvider).initialized, isTrue);
  });

  testWidgets('token yenilenmesi yeniden başlatmaz', (t) async {
    final e = _Env(vehicle: _a);
    await e.start(t);
    e.auth.emit(
      const AuthState(status: AuthStatus.authenticated, accessToken: 'yeni'),
    );
    await e.settle(t);
    expect(e.types, [context]);
  });

  testWidgets('araç değişince yeni denetleyici de başlatılır', (t) async {
    final e = _Env(vehicle: _a);
    await e.start(t);
    e.select(_b);
    await e.settle(t);
    expect(e.types, [context, context]);
    expect(e.container.read(watchStateProvider).initialized, isTrue);
    // Yeni denetleyici saat mesajlarını dinliyor (oturum isteğine yanıt).
    e.transport.emit(const WatchMessage(type: WatchMessageType.jwt));
    await e.settle(t);
    expect(e.answers(WatchMessageType.jwt), hasLength(1));
  });

  testWidgets('ön plana dönünce tazelenir; ekranla birlikte tek çağrı olur', (
    t,
  ) async {
    final e = _Env(vehicle: _a);
    await e.start(t);
    final reads = e.transport.capabilityReads;
    await _resume(t);
    final sync = e.container.read(watchSyncProvider);
    unawaited(sync.refresh());
    unawaited(sync.refresh());
    await e.settle(t);
    expect(e.transport.capabilityReads, reads + 1);
    expect(e.types, [context, context]);
  });

  for (final vehicleFirst in [true, false]) {
    testWidgets('çıkış saate bildirilir (araç önce kapandı: $vehicleFirst)', (
      t,
    ) async {
      final e = _Env(vehicle: _a);
      await e.start(t);
      e.logout(vehicleFirst: vehicleFirst);
      await e.settle(t);
      expect(e.types.last, bye);
      expect(e.types.where((x) => x == bye), hasLength(1));
      final last = e.transport.contexts.last;
      expect(
        (last.jwtData, last.accountId, last.vehicleData),
        (null, null, null),
      );

      final count = e.types.length;
      await _resume(t);
      await e.settle(t);
      expect(e.types, hasLength(count));
    });
  }

  testWidgets('araç seçilmeden çıkış da bildirilir', (t) async {
    final e = _Env();
    await e.start(t);
    e.auth.emit(_out);
    await e.settle(t);
    expect(e.types.last, bye);
  });

  testWidgets('araç verisi beklenirken çıkış: eski oturum sonradan gitmez', (
    t,
  ) async {
    for (final clearsVehicle in [true, false]) {
      final e = _Env(vehicle: _a)..summaryGate = Completer<void>();
      await e.start(t);
      expect(e.types, isEmpty);
      if (clearsVehicle) {
        e.logout();
      } else {
        e.auth.emit(_out);
      }
      await e.settle(t);
      e.summaryGate!.complete();
      await e.settle(t);
      expect(e.types, [bye], reason: 'araç kapandı: $clearsVehicle');
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('yeniden girişte saat yeniden bağlanır', (t) async {
    final e = _Env(vehicle: _a);
    await e.start(t);
    e.logout();
    await e.settle(t);
    e.auth.emit(_in);
    e.select(_a);
    await e.settle(t);
    expect(e.types.last, context);
    e.transport.emit(const WatchMessage(type: WatchMessageType.jwt));
    await e.settle(t);
    expect(e.answers(WatchMessageType.jwt), hasLength(1));
  });

  testWidgets('biten paylaşım, ekran yeniden açılınca sıfırlanmaz', (t) async {
    final e = _Env(vehicle: _a);
    await e.start(t);
    WatchSharePhase phase() => e.container.read(watchStateProvider).sharePhase;
    // Geçersiz anahtar: aşama "failed" olur ve korunmalıdır.
    e.transport.emit(
      const WatchMessage(
        type: WatchMessageType.watchPublishPubKey,
        pubKey: 'bozuk',
      ),
    );
    await e.settle(t);
    expect(phase(), WatchSharePhase.failed);
    await e.container.read(watchSyncProvider).start();
    await e.settle(t);
    expect(phase(), WatchSharePhase.failed);
  });

  testWidgets('saat hatası girişi ve çıkışı etkilemez', (t) async {
    final e = _Env(vehicle: _a);
    e.transport
      ..capabilitiesError = StateError('x')
      ..contextError = StateError('x');
    await e.start(t);
    e.logout();
    await e.settle(t);
    expect(t.takeException(), isNull);
    expect(e.transport.contexts, isEmpty);
  });

  testWidgets('saatteki klima isteği bir kez gider, durum saate döner', (
    t,
  ) async {
    final e = _Env(vehicle: _a);
    await e.start(t);
    e.container.invalidate(climateStatusProvider);
    await e.settle(t);
    expect(e.climateAnswers.last, {'on': false, 'target': 21});

    e.transport.sent.clear();
    await e.askClimate(t, {'on': true, 'target': 24});
    expect(e.climate.sent, [(_a.vin, true, 24.0)]);
    expect(e.climateAnswers.toSet().length, greaterThan(0));
    expect(e.climateAnswers.last, {'on': true, 'pending': true, 'target': 24});

    // Araç isteği uygulayınca açık olan saat kendiliğinden güncellenir.
    e.climate.status = const ClimateStatus(
      available: true,
      activate: true,
      temperatureC: 24,
    );
    e.container.invalidate(climateStatusProvider);
    await e.settle(t);
    expect(e.climateAnswers.last, {'on': true, 'target': 24});
    expect(e.climate.sent, hasLength(1), reason: 'Komut tekrarlanmaz');

    // Yeni bağlam da klima durumunu taşır.
    e.transport.emit(
      const WatchMessage(type: WatchMessageType.refreshDeviceInfo),
    );
    await e.settle(t);
    expect(e.inContext('climate'), {'on': true, 'target': 24});
  });

  testWidgets('klima gönderilemezse saat bunu öğrenir', (t) async {
    final e = _Env(vehicle: _a);
    await e.start(t);
    e.climate.error = StateError('ağ yok');
    await e.askClimate(t, {'on': true, 'target': 24});
    expect(e.climate.sent, hasLength(1));
    final answer = e.climateAnswers.last! as Map;
    expect(answer['failed'], isTrue);
    expect(answer['on'], isNot(isTrue));
    expect(answer.containsKey('pending'), isFalse);
  });

  testWidgets('bozuk klima isteği komuta çevrilmez, sıcaklık sınırlanır', (
    t,
  ) async {
    final e = _Env(vehicle: _a);
    await e.start(t);
    for (final bad in <Object?>[
      null,
      'aç',
      {'on': true},
      {'target': 22},
      {'on': 'true', 'target': 22},
      {'on': true, 'target': double.nan},
    ]) {
      await e.askClimate(t, bad);
    }
    expect(e.climate.sent, isEmpty);
    await e.askClimate(t, {'on': true, 'target': 99});
    expect(e.climate.sent.single.$3, 30);
  });

  testWidgets('araç görünümü saate gider ve renk değişince yenilenir', (
    t,
  ) async {
    final e = _Env(vehicle: _a);
    await e.start(t);
    expect(e.inContext('look'), 'suv_gri');
    final before = e.transport.contexts.length;
    await e.container.read(carColorChoiceProvider.notifier).select('lacivert');
    await e.settle(t);
    expect(e.transport.contexts.length, before + 1);
    expect(e.inContext('look'), 'suv_lacivert');
  });

  testWidgets('telefonda değişen klima açık saate yansır', (t) async {
    final e = _Env(vehicle: _a);
    await e.start(t);
    e.transport.sent.clear();
    await e.container.read(climateControlProvider.notifier).toggle();
    await e.settle(t);
    expect(e.climateAnswers, [
      {'on': true, 'pending': true, 'target': 21},
    ]);
  });
}
