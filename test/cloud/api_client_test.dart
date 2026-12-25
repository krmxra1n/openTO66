import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/cloud/api_client.dart';

void main() {
  test('başlıklar ve sorgu parametresi', () async {
    late http.Request seen;
    final api = ApiClient(
      tokenProvider: () async => 'tok',
      httpClient: MockClient((req) async {
        seen = req;
        return http.Response('{"a":1}', 200);
      }),
    );
    final r = await api.getJson(
      ApiHosts.vehicle,
      '/v1/vehicle',
      query: {'vin': 'A B'},
    );
    expect(r, {'a': 1});
    expect(seen.url.path, '/v1/vehicle');
    expect(seen.url.queryParameters['vin'], 'A B');
    expect(seen.headers['Authorization'], 'Bearer tok');
    expect(seen.headers['Accept-Language'], 'tr');
    expect(seen.headers['x-app-build-number'], '1');
  });

  test('9443 portlu host korunur', () async {
    late http.Request seen;
    final api = ApiClient(
      tokenProvider: () async => 'tok',
      httpClient: MockClient((req) async {
        seen = req;
        return http.Response('[]', 200);
      }),
    );
    await api.getJson(ApiHosts.navigation, '/x');
    expect(seen.url.port, 9443);
  });

  test('401/403 → ApiAuthException', () async {
    for (final code in [401, 403]) {
      final api = ApiClient(
        tokenProvider: () async => 'tok',
        httpClient: MockClient((req) async => http.Response('no', code)),
      );
      await expectLater(
        api.getJson(ApiHosts.vehicle, '/x'),
        throwsA(isA<ApiAuthException>()),
      );
    }
  });

  test('token yok → ApiAuthException (ağ çağrısı yok)', () async {
    var calls = 0;
    final api = ApiClient(
      tokenProvider: () async => null,
      httpClient: MockClient((req) async {
        calls++;
        return http.Response('{}', 200);
      }),
    );
    await expectLater(
      api.getJson(ApiHosts.vehicle, '/x'),
      throwsA(isA<ApiAuthException>()),
    );
    expect(calls, 0);
  });

  test('500 → ApiHttpException; hata mesajı token içermez', () async {
    final api = ApiClient(
      tokenProvider: () async => 'SECRET-TOKEN',
      httpClient: MockClient((req) async => http.Response('boom', 500)),
    );
    try {
      await api.getJson(ApiHosts.vehicle, '/x');
      fail('fırlatmalıydı');
    } on ApiHttpException catch (e) {
      expect(e.statusCode, 500);
      expect(e.toString().contains('SECRET-TOKEN'), isFalse);
    }
  });

  test('zaman aşımı → ApiNetworkException', () async {
    final api = ApiClient(
      tokenProvider: () async => 'tok',
      timeout: const Duration(milliseconds: 20),
      httpClient: MockClient((req) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return http.Response('{}', 200);
      }),
    );
    await expectLater(
      api.getJson(ApiHosts.vehicle, '/x'),
      throwsA(isA<ApiNetworkException>()),
    );
  });

  test(
    'geçersiz JSON → ApiFormatException; 404 emptyStatuses → null',
    () async {
      final bad = ApiClient(
        tokenProvider: () async => 'tok',
        httpClient: MockClient((req) async => http.Response('<html>', 200)),
      );
      await expectLater(
        bad.getJson(ApiHosts.vehicle, '/x'),
        throwsA(isA<ApiFormatException>()),
      );
      final nf = ApiClient(
        tokenProvider: () async => 'tok',
        httpClient: MockClient((req) async => http.Response('', 404)),
      );
      expect(
        await nf.getJson(ApiHosts.vehicle, '/x', emptyStatuses: const {404}),
        isNull,
      );
    },
  );
}
