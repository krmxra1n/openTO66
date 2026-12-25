// Komut kapıları: bayrak kapalı / onaysız / desteklenmeyen / hazır değil →
// HİÇBİR BAYT YAZILMAZ. Stop komutu YOKTUR. SENTETİK taşıma; canlı BLE YOK.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/core/feature_flags.dart';
import 'package:opento66/src/ble/ble_errors.dart';
import 'package:opento66/src/ble/smart_access_controller.dart';

import 'support/harness.dart';

Matcher _rejectedWith(CommandRejection reason) => throwsA(
  isA<CommandRejectedException>().having((e) => e.reason, 'reason', reason),
);

void main() {
  group('Stop komutu YOKTUR', () {
    test('CarCommand.supported tam olarak 5 komut: kilitle/aç/bagaj aç/kapat/start', () {
      expect(CarCommand.supported, <int>[0x01, 0x02, 0x04, 0x05, 0x0E]);
      expect(CarCommand.supported, hasLength(5));
    });

    test('kaynak kodda stop/durdur komutu tanımı yok', () {
      final pattern = RegExp(
        r'car_?stop|doorstop|engine_?stop|cmd_?stop',
        caseSensitive: false,
      );
      final files = <File>[
        File('lib/src/core/app_config.dart'),
        ...Directory('lib/src/ble')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart')),
      ];
      expect(files.length, greaterThan(5));
      for (final f in files) {
        expect(
          pattern.hasMatch(f.readAsStringSync()),
          isFalse,
          reason: 'stop komutu tanımı bulundu: ${f.path}',
        );
      }
    });

    test('desteklenmeyen 251 baytın hepsi denetleyicide reddedilir', () async {
      final h = Harness()..enableCommands();
      addTearDown(h.dispose);
      var rejected = 0;
      for (var c = 0; c < 256; c++) {
        if (CarCommand.supported.contains(c)) continue;
        await expectLater(
          h.controller.sendCommand(c, approval: fullApproval),
          _rejectedWith(CommandRejection.unsupportedCommand),
          reason: 'komut 0x${c.toRadixString(16)}',
        );
        rejected++;
      }
      expect(rejected, 251);
      expect(h.fake.writes, isEmpty);
    });
  });

  group('Kapı sırası ve hiç bayt yazılmaması (bağlı değilken)', () {
    late Harness h;
    setUp(() => h = Harness());
    tearDown(() => h.dispose());

    void expectNothingSent() {
      expect(h.fake.writes, isEmpty);
      expect(h.fake.scanCalls, 0);
      expect(h.fake.connectCalls, 0);
    }

    test('bayrak KAPALI + tam onay → featureFlagDisabled', () async {
      for (final c in CarCommand.supported) {
        await expectLater(
          h.controller.sendCommand(c, approval: fullApproval),
          _rejectedWith(CommandRejection.featureFlagDisabled),
        );
      }
      expectNothingSent();
    });

    test(
      'bayrak KAPALI, onay yok → yine featureFlagDisabled (önce bayrak)',
      () async {
        await expectLater(
          h.controller.sendCommand(
            CarCommand.doorOpen,
            approval: const CommandApproval.none(),
          ),
          _rejectedWith(CommandRejection.featureFlagDisabled),
        );
        expectNothingSent();
      },
    );

    test(
      'bayrak KAPALI + desteklenmeyen komut → featureFlagDisabled',
      () async {
        await expectLater(
          h.controller.sendCommand(0x03, approval: fullApproval),
          _rejectedWith(CommandRejection.featureFlagDisabled),
        );
        expectNothingSent();
      },
    );

    test('bayrak AÇIK ama onay yok → notApproved', () async {
      h.enableCommands();
      await expectLater(
        h.controller.sendCommand(
          CarCommand.doorClose,
          approval: const CommandApproval.none(),
        ),
        _rejectedWith(CommandRejection.notApproved),
      );
      expectNothingSent();
    });

    test(
      'yarım onay (yalnız kullanıcı ya da yalnız güvenli koşul) → notApproved',
      () async {
        h.enableCommands();
        await expectLater(
          h.controller.sendCommand(
            CarCommand.doorClose,
            approval: const CommandApproval(
              userConfirmed: true,
              safeConditionConfirmed: false,
            ),
          ),
          _rejectedWith(CommandRejection.notApproved),
        );
        await expectLater(
          h.controller.sendCommand(
            CarCommand.doorClose,
            approval: const CommandApproval(
              userConfirmed: false,
              safeConditionConfirmed: true,
            ),
          ),
          _rejectedWith(CommandRejection.notApproved),
        );
        expectNothingSent();
      },
    );

    test('bayrak + onay var ama bağlı/hazır değil → notReady', () async {
      h.enableCommands();
      expect(h.controller.state, SmartAccessState.idle);
      for (final c in CarCommand.supported) {
        await expectLater(
          h.controller.sendCommand(c, approval: fullApproval),
          _rejectedWith(CommandRejection.notReady),
        );
      }
      expectNothingSent();
    });

    test('reddedilen çağrı otomatik bağlantı/tarama başlatmaz', () async {
      h.enableCommands();
      await expectLater(
        h.controller.sendCommand(CarCommand.carStart, approval: fullApproval),
        _rejectedWith(CommandRejection.notReady),
      );
      await settle();
      expectNothingSent();
      expect(h.controller.state, SmartAccessState.idle);
    });
  });

  group('Kapılar — bağlıyken (el sıkışma tamam, sahte araç)', () {
    late Harness h;
    tearDown(() => h.dispose());

    test(
      'bayrak sonradan kapatılırsa komut hemen reddedilir, bayt yazılmaz',
      () async {
        h = Harness()..enableCommands();
        h.enableCar();
        await h.bringReady();
        final mark = h.writeCount;
        h.flags = const FeatureFlags(bleVehicleCommands: false);
        await expectLater(
          h.controller.sendCommand(CarCommand.doorOpen, approval: fullApproval),
          _rejectedWith(CommandRejection.featureFlagDisabled),
        );
        expect(h.writeCount, mark);
      },
    );

    test('durum bayat (>15 sn) → staleStatus, bayt yazılmaz', () async {
      h = Harness()..enableCommands();
      h.enableCar();
      await h.bringReady();
      final mark = h.writeCount;
      h.now = h.now.add(const Duration(seconds: 16));
      await expectLater(
        h.controller.sendCommand(CarCommand.doorOpen, approval: fullApproval),
        _rejectedWith(CommandRejection.staleStatus),
      );
      expect(h.writeCount, mark);
    });

    test(
      'canStart == 0 iken start reddedilir; kilit komutu engellenmez',
      () async {
        h = Harness()..enableCommands();
        h.enableCar();
        await h.bringReady(status: Uint8List(15)); // tüm baytlar 0
        final mark = h.writeCount;
        await expectLater(
          h.controller.sendCommand(CarCommand.carStart, approval: fullApproval),
          _rejectedWith(CommandRejection.engineNotStartable),
        );
        expect(h.writeCount, mark);
        final r = await h.controller.sendCommand(
          CarCommand.doorClose,
          approval: fullApproval,
        );
        expect(r.command, CarCommand.doorClose);
      },
    );

    test('canStart != 0 iken start gönderilir', () async {
      h = Harness()..enableCommands();
      h.enableCar();
      await h.bringReady(); // 1..15 → canStart = 1
      final r = await h.controller.sendCommand(
        CarCommand.carStart,
        approval: fullApproval,
      );
      expect(r.command, CarCommand.carStart);
    });

    test('enjekte güvenlik denetimi reddederse bayt yazılmaz', () async {
      h = Harness(safetyCheck: (status, command) => 'Araç park halinde değil.')
        ..enableCommands();
      h.enableCar();
      await h.bringReady();
      final mark = h.writeCount;
      await expectLater(
        h.controller.sendCommand(CarCommand.doorOpen, approval: fullApproval),
        throwsA(
          isA<CommandRejectedException>()
              .having(
                (e) => e.reason,
                'reason',
                CommandRejection.unsafeCondition,
              )
              .having((e) => e.message, 'message', contains('park')),
        ),
      );
      expect(h.writeCount, mark);
    });

    test(
      'önceki komut bitmeden ikinci komut → busy; ikinci çağrı bayt yazmaz',
      () async {
        h = Harness(
          timeouts: testTimeouts(challenge: const Duration(milliseconds: 150)),
        )..enableCommands();
        // Sahte araç hiç yanıt vermez → ilk komut zaman aşımına uğrar.
        await h.bringReady();
        final mark = h.writeCount;
        final first = h.controller.sendCommand(
          CarCommand.doorOpen,
          approval: fullApproval,
        );
        final firstOutcome = expectLater(
          first,
          throwsA(isA<CommandFailedException>()),
        );
        await expectLater(
          h.controller.sendCommand(
            CarCommand.doorClose,
            approval: fullApproval,
          ),
          _rejectedWith(CommandRejection.busy),
        );
        await firstOutcome;
        // Yalnızca ilk komutun ILc 0x13 isteği yazıldı.
        expect(h.writesSince(mark), hasLength(1));
        expect(h.controller.state, SmartAccessState.ready);
      },
    );
  });
}
