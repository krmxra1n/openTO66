import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/climate_grpc.dart';
import 'package:opento66/src/core/feature_flags.dart';

void main() {
  ClimateGrpcClient client({
    required bool flag,
    required void Function() onToken,
  }) {
    return ClimateGrpcClient(
      tokenProvider: () async {
        onToken();
        return 'tok';
      },
      readFlags: () => FeatureFlags(climateCommand: flag),
      connector: (host, port) async => throw StateError('ağ çağrısı olmamalı'),
    );
  }

  test(
    'climateCommand kapalıyken sendCommand StateError (token bile istenmez)',
    () async {
      var tokenCalls = 0;
      final c = client(flag: false, onToken: () => tokenCalls++);
      await expectLater(
        c.sendCommand(
          vin: 'TESTVIN0000000001',
          activate: true,
          temperatureC: 22,
        ),
        throwsStateError,
      );
      expect(tokenCalls, 0);
    },
  );

  test('16–30 °C dışı sıcaklık reddedilir', () async {
    final c = client(flag: true, onToken: () {});
    for (final t in [15.9, 30.1, double.nan, double.infinity]) {
      await expectLater(
        c.sendCommand(
          vin: 'TESTVIN0000000001',
          activate: true,
          temperatureC: t,
        ),
        throwsA(
          isA<ClimateException>().having(
            (e) => e.code,
            'code',
            'INVALID_TEMPERATURE',
          ),
        ),
        reason: 'temp=$t',
      );
    }
  });

  test('sınır değerleri (16 ve 30) bağlantı aşamasına geçer', () async {
    final c = client(flag: true, onToken: () {});
    for (final t in [16.0, 30.0]) {
      await expectLater(
        c.sendCommand(
          vin: 'TESTVIN0000000001',
          activate: false,
          temperatureC: t,
        ),
        throwsA(
          isA<ClimateException>().having(
            (e) => e.code,
            'code',
            'CLIMATE_UNAVAILABLE',
          ),
        ),
      );
    }
  });

  test('boş VIN reddedilir', () async {
    final c = client(flag: true, onToken: () {});
    await expectLater(
      c.getStatus(' '),
      throwsA(
        isA<ClimateException>().having((e) => e.code, 'code', 'INVALID_VIN'),
      ),
    );
  });
}
