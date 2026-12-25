// Tek dokunuşla bağlantı ve kurulum akışı kuralları. Ağ/BLE/native YOK; bütün
// değerler sentetiktir.

import 'dart:convert';

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/core/api_profile.dart';
import 'package:opento66/src/ble/ble.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/digitalkey/app_certificate_loader.dart';
import 'package:opento66/src/offline/offline_vault.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/car_pose.dart';
import 'package:opento66/src/ui/digital_key_screen.dart';
import 'package:opento66/src/ui/key_setup.dart';
import 'package:opento66/src/ui/smart_access_screen.dart';
import 'package:opento66/src/ui/vehicle_link.dart';
import 'package:opento66/src/widgets/car_stage.dart';
import 'package:opento66/src/widgets/primary_button.dart';

import 'support/link_fakes.dart';

void _screen(WidgetTester tester) {
  tester.view.physicalSize = const Size(430, 1700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget _app(LinkEnv env, Widget home) => ProviderScope(
  overrides: env.overrides,
  child: MaterialApp(theme: AppTheme.light(), home: home),
);

final _forbidden = RegExp(
  'deneysel|doğrulanmad|riskli|blocker|engelleyici|provision|accountid|public key|'
  r'\bACK\b|CarStatus|ham değer|MTU',
  caseSensitive: false,
);

void _expectCleanUi(WidgetTester tester) {
  final text = tester
      .widgetList<RichText>(find.byType(RichText))
      .map((r) => r.text.toPlainText())
      .join('\n');
  expect(_forbidden.firstMatch(text)?.group(0), isNull);
  expect(find.byType(CupertinoSwitch), findsNothing);
  expect(find.byType(CupertinoCheckbox), findsNothing);
}

void main() {
  test('eşleştirme kodu şasi numarasının son 6 hanesidir', () {
    expect(pairingCodeOf(kLinkVin), kLinkCode);
    expect(pairingCodeOf(' xxx00000000abc123 '), 'ABC123');
    expect(pairingCodeOf('123'), isNull);
    expect(pairingCodeOf(null), isNull);
  });

  group('bağlantı', () {
    test('API dosyasında Bluetooth yoksa ne yapılacağı söylenir', () async {
      final before = ApiProfile.active!;
      addTearDown(() => ApiProfile.active = before);
      final j = jsonDecode(before.source) as Map<String, dynamic>;
      ApiProfile.active = ApiProfile.parse(jsonEncode(j..remove('bluetooth')));
      final env = LinkEnv();
      final c = env.container();
      expect(await c.read(vehicleLinkProvider.notifier).connect(), isFalse);
      expect(
        c.read(vehicleLinkProvider).error,
        ApiFeatureMissingException.message,
      );
      expect(env.controller.connects, 0);
    });

    test('eşleşme tamamlanmadan bağlantıya GEÇİLMEZ', () async {
      final env = LinkEnv();
      final c = env.container();
      final phases = <VehicleLinkPhase>[];
      c.listen(vehicleLinkProvider, (_, s) => phases.add(s.phase));

      final result = c.read(vehicleLinkProvider.notifier).connect();
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(c.read(vehicleLinkProvider).phase, VehicleLinkPhase.pairing);
      expect(env.controller.connects, 0);

      env.bonded = true; // Kod telefondaki pencereye girildi.
      expect(await result, isTrue);
      expect(env.controller.connects, 1);
      expect(env.transport.writes, isEmpty); // Eşleştirme veri yazmaz.
      expect(phases, [
        VehicleLinkPhase.searching,
        VehicleLinkPhase.pairing,
        VehicleLinkPhase.connecting,
        VehicleLinkPhase.connected,
      ]);
    });

    test('kod girilmezse anlaşılır hata; yeniden deneme çalışır', () async {
      final env = LinkEnv();
      final c = env.container();
      final link = c.read(vehicleLinkProvider.notifier);
      expect(await link.connect(), isFalse);
      expect(env.controller.connects, 0);
      expect(c.read(vehicleLinkProvider).error, contains('6 haneli kodu'));

      env.bonded = true;
      expect(await link.connect(), isTrue);
    });

    test(
      'platform eşleşmeyi bildirmiyorsa (iOS) kod adımı yine gösterilir',
      () async {
        final env = LinkEnv()..bonded = null;
        final c = env.container();
        final phases = <VehicleLinkPhase>[];
        c.listen(vehicleLinkProvider, (_, s) => phases.add(s.phase));
        expect(await c.read(vehicleLinkProvider.notifier).connect(), isTrue);
        expect(phases, contains(VehicleLinkPhase.pairing));
      },
    );

    group('eşleşmeyi bildirmeyen telefon (iPhone)', () {
      late LinkEnv env;
      late ProviderContainer c;
      late VehicleLinkController link;
      late List<VehicleLinkPhase> phases;

      Future<void> known({String id = 'fake-device', String? name}) =>
          env.vault.savePairedCar(
            kLinkAccountId,
            kLinkVin,
            PairedCar(deviceId: id, name: name ?? 'Example Car TEST'),
          );
      VehicleLinkState state() => c.read(vehicleLinkProvider);
      Future<void> wait(int ms) =>
          Future<void>.delayed(Duration(milliseconds: ms));

      setUp(() {
        env = LinkEnv()..bonded = null;
        c = env.container();
        link = c.read(vehicleLinkProvider.notifier);
        phases = [];
        c.listen(vehicleLinkProvider, (_, s) => phases.add(s.phase));
      });

      test('ilk bağlantıda kod gösterilir; sonrakilerde gösterilmez ve araca '
          'taramadan bağlanılır', () async {
        expect(await link.connect(), isTrue);
        expect(phases, contains(VehicleLinkPhase.pairing));
        expect(env.transport.scanCalls, 1);
        await link.disconnect();

        phases.clear();
        expect(await link.connect(), isTrue);
        expect(phases, isNot(contains(VehicleLinkPhase.pairing)));
        expect(env.transport.scanCalls, 1);
        expect(env.controller.deviceIds, ['fake-device', 'fake-device']);
      });

      test(
        'bilinen kimlikle ulaşılamazsa taranır, yeni kimlik saklanır',
        () async {
          await known(id: 'eski-kimlik');
          env.controller.knownOutOfRange = true;
          expect(await link.connect(), isTrue);
          expect(env.transport.scanCalls, 1);
          expect(env.controller.deviceIds, ['eski-kimlik', 'fake-device']);
          expect(phases, isNot(contains(VehicleLinkPhase.pairing)));
          await wait(5); // Kayıt beklenmeden yazılır.
          final car = await env.vault.readPairedCar(kLinkAccountId, kLinkVin);
          expect(car?.deviceId, 'fake-device');
        },
      );

      test('kurulumda kod her durumda gösterilir', () async {
        await known();
        expect(await link.connect(setup: true), isTrue);
        expect(phases, contains(VehicleLinkPhase.pairing));
      });

      test('başka aracın eşleşmesi bu araca sayılmaz', () async {
        await env.vault.savePairedCar(
          kLinkAccountId,
          'XXXSENTETIK999999',
          const PairedCar(deviceId: 'baska'),
        );
        expect(await link.connect(), isTrue);
        expect(phases, contains(VehicleLinkPhase.pairing));
      });

      test(
        'eşleşme silinmişse telefonun penceresi açılınca kod hemen gelir',
        () async {
          await known();
          final gate = env.controller.connectGate = Completer<void>();
          final result = link.connect();
          await wait(5);
          link.onAppInactive(); // Araca ulaşılmadan: ilgisiz bir pencere.
          expect(state().phase, VehicleLinkPhase.searching);
          env.controller.emit(SmartAccessState.handshaking);
          await wait(1);
          expect(state().phase, VehicleLinkPhase.connecting);
          link.onAppInactive();
          expect(state().phase, VehicleLinkPhase.pairing);
          gate.complete();
          expect(await result, isTrue);
        },
      );

      test(
        'bağlantı araca ulaştıktan sonra takılırsa kod yine açılır',
        () async {
          await known();
          final gate = env.controller.connectGate = Completer<void>();
          final result = link.connect();
          await wait(5);
          env.controller.emit(SmartAccessState.handshaking);
          await wait(90);
          expect(state().phase, VehicleLinkPhase.pairing);
          gate.complete();
          expect(await result, isTrue);
        },
      );

      test('vazgeçilen denemede kod sonradan açılmaz', () async {
        await known();
        final gate = env.controller.connectGate = Completer<void>();
        final result = link.connect();
        await wait(5);
        env.controller.emit(SmartAccessState.handshaking);
        final cancel = link.disconnect();
        await wait(90);
        expect(phases, isNot(contains(VehicleLinkPhase.pairing)));
        gate.complete();
        await cancel;
        expect(await result, isFalse);
      });

      test('son bağlantının süresi ulaşma ve doğrulama diye ayrılır', () async {
        await known();
        final gate = env.controller.connectGate = Completer<void>();
        final result = link.connect();
        await wait(20);
        env.controller.emit(SmartAccessState.discovering);
        await wait(20);
        gate.complete();
        await result;
        final time = c.read(lastLinkTimeProvider)!;
        expect(time.reach.inMilliseconds, greaterThanOrEqualTo(15));
        expect(time.verify.inMilliseconds, greaterThanOrEqualTo(15));
      });

      group('kendiliğinden bağlanma', () {
        test('daha önce bağlanılmamışsa denenmez', () async {
          await link.connectQuietly();
          expect(env.controller.connects, 0);
          expect(env.transport.scanCalls, 0);
        });

        test('adı bilinmeyen araca bağlanmaz; ilk dokunuş kodsuz bağlanır ve '
            'adı saklar', () async {
          await env.vault.savePairedCar(
            kLinkAccountId,
            kLinkVin,
            const PairedCar(),
          );
          await link.connectQuietly();
          expect(env.controller.connects, 0);
          expect(await link.connect(), isTrue);
          expect(phases, isNot(contains(VehicleLinkPhase.pairing)));
          await wait(5);
          final car = await env.vault.readPairedCar(kLinkAccountId, kLinkVin);
          expect(car?.name, isNotNull);
        });

        test('bağlanır, komut göndermez', () async {
          await known();
          await link.connectQuietly();
          expect(state().connected, isTrue);
          expect(env.controller.commands, isEmpty);
          expect(phases, [VehicleLinkPhase.connected]);
        });

        test(
          'araç yakında değilse ekranda iz bırakmaz, yeniden denenir',
          () async {
            await known();
            env.controller.connectError = const BleTransportException('Test');
            await link.connectQuietly();
            expect(state().phase, VehicleLinkPhase.idle);
            expect(state().error, isNull);
            expect(phases.toSet().difference({VehicleLinkPhase.idle}), isEmpty);
            env.controller.connectError = null;
            await link.connectQuietly();
            expect(state().connected, isTrue);
          },
        );

        test('yakındaki başka araca bağlanmaz', () async {
          await known(id: 'benim', name: 'Example Car BENIM');
          env.controller.knownOutOfRange = true;
          await link.connectQuietly();
          expect(env.controller.deviceIds, ['benim']);
          expect(state().connected, isFalse);
        });

        test('yeniden denemenin işe yaramayacağı hatada durur; uygulama '
            'yeniden açılınca sürer', () async {
          await known();
          env.controller.connectError = const HandshakeException('Test');
          await link.connectQuietly();
          final tries = env.controller.connects;
          await link.connectQuietly();
          expect(env.controller.connects, tries);
          expect(state().error, isNull);
          link.allowQuiet();
          await link.connectQuietly();
          expect(env.controller.connects, greaterThan(tries));
        });

        test('araç eşleşmeyi silmişse taranmaz, denemeler durur ve ne '
            'yapılacağı söylenir', () async {
          await known();
          env.controller.connectError = const BlePairingLostException();
          await link.connectQuietly();
          expect(env.controller.connects, 1);
          expect(env.transport.scanCalls, 0);
          expect(state().phase, VehicleLinkPhase.failed);
          expect(state().error, contains('Bu Aygıtı Unut'));
          await link.connectQuietly();
          expect(env.controller.connects, 1);

          // Eşleşme telefondan kaldırıldı; dokunuş yeniden bağlanır.
          env.controller.connectError = null;
          expect(await link.connect(), isTrue);
          expect(state().error, isNull);
        });

        test('kullanıcı bağlantıyı kestiyse geri bağlanmaz', () async {
          await known();
          await link.connectQuietly();
          await link.disconnect();
          await link.connectQuietly();
          expect(env.controller.connects, 1);
          expect(await link.connect(), isTrue); // Dokunuş her zaman bağlanır.
        });

        test(
          'sürerken dokunuş ona katılır; sonuç vermezse baştan denenir',
          () async {
            await known();
            final gate = env.controller.connectGate = Completer<void>();
            env.controller.connectError = const HandshakeException('Test');
            unawaited(link.connectQuietly());
            await wait(5);
            expect(state().phase, VehicleLinkPhase.idle);
            final tap = link.connect();
            expect(state().phase, VehicleLinkPhase.searching);
            expect(env.controller.connects, 1);
            env.controller.connectGate = null;
            Timer(const Duration(milliseconds: 5), () {
              gate.complete();
              scheduleMicrotask(() => env.controller.connectError = null);
            });
            expect(await tap, isTrue);
            expect(env.controller.connects, 2);
          },
        );

        test(
          'arka plana geçince araç serbest kalır, dönünce bağlanılır',
          () async {
            await known();
            await link.connectQuietly();
            await link.release();
            expect(state().phase, VehicleLinkPhase.idle);
            expect(env.controller.state, SmartAccessState.disconnected);
            await link.connectQuietly();
            expect(state().connected, isTrue);
          },
        );
      });
    });

    test('art arda dokunuşlar tek denemeye katılır', () async {
      final env = LinkEnv()..bonded = true;
      final link = env.container().read(vehicleLinkProvider.notifier);
      final r = await Future.wait([link.connect(), link.connect()]);
      expect(r, [true, true]);
      expect(env.transport.scanCalls, 1);
      expect(env.controller.connects, 1);
    });

    test('iOS: izin native olarak istenir, metinler iOS\'a göredir', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(iosBluetoothChannel, null);
      });
      for (final (answer, expected) in [
        ('granted', BlePermission.granted),
        ('denied', BlePermission.permanentlyDenied),
        ('off', BlePermission.bluetoothOff),
        ('unsupported', BlePermission.denied),
      ]) {
        messenger.setMockMethodCallHandler(iosBluetoothChannel, (call) async {
          expect(call.method, 'request');
          return answer;
        });
        expect(await requestIosBlePermission(), expected, reason: answer);
      }

      for (final (permission, text) in [
        (BlePermission.permanentlyDenied, 'Ayarlar > openTO66'),
        (BlePermission.bluetoothOff, 'Bluetooth kapalı'),
      ]) {
        final env = LinkEnv()..permission = permission;
        final c = env.container();
        expect(await c.read(vehicleLinkProvider.notifier).connect(), isFalse);
        expect(env.transport.scanCalls, 0);
        expect(c.read(vehicleLinkProvider).error, contains(text));
      }
    });

    test('hata metni nerede takıldığını ayırt eder', () {
      const notReached = BleTransportException('Test');
      const reached = HandshakeException('Test', retryable: true);
      expect(linkErrorText(notReached), startsWith('Araca bağlanılamadı'));
      expect(linkErrorText(reached), startsWith('Araca ulaşıldı ama'));
      expect(
        linkErrorText(const BlePairingLostException()),
        startsWith('Araç bu telefonun eşleşmesini silmiş'),
      );
    });

    test('izin yoksa tarama yapılmaz', () async {
      final env = LinkEnv()..permission = BlePermission.permanentlyDenied;
      final c = env.container();
      expect(await c.read(vehicleLinkProvider.notifier).connect(), isFalse);
      expect(env.transport.scanCalls, 0);
      expect(c.read(vehicleLinkProvider).error, contains('Yakındaki cihazlar'));
    });

    test(
      'anahtar yoksa eşleştirme istenmeden kuruluma yönlendirilir',
      () async {
        final env = LinkEnv()
          ..certificate = () async => throw DigitalKeyMissingError();
        final c = env.container();
        expect(await c.read(vehicleLinkProvider.notifier).connect(), isFalse);
        expect(c.read(vehicleLinkProvider).needsSetup, isTrue);
        expect(env.transport.connectCalls, 0);
      },
    );

    test('vazgeçince eşleştirme durur ve hata gösterilmez', () async {
      final env = LinkEnv();
      final c = env.container();
      final link = c.read(vehicleLinkProvider.notifier);
      final result = link.connect();
      await Future<void>.delayed(const Duration(milliseconds: 15));
      await link.disconnect();
      expect(await result, isFalse);
      expect(c.read(vehicleLinkProvider).phase, VehicleLinkPhase.idle);
      expect(env.controller.connects, 0);
    });

    test('bağlantı kopunca araç görseli sıfırlanır', () async {
      final env = LinkEnv()..bonded = true;
      final c = env.container();
      await c.read(vehicleLinkProvider.notifier).connect();
      c.read(carPoseProvider.notifier).applyConfirmed(CarCommand.doorOpen);
      env.controller.emit(SmartAccessState.disconnected);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(carPoseProvider), const CarPose());
      expect(c.read(vehicleLinkProvider).phase, VehicleLinkPhase.failed);
    });
  });

  group('kurulum', () {
    test('tek çağrı bütün adımları tamamlar', () async {
      final env = LinkEnv()..bonded = true;
      env.server.hasCertificate = false;
      final c = env.container();
      await c.read(keySetupProvider.notifier).run();
      final s = c.read(keySetupProvider);
      expect(s.error, isNull);
      expect(s.finished, isTrue);
      expect(env.server.count('ownerClaim'), 1);
      expect(env.server.count('certificateCreate'), 1);
      expect(env.controller.connects, 1);
      // Eski test sahtesi appCertificateProvider'ı null override ediyordu;
      // bu yüzden sertifikanın gerçekten alınıp şifreli depoya yazıldığı
      // görülmüyordu. Artık üretim zinciri çalışıyor.
      final stored = await env.vault.readCertificate(
        accountId: kLinkAccountId,
        vin: kLinkVin,
      );
      expect(stored, isNotNull);
      expect(stored, hasLength(247));
    });

    test('sunucuda geçerli anahtar varsa yeniden oluşturulmaz', () async {
      final env = LinkEnv()..bonded = true;
      env.server.hasCertificate = true;
      final c = env.container();
      await c.read(keySetupProvider.notifier).run();
      expect(c.read(keySetupProvider).finished, isTrue);
      expect(env.server.count('ownerClaim'), 0);
      expect(env.server.count('certificateCreate'), 0);
    });

    test('yeni sertifika eşleştirmeden önce saklanır; sunucu kesilse de bağlantı kurulur', () async {
      final env = LinkEnv()..bonded = true;
      env.server.hasCertificate = false;
      env.server.offlineAfterCreatedCertificate = true;
      final c = env.container();

      await c.read(keySetupProvider.notifier).run();

      final s = c.read(keySetupProvider);
      expect(s.error, isNull);
      expect(s.finished, isTrue);
      expect(env.server.offline, isTrue);
      expect(env.server.count('certificateCreate'), 1);
      expect(env.controller.connects, 1);
      expect(
        await env.vault.readCertificate(
          accountId: kLinkAccountId,
          vin: kLinkVin,
          phonePublicKey: await env.keys.getPublicKey(
            kLinkAccountId,
            'PhoneKey',
          ),
        ),
        isNotNull,
      );
    });

    test('hata sonrası kaldığı yerden sürer', () async {
      final env = LinkEnv()..bonded = true;
      env.server.hasCertificate = false;
      env.server.failClaimOnce = true;
      final c = env.container();
      final setup = c.read(keySetupProvider.notifier);
      await setup.run();
      final failed = c.read(keySetupProvider);
      expect(failed.error, isNotNull);
      expect(failed.stage, KeySetupStage.register);
      expect(failed.done, {KeySetupStage.prepare});
      final generated = env.keys.generated;

      await setup.run();
      expect(c.read(keySetupProvider).finished, isTrue);
      expect(env.keys.generated, generated); // Anahtar yeniden üretilmedi.
    });

    test('eşleştirme tamamlanmazsa kurulum bitmez, sonra devam eder', () async {
      final env = LinkEnv();
      env.server.hasCertificate = false;
      final c = env.container();
      final setup = c.read(keySetupProvider.notifier);
      await setup.run();
      final s = c.read(keySetupProvider);
      expect(s.finished, isFalse);
      expect(s.stage, KeySetupStage.pair);
      expect(s.error, contains('6 haneli kodu'));
      expect(env.controller.connects, 0);

      env.bonded = true;
      await setup.run();
      expect(c.read(keySetupProvider).finished, isTrue);
      expect(env.server.count('ownerClaim'), 1);
    });
  });

  group('ekranlar', () {
    testWidgets('kurulum: kod baştan görünür, tek birincil düğme, onay yok', (
      tester,
    ) async {
      _screen(tester);
      final env = LinkEnv();
      env.server.hasCertificate = true;
      await tester.pumpWidget(_app(env, const DigitalKeyScreen()));
      await tester.pump();
      expect(find.byType(PrimaryButton), findsOneWidget);
      expect(find.text('Kurulumu başlat'), findsOneWidget);
      final digits = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const Key('pairing_code')),
              matching: find.byType(Text),
            ),
          )
          .map((w) => w.data)
          .join();
      expect(digits, kLinkCode);
      _expectCleanUi(tester);

      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(find.byKey(const Key('pairing_code_copy')));
      await tester.pump();
      expect(copied, kLinkCode);

      await tester.tap(find.byKey(const Key('setup_primary')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Telefonunuzdaki pencereye kodu girin'), findsOneWidget);
      // Kod telefona girilir; araç ekranına yönlendiren metin olmamalı.
      expect(find.textContaining('raç ekran'), findsNothing);
      env.bonded = true;
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.text('Anahtarınız hazır'), findsOneWidget);
      expect(find.text('Tamam'), findsOneWidget);
      _expectCleanUi(tester);
      await tester.pump(const Duration(seconds: 2));
    });

    Future<LinkEnv> connected(WidgetTester tester) async {
      _screen(tester);
      final env = LinkEnv()..bonded = true;
      await tester.pumpWidget(_app(env, const SmartAccessScreen()));
      await tester.pump();
      await tester.tap(find.byKey(const Key('ble_connect_button')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(find.text('Bağlı'), findsOneWidget);
      return env;
    }

    CarPose pose(WidgetTester t) =>
        t.widget<CarStage>(find.byType(CarStage)).pose;
    Finder cmd(int code) => find.byKey(Key('ble_cmd_$code'));

    testWidgets(
      'bağlı değilken komut yok; bağlanınca tek dokunuşta tek komut',
      (tester) async {
        _screen(tester);
        final idle = LinkEnv();
        await tester.pumpWidget(_app(idle, const SmartAccessScreen()));
        await tester.pump();
        expect(find.byKey(const Key('command_panel')), findsNothing);
        _expectCleanUi(tester);
        await tester.pumpWidget(const SizedBox());

        final env = await connected(tester);
        _expectCleanUi(tester);
        expect(find.textContaining('Durdur'), findsNothing);

        env.controller.commandGate = Completer<void>();
        await tester.tap(cmd(CarCommand.doorOpen));
        await tester.pump();
        expect(find.byType(Dialog), findsNothing);
        await tester.tap(cmd(CarCommand.doorClose)); // Sürerken ikinci komut.
        await tester.pump();
        expect(env.controller.commands, [CarCommand.doorOpen]);
        expect(pose(tester).doorsOpen, isFalse); // Onay gelmeden hareket yok.

        env.controller.commandGate!.complete();
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        expect(pose(tester).doorsOpen, isTrue);
        expect(find.text('Kilit açık'), findsOneWidget);

        await tester.tap(cmd(CarCommand.etgOpen));
        await tester.pump(const Duration(seconds: 2));
        expect(pose(tester).trunkOpen, isTrue);
        await tester.tap(cmd(CarCommand.doorClose));
        await tester.pump(const Duration(seconds: 2));
        expect(pose(tester).doorsOpen, isFalse);
        await tester.pump(const Duration(seconds: 5));
      },
    );

    testWidgets('komut başarısızsa görsel hareket etmez, tekrar gönderilmez', (
      tester,
    ) async {
      final env = await connected(tester);
      env.controller.commandError = const CommandFailedException('x');
      await tester.tap(cmd(CarCommand.etgOpen));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(pose(tester).trunkOpen, isFalse);
      expect(find.textContaining('Araçtan onay alınamadı'), findsOneWidget);
      expect(env.controller.commands, hasLength(1));
    });

    testWidgets(
      'Çalıştır: kısa dokunuş göndermez, basılı tutunca bir kez gider',
      (tester) async {
        final env = await connected(tester);
        await tester.tap(cmd(CarCommand.carStart));
        await tester.pump(const Duration(seconds: 2));
        expect(env.controller.commands, isEmpty);

        final g = await tester.startGesture(
          tester.getCenter(cmd(CarCommand.carStart)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1100));
        await tester.pump(const Duration(seconds: 2));
        await g.up();
        await tester.pump(const Duration(seconds: 1));
        expect(env.controller.commands, [CarCommand.carStart]);
        expect(pose(tester).started, isTrue);
        await tester.pump(const Duration(seconds: 5));
      },
    );
  });
}
