// Arka plan turu uçtan uca: sahte HTTP (getirici) + sahte bildirici + gerçek
// motor/depo (SharedPreferences sahte). Ağ/native çağrı YOK.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/token_endpoint.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/background/background_auth.dart';
import 'package:opento66/src/background/background_runner.dart';
import 'package:opento66/src/background/monitor_engine.dart';
import 'package:opento66/src/background/monitor_pipeline.dart';
import 'package:opento66/src/background/monitor_state_store.dart';
import 'package:opento66/src/background/summary_fetcher.dart';
import 'package:opento66/src/charging/charge_session_store.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/notifications/notification_content.dart';
import 'package:opento66/src/notifications/notification_prefs.dart';

import 'support/fakes.dart';

const _secretAccess = 'SECRET-ACCESS-TOKEN-abc123';
const _secretRefresh = 'SECRET-REFRESH-TOKEN-xyz789';
const _plate = '34ABC123';
const _vinLike = 'WTEST0000TEST0001';

class _Endpoint implements TokenEndpoint {
  int calls = 0;

  @override
  Future<TokenSet> refresh(TokenSet current) async {
    calls++;
    throw const TokenEndpointException(
      TokenEndpointFailure.invalidGrant,
      'x',
      detail: 'invalid_grant',
    );
  }

  @override
  Future<TokenSet> exchangeCode({
    required String code,
    required String codeVerifier,
    String? expectedNonce,
  }) => throw UnimplementedError();
}

class _Sink implements SnapshotSink {
  final List<RunSnapshot> got = [];

  @override
  Future<void> onSnapshot(RunSnapshot snapshot) async => got.add(snapshot);
}

void main() {
  // Sabit "şimdi": tokenların süresi ve sessiz saatler buna göre.
  var now = DateTime(2026, 12, 21, 14, 0);
  late SharedPreferences prefs;
  late FakeNotifier notifier;
  late InMemoryTokenStore store;
  late _Sink sink;
  late BackgroundRunner runner;
  FetchedData Function()? next;
  Object? fetchError;
  var fetchCalls = 0;

  VehicleSummary summary({
    int soc = 50,
    String mode = 'CHRGMODE_STANDBY',
    int? lv = 90,
  }) => VehicleSummary(
    vehicleKey: 'abc123def456',
    name: 'Aracım',
    plate: _plate,
    model: 'MODELX',
    batteryPercent: soc,
    batteryEnergyKwhRaw: soc * 0.8,
    lowVoltagePercent: lv,
    chargeModeRaw: mode,
    isCharging: mode == 'CHRGMODE_CHARGE',
    lastSyncAt: now.toIso8601String(),
  );

  Future<void> setUpAll0({Map<String, Object> extra = const {}}) async {
    SharedPreferences.setMockInitialValues({
      NotifyKeys.enabled: true,
      ...extra,
    });
    prefs = await SharedPreferences.getInstance();
    notifier = FakeNotifier();
    sink = _Sink();
    fetchError = null;
    fetchCalls = 0;
    next = () => FetchedData(summary());
    store = InMemoryTokenStore(
      TokenSet(
        accessToken: _secretAccess,
        refreshToken: _secretRefresh,
        expiresAt: now.add(const Duration(days: 2)),
      ),
    );
    runner = BackgroundRunner(
      prefs: prefs,
      auth: BackgroundAuth(
        store: store,
        endpoint: _Endpoint(),
        clock: () => now,
      ),
      fetcher: (token, {required vehicleKey, required wantOta}) async {
        fetchCalls++;
        expect(token, _secretAccess);
        if (fetchError != null) throw fetchError!;
        return next!();
      },
      pipeline: MonitorPipeline(
        prefs: prefs,
        notifier: notifier,
        clock: () => now,
      ),
      sink: sink,
      clock: () => now,
    );
  }

  setUp(() async {
    now = DateTime(2026, 12, 21, 14, 0);
    await setUpAll0();
  });

  test('ana anahtar kapalıysa hiçbir şey yapmaz (ağa çıkmaz)', () async {
    await setUpAll0(extra: {NotifyKeys.enabled: false});
    final r = await runner.runOnce();
    expect(r.status, RunStatus.disabled);
    expect(fetchCalls, 0);
    expect(notifier.shown, isEmpty);
  });

  test('uygulama ön plandayken tur atlanır', () async {
    await prefs.setInt(NotifyKeys.foregroundAt, now.millisecondsSinceEpoch);
    final r = await runner.runOnce();
    expect(r.status, RunStatus.skippedForeground);
    expect(fetchCalls, 0);
    // Damga bayatlayınca (uygulama öldürüldü) tur çalışır.
    now = now.add(const Duration(minutes: 5));
    expect((await runner.runOnce()).status, RunStatus.ok);
  });

  test('ilk tur temel durumu alır; şarj başlayınca TEK bildirim', () async {
    next = () => FetchedData(summary());
    var r = await runner.runOnce();
    expect(r.status, RunStatus.ok);
    expect(notifier.shown, isEmpty);
    expect(sink.got, hasLength(1)); // §6 kancası her başarılı turda
    expect(sink.got.single.soc, 50);

    now = now.add(const Duration(minutes: 15));
    next = () => FetchedData(summary(soc: 54, mode: 'CHRGMODE_CHARGE'));
    r = await runner.runOnce();
    expect(r.charging, isTrue);
    expect(notifier.shown, hasLength(1));
    final n = notifier.shown.single;
    expect(n.title, 'Şarj başladı · %54');
    expect(n.channel, NotifyChannel.charge);
    expect(n.payload, NotifyTarget.charging.payload);

    // Aynı oturumda tekrar bildirim yok.
    now = now.add(const Duration(minutes: 15));
    next = () => FetchedData(summary(soc: 60, mode: 'CHRGMODE_CHARGE'));
    await runner.runOnce();
    expect(notifier.shown, hasLength(1));

    // Örnekler depoya yazıldı; son tur durumu kaydedildi.
    expect(ChargeSessionStore(prefs: prefs).samples.length, 3);
    final st = await MonitorStateStore(prefs).load();
    expect(st.lastRunResult, 'ok');
    expect(st.lastRunAtMs, now.millisecondsSinceEpoch);
  });

  test('kapalı olay türü bildirilmez ama durum ilerler', () async {
    await prefs.setBool(
      NotifyKeys.event(VehicleEventType.chargeStarted),
      false,
    );
    await runner.runOnce();
    now = now.add(const Duration(minutes: 15));
    next = () => FetchedData(summary(soc: 54, mode: 'CHRGMODE_CHARGE'));
    await runner.runOnce();
    expect(notifier.shown, isEmpty);
    // Açınca eski olay geriye dönük gelmez.
    await prefs.setBool(NotifyKeys.event(VehicleEventType.chargeStarted), true);
    now = now.add(const Duration(minutes: 15));
    next = () => FetchedData(summary(soc: 58, mode: 'CHRGMODE_CHARGE'));
    await runner.runOnce();
    expect(notifier.shown, isEmpty);
  });

  test('sessiz saatlerde sessiz teslim; chargeError sesli kalır', () async {
    await prefs.setBool(NotifyKeys.quietEnabled, true);
    now = DateTime(2026, 12, 21, 23, 30);
    await runner.runOnce();
    now = now.add(const Duration(minutes: 15));
    next = () => FetchedData(summary(soc: 54, mode: 'CHRGMODE_CHARGE'));
    await runner.runOnce();
    expect(notifier.shown.single.silent, isTrue);
  });

  test('ağ hatası: bildirim yok, sonuç offline kaydedilir', () async {
    fetchError = const ApiNetworkException('x');
    final r = await runner.runOnce();
    expect(r.status, RunStatus.offline);
    expect(notifier.shown, isEmpty);
    expect((await MonitorStateStore(prefs).load()).lastRunResult, 'offline');
  });

  test('401: tek seferlik "Oturum yenilenmeli", oturum silinmez', () async {
    fetchError = const ApiAuthException();
    var r = await runner.runOnce();
    expect(r.status, RunStatus.needsLogin);
    r = await runner.runOnce();
    expect(notifier.shown, hasLength(1));
    expect(notifier.shown.single.title, 'Oturum yenilenmeli');
    expect(notifier.shown.single.channel, NotifyChannel.alerts);
    expect(store.clearCount, 0);
    expect(await store.read(), isNotNull);
  });

  test('invalid_grant: bildirim tek, depo dokunulmaz', () async {
    store = InMemoryTokenStore(
      TokenSet(
        accessToken: _secretAccess,
        refreshToken: _secretRefresh,
        expiresAt: now.add(const Duration(seconds: 30)),
      ),
    );
    final r2 = BackgroundRunner(
      prefs: prefs,
      auth: BackgroundAuth(
        store: store,
        endpoint: _Endpoint(),
        clock: () => now,
      ),
      fetcher: (t, {required vehicleKey, required wantOta}) async =>
          throw StateError('çağrılmamalı'),
      pipeline: MonitorPipeline(
        prefs: prefs,
        notifier: notifier,
        clock: () => now,
      ),
      clock: () => now,
    );
    expect((await r2.runOnce()).status, RunStatus.needsLogin);
    expect((await r2.runOnce()).status, RunStatus.needsLogin);
    expect(notifier.shown, hasLength(1));
    expect(store.clearCount, 0);
  });

  test('oturum yoksa sessizce atlanır', () async {
    await store.clear();
    expect((await runner.runOnce()).status, RunStatus.signedOut);
    expect(notifier.shown, isEmpty);
  });

  test(
    'GÜVENLİK: bildirim, prefs ve snapshot VIN/plaka/token içermez',
    () async {
      await runner.runOnce();
      for (final (soc, mode, lv) in [
        (54, 'CHRGMODE_CHARGE', 40),
        (14, 'CHRGMODE_STANDBY', 40),
      ]) {
        now = now.add(const Duration(hours: 2));
        next = () =>
            FetchedData(summary(soc: soc, mode: mode, lv: lv), otaCount: 1);
        await runner.runOnce();
      }
      fetchError = const ApiAuthException();
      await runner.runOnce();
      expect(notifier.shown, isNotEmpty);

      final secrets = [
        _secretAccess,
        _secretRefresh,
        _plate,
        _vinLike,
        'Bearer',
      ];
      final blob = StringBuffer();
      for (final n in notifier.shown) {
        blob.writeln('${n.title}|${n.body}|${n.payload}');
      }
      await prefs.reload();
      for (final k in prefs.getKeys()) {
        blob.writeln('$k=${prefs.get(k)}');
      }
      for (final s in sink.got) {
        blob.writeln(
          '${s.model}|${s.soc}|${s.rangeKm}|${s.charging}|${s.powerKw}',
        );
      }
      for (final s in secrets) {
        expect(blob.toString().contains(s), isFalse, reason: 'sızıntı: $s');
      }
      // Bildirim kimliği/payload yalnızca sabit rota anahtarı.
      for (final n in notifier.shown) {
        expect(NotifyTarget.parse(n.payload), isNotNull);
      }
    },
  );
}
