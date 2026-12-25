// SecureKeyChannel testleri: MethodChannel mock'lanır, native kod ÇALIŞMAZ.
// Test verileri sentetiktir; gerçek VIN / anahtar kullanılmaz.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/secure_key/secure_key_channel.dart';
import 'package:opento66/src/secure_key/secure_key_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('smart_access_ble_package');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late SecureKeyChannel sut;

  final sigHex = '${'ab' * 32}${'cd' * 32}'; // 128 karakter
  final pubHex = '04${'11' * 32}${'22' * 32}'; // 130 karakter

  void mock(Future<Object?>? Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return handler(call);
    });
  }

  setUp(() {
    calls = <MethodCall>[];
    sut = SecureKeyChannel();
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'native yanıt vermezse zaman aşımı hatası (sessiz takılma yok)',
    () async {
      final slow = SecureKeyChannel(
        callTimeout: const Duration(milliseconds: 50),
      );
      mock((call) => Completer<Object?>().future); // hiç tamamlanmaz
      await expectLater(
        slow.generateKeystore('sentetik-hesap', 'SENTETIKVIN000001'),
        throwsA(
          isA<SecureKeyException>().having(
            (e) => e.code,
            'code',
            SecureKeyErrorCodes.timeout,
          ),
        ),
      );
    },
  );

  test('kanal adı sözleşmedeki ile aynı', () {
    expect(channel.name, 'smart_access_ble_package');
  });

  group('argüman anahtarları ve dönüş parse', () {
    test(
      'signMsg: data/accountId/vin gönderir, 128 karakter hex döner',
      () async {
        mock((_) async => sigHex);
        final data = Uint8List.fromList(<int>[1, 2, 3]);

        final result = await sut.signMsg(data, 'PhoneKey', 'VIN00000000000001');

        expect(result, sigHex);
        expect(calls.single.method, 'signMsg');
        final args = calls.single.arguments as Map<Object?, Object?>;
        expect(args.keys.toSet(), <String>{'data', 'accountId', 'vin'});
        expect(args['data'], data);
        expect(args['accountId'], 'PhoneKey');
        expect(args['vin'], 'VIN00000000000001');
      },
    );

    test('verifySignature: data/signature/publicKey gönderir', () async {
      mock((_) async => true);
      final data = Uint8List.fromList(<int>[9, 8, 7]);
      final sig = Uint8List(64)..fillRange(0, 64, 5);
      final pub = Uint8List(64)..fillRange(0, 64, 6);

      final ok = await sut.verifySignature(data, sig, pub);

      expect(ok, isTrue);
      expect(calls.single.method, 'verifySignature');
      final args = calls.single.arguments as Map<Object?, Object?>;
      expect(args.keys.toSet(), <String>{'data', 'signature', 'publicKey'});
      expect(args['data'], data);
      expect(args['signature'], sig);
      expect(args['publicKey'], pub);
    });

    test('verifySignature: false dönüşü parse edilir', () async {
      mock((_) async => false);
      final ok = await sut.verifySignature(
        Uint8List(3),
        Uint8List(64),
        Uint8List(64),
      );
      expect(ok, isFalse);
    });

    test(
      'getPublicKey: accountId/vin gönderir, 130 karakter hex döner',
      () async {
        mock((_) async => pubHex);

        final result = await sut.getPublicKey('PhoneKey', 'VIN1');

        expect(result, pubHex);
        expect(result.length, 130);
        expect(calls.single.method, 'getPublicKey');
        expect(calls.single.arguments, <String, Object?>{
          'accountId': 'PhoneKey',
          'vin': 'VIN1',
        });
      },
    );

    test('generateKeystore: accountId/vin gönderir, bool döner', () async {
      mock((_) async => true);
      expect(await sut.generateKeystore('PhoneKey', 'VIN1'), isTrue);
      expect(calls.single.method, 'generateKeystore');
      expect(calls.single.arguments, <String, Object?>{
        'accountId': 'PhoneKey',
        'vin': 'VIN1',
      });
    });

    test('deletePrivateKey: accountId/vin gönderir, bool döner', () async {
      mock((_) async => false);
      expect(await sut.deletePrivateKey('PhoneKey', 'VIN1'), isFalse);
      expect(calls.single.method, 'deletePrivateKey');
      expect(calls.single.arguments, <String, Object?>{
        'accountId': 'PhoneKey',
        'vin': 'VIN1',
      });
    });

    test('isBondedDevice: deviceName gönderir', () async {
      mock((_) async => true);
      expect(await sut.isBondedDevice('CAR-TEST'), isTrue);
      expect(calls.single.method, 'isBondedDevice');
      expect(calls.single.arguments, <String, Object?>{
        'deviceName': 'CAR-TEST',
      });
    });

    test('setPreferredPhySettings: deviceName gönderir', () async {
      mock((_) async => true);
      expect(await sut.setPreferredPhySettings('CAR-TEST'), isTrue);
      expect(calls.single.method, 'setPreferredPhySettings');
      expect(calls.single.arguments, <String, Object?>{
        'deviceName': 'CAR-TEST',
      });
    });
  });

  group('hex yardımcısı', () {
    test('128 karakter imza hex 64 bayta çözülür', () {
      final bytes = SecureKeyChannel.decodeHex(sigHex);
      expect(bytes.length, 64);
      expect(bytes.first, 0xab);
      expect(bytes.last, 0xcd);
    });

    test('geçersiz hex SecureKeyException fırlatır', () {
      expect(
        () => SecureKeyChannel.decodeHex('abc'),
        throwsA(isA<SecureKeyException>()),
      );
      expect(
        () => SecureKeyChannel.decodeHex('zz'),
        throwsA(isA<SecureKeyException>()),
      );
    });
  });

  group('hata dönüşümü', () {
    test(
      'PlatformException → SecureKeyException (kod + Türkçe mesaj)',
      () async {
        mock((_) async {
          throw PlatformException(
            code: SecureKeyErrorCodes.keyNotFound,
            message: 'native',
            details: 'ayrıntı',
          );
        });

        await expectLater(
          sut.getPublicKey('PhoneKey', 'VIN1'),
          throwsA(
            isA<SecureKeyException>()
                .having((e) => e.code, 'code', SecureKeyErrorCodes.keyNotFound)
                .having((e) => e.message, 'message', contains('anahtar'))
                .having((e) => e.details, 'details', 'ayrıntı'),
          ),
        );
      },
    );

    test('bilinmeyen kodda native mesaj aynen iletilir', () async {
      mock((_) async {
        throw PlatformException(code: 'garip_kod', message: 'Keystore patladı');
      });

      await expectLater(
        sut.generateKeystore('PhoneKey', 'VIN1'),
        throwsA(
          isA<SecureKeyException>()
              .having((e) => e.code, 'code', 'garip_kod')
              .having((e) => e.message, 'message', 'Keystore patladı'),
        ),
      );
    });

    test('MissingPluginException → plugin_missing', () async {
      // Handler kayıtlı değil → MissingPluginException.
      await expectLater(
        sut.isBondedDevice('CAR-TEST'),
        throwsA(
          isA<SecureKeyException>().having(
            (e) => e.code,
            'code',
            SecureKeyErrorCodes.pluginMissing,
          ),
        ),
      );
    });

    test('hatalı imza biçimi native çağrıdan önce reddedilir', () async {
      mock((_) async => true);
      await expectLater(
        sut.verifySignature(Uint8List(1), Uint8List(70), Uint8List(64)),
        throwsA(
          isA<SecureKeyException>().having(
            (e) => e.code,
            'code',
            SecureKeyErrorCodes.invalidArgument,
          ),
        ),
      );
      // 65 baytlık (0x04 önekli) public key de reddedilir.
      await expectLater(
        sut.verifySignature(Uint8List(1), Uint8List(64), Uint8List(65)),
        throwsA(isA<SecureKeyException>()),
      );
      expect(calls, isEmpty);
    });

    test(
      'boş accountId/vin/deviceName native çağrıdan önce reddedilir',
      () async {
        mock((_) async => true);
        await expectLater(
          sut.signMsg(Uint8List(1), '', 'VIN1'),
          throwsA(isA<SecureKeyException>()),
        );
        await expectLater(
          sut.getPublicKey('PhoneKey', ''),
          throwsA(isA<SecureKeyException>()),
        );
        await expectLater(
          sut.isBondedDevice(''),
          throwsA(isA<SecureKeyException>()),
        );
        expect(calls, isEmpty);
      },
    );

    test('signMsg biçim dışı yanıt invalid_response', () async {
      mock((_) async => 'ABCD'); // kısa ve büyük harf
      await expectLater(
        sut.signMsg(Uint8List(1), 'PhoneKey', 'VIN1'),
        throwsA(
          isA<SecureKeyException>().having(
            (e) => e.code,
            'code',
            SecureKeyErrorCodes.invalidResponse,
          ),
        ),
      );
    });

    test('getPublicKey 04 öneksiz yanıt invalid_response', () async {
      mock((_) async => '11' * 65);
      await expectLater(
        sut.getPublicKey('PhoneKey', 'VIN1'),
        throwsA(isA<SecureKeyException>()),
      );
    });

    test('bool metotta null/yanlış tip invalid_response', () async {
      mock((_) async => null);
      await expectLater(
        sut.generateKeystore('PhoneKey', 'VIN1'),
        throwsA(
          isA<SecureKeyException>().having(
            (e) => e.code,
            'code',
            SecureKeyErrorCodes.invalidResponse,
          ),
        ),
      );
    });
  });
}
