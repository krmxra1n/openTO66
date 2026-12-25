// Akıllı saat ekranı: durumlar, yenileme, bildirim, erişilebilirlik ve taşma.
// Gerçek saat, platform kanalı veya ağ kullanılmaz.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/charging/charging_providers.dart'
    show clockProvider;
import 'package:opento66/src/digitalkey/certificate_dates.dart';
import 'package:opento66/src/offline/offline_vault.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/watch_screen.dart';
import 'package:opento66/src/watch/watch_controller.dart';
import 'package:opento66/src/watch/watch_models.dart';
import 'package:opento66/src/watch/watch_providers.dart';
import 'package:opento66/src/widgets/grouped_list.dart';

import '../watch/support/fake_watch_transport.dart';

const _on = WatchCapabilities(supported: true, paired: true, reachable: true);

class _FakeAuth extends StateNotifier<AuthState> implements AuthController {
  _FakeAuth() : super(const AuthState(status: AuthStatus.authenticated));

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Durumu testin belirlediği denetleyici; çağrıları sayar.
class _FakeController extends WatchController {
  _FakeController([WatchState? initial])
    : super(
        transport: FakeWatchTransport(),
        provisionCertificate: (_) async => null,
        loadSession: () async => null,
        refreshVehicleData: () async {},
        applyClimate: (_) async => const {},
        loadKey: () async => null,
        saveKey: (_) async {},
      ) {
    if (initial != null) state = initial;
  }

  int initializes = 0;
  int refreshes = 0;
  Completer<void>? gate;

  WatchState get current => state;
  void show(WatchState s) => state = s;

  void notify(String text) =>
      state = state.copyWith(notice: text, noticeId: state.noticeId + 1);

  @override
  Future<void> initialize() async => initializes++;

  @override
  Future<void> refreshCapabilities({bool syncContext = true}) async {
    refreshes++;
    await gate?.future;
  }
}

final _now = DateTime.utc(2026, 12, 25, 12);

/// [age] gün önce verilmiş, bir yıllık anahtar.
WatchKeyRecord _key({int age = 24, DateTime? seenAt}) {
  final issued = _now.subtract(Duration(days: age));
  return WatchKeyRecord(
    CertificateDates(
      issuedAt: issued,
      expiresAt: issued.add(const Duration(days: 365)),
    ),
    seenAt: seenAt,
  );
}

WatchState _state({
  WatchCapabilities caps = _on,
  WatchSharePhase phase = WatchSharePhase.awaitingWatchKey,
  bool busy = false,
  WatchKeyRecord? key,
}) => WatchState(
  initialized: true,
  key: key,
  capabilities: caps,
  sharePhase: phase,
  busy: busy,
);

Future<void> _open(
  WidgetTester t,
  _FakeController c, {
  ThemeData? theme,
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        authControllerProvider.overrideWith((ref) => _FakeAuth()),
        watchControllerProvider.overrideWith((ref) => c),
        clockProvider.overrideWithValue(() => _now),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const WatchScreen(),
      ),
    ),
  );
  await t.pump();
  await t.pump();
}

/// Dönen göstergeler yüzünden `pumpAndSettle` kullanılmaz.
Future<void> _run(WidgetTester t, [int ms = 600]) async {
  for (var i = 0; i < ms; i += 50) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  const connection = Key('watch_connection');
  const share = Key('watch_share');
  const refresh = Key('watch_refresh');

  testWidgets('başlatılana kadar yükleniyor; initialize bir kez çağrılır', (
    t,
  ) async {
    final c = _FakeController();
    await _open(t, c);
    expect(find.byKey(const Key('watch_loading')), findsOneWidget);
    expect(find.byKey(connection), findsNothing);
    expect(c.initializes, 1);
    c.show(_state());
    await _run(t);
    expect(find.byKey(const Key('watch_loading')), findsNothing);
    expect(find.text('Saat bağlı'), findsOneWidget);
    expect(c.initializes, 1);
  });

  for (final (name, caps, text) in [
    (
      'desteklenmiyor',
      const WatchCapabilities(),
      'Bu cihaz akıllı saat bağlantısını desteklemiyor.',
    ),
    (
      'eşli değil',
      const WatchCapabilities(supported: true),
      'Eşleşmiş saat yok',
    ),
    (
      'ulaşılamıyor',
      const WatchCapabilities(supported: true, paired: true),
      'Saat uygulamasına şu an ulaşılamıyor',
    ),
  ]) {
    testWidgets('$name: bağlı veya anahtar bekliyor denmez', (t) async {
      await _open(t, _FakeController(_state(caps: caps)));
      expect(find.text(text), findsOneWidget);
      expect(find.text('Saat bağlı'), findsNothing);
      expect(find.byKey(share), findsNothing);
    });
  }

  testWidgets('desteklenmeyen cihazda eski paylaşım durumu gösterilmez', (
    t,
  ) async {
    await _open(
      t,
      _FakeController(
        _state(caps: const WatchCapabilities(), phase: WatchSharePhase.shared),
      ),
    );
    expect(find.byKey(share), findsNothing);
  });

  for (final (phase, busy, text) in [
    (WatchSharePhase.awaitingWatchKey, false, 'Saatten anahtar bekleniyor…'),
    (WatchSharePhase.creatingCertificate, true, 'Sertifika hazırlanıyor…'),
    (WatchSharePhase.sharingCertificate, true, 'Sertifika saate gönderiliyor…'),
    (WatchSharePhase.shared, false, 'Saatle güvenli anahtar paylaşıldı.'),
    (
      WatchSharePhase.failed,
      false,
      'Saat sertifikası paylaşılamadı. Yeniden deneyin.',
    ),
  ]) {
    testWidgets('paylaşım: ${phase.name}', (t) async {
      final c = _FakeController(_state(phase: phase, busy: busy));
      await _open(t, c);
      expect(
        find.descendant(of: find.byKey(share), matching: find.text(text)),
        findsOneWidget,
      );
      final before = c.refreshes;
      await t.tap(find.byKey(refresh));
      await _run(t);
      // Meşgulken düğme kapalıdır.
      expect(c.refreshes - before, busy ? 0 : 1);
    });
  }

  group('saatteki anahtar', () {
    const details = Key('watch_key');
    Finder row(String title, String value) => find.ancestor(
      of: find.text(value),
      matching: find.ancestor(
        of: find.text(title),
        matching: find.byType(ListRow),
      ),
    );

    testWidgets('geçerlilik, yenileme ve son haber görünür; anahtar '
        'bekleniyor denmez', (t) async {
      await _open(
        t,
        _FakeController(
          _state(key: _key(seenAt: _now.subtract(const Duration(minutes: 3)))),
        ),
      );
      expect(row('Geçerli', '341 gün'), findsOneWidget);
      expect(row('Başlangıç', '1 Ara 2026'), findsOneWidget);
      expect(row('Bitiş', '1 Ara 2027'), findsOneWidget);
      expect(row('Yenileme', '2 Mar 2027'), findsOneWidget);
      expect(row('Saatten son haber', '3 dk önce'), findsOneWidget);
      expect(find.byKey(share), findsNothing);
      expect(find.byKey(const Key('watch_info')), findsNothing);
    });

    testWidgets('saate ulaşılamazken de gösterilir', (t) async {
      await _open(
        t,
        _FakeController(
          _state(
            caps: const WatchCapabilities(supported: true, paired: true),
            key: _key(),
          ),
        ),
      );
      expect(find.byKey(details), findsOneWidget);
      expect(find.text('Saatten son haber'), findsNothing);
    });

    testWidgets('yenileme zamanı gelince ne yapılacağı söylenir', (t) async {
      await _open(t, _FakeController(_state(key: _key(age: 100))));
      expect(row('Geçerli', '265 gün'), findsOneWidget);
      expect(row('Yenileme', 'Zamanı geldi'), findsOneWidget);
      expect(
        find.text('Saat uygulamasını telefonun yanında açın'),
        findsOneWidget,
      );
    });

    testWidgets('süresi dolmuşsa geçerli denmez', (t) async {
      await _open(t, _FakeController(_state(key: _key(age: 400))));
      expect(find.text('Süresi dolmuş'), findsOneWidget);
      expect(find.text('Geçerli'), findsNothing);
      expect(find.text('Yenileme'), findsNothing);
    });

    testWidgets('bilinmiyorsa bölüm yoktur, kurulum notu görünür', (t) async {
      await _open(t, _FakeController(_state()));
      expect(find.byKey(details), findsNothing);
      expect(find.byKey(const Key('watch_info')), findsOneWidget);
    });
  });

  testWidgets('Yenile: sürerken bekleme gösterir, ikinci kez çağrılmaz', (
    t,
  ) async {
    final c = _FakeController(_state());
    await _open(t, c);
    final before = c.refreshes;
    c.gate = Completer<void>();
    await t.tap(find.byKey(refresh));
    await t.pump();
    await t.tap(find.byKey(refresh));
    await t.pump();
    expect(c.refreshes - before, 1);
    c.gate!.complete();
    c.gate = null;
    await _run(t);
    await t.tap(find.byKey(refresh));
    await _run(t);
    expect(c.refreshes - before, 2);
  });

  testWidgets('ön plana dönünce durum yeniden okunur', (t) async {
    final c = _FakeController(_state());
    await _open(t, c);
    final before = c.refreshes;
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
    await _run(t);
    expect(c.refreshes - before, 1);
  });

  testWidgets('bildirim: yeni mesaj bir kez; eski mesaj açılışta gösterilmez', (
    t,
  ) async {
    final c = _FakeController(
      _state().copyWith(notice: 'eski mesaj', noticeId: 4),
    );
    await _open(t, c);
    await _run(t);
    expect(find.text('eski mesaj'), findsNothing);

    c.notify('birinci');
    c.notify('ikinci');
    await _run(t);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('ikinci'), findsOneWidget);

    // Aynı noticeId ile başka alan değişirse mesaj yinelenmez.
    ScaffoldMessenger.of(t.element(find.byType(WatchScreen)))
        .removeCurrentSnackBar();
    await _run(t);
    c.show(c.current.copyWith(sharePhase: WatchSharePhase.shared));
    await _run(t);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('ekran okuyucu durumu tek parça okur', (t) async {
    final handle = t.ensureSemantics();
    await _open(t, _FakeController(_state()));
    await _run(t); // Kartların belirmesi biter.
    final label = t
        .getSemantics(find.text('Saat bağlı'))
        .getSemanticsData()
        .label;
    expect(label, contains('Saat bağlı'));
    expect(label, contains('Telefonunuz saatinize ulaşabiliyor.'));
    await expectLater(t, meetsGuideline(androidTapTargetGuideline));
    await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  for (final (name, theme) in [
    ('açık', AppTheme.light()),
    ('koyu', AppTheme.dark()),
  ]) {
    testWidgets('$name tema: küçük ekran ve büyük yazıda taşma yok', (t) async {
      for (final phase in WatchSharePhase.values) {
        await _open(
          t,
          _FakeController(_state(phase: phase)),
          theme: theme,
          size: const Size(320, 480),
          textScale: 2,
        );
        await _run(t, 100);
        expect(t.takeException(), isNull, reason: phase.name);
        await t.pumpWidget(const SizedBox());
      }
    });
  }
}
