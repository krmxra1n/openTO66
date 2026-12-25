import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/ota_service.dart';

void main() {
  const payload = {
    'vehicleCount': 2,
    'vehicles': [
      {
        'vin': 'TESTVIN0000000001',
        'plateNumber': '34ABC123',
        'color': 'Kırmızı',
        'updateCount': 2,
        'servisMi': 'Yes',
        'ecusNeedUpdate': [
          {
            'name': 'BCM',
            'vin': 'TESTVIN0000000001',
            'color': 'x',
            'detail': {'plate': '34ABC123', 'version': '1.2.3'},
          },
          {'ecu': 'VCU', 'vinNumber': 'TESTVIN0000000001'},
        ],
      },
      {'updateCount': '1', 'servisMi': false, 'ecusNeedUpdate': []},
    ],
  };

  test('OTA özeti: sayılar ve servis bayrağı', () {
    final s = OtaStatus.fromJson(payload);
    expect(s.ok, isTrue);
    expect(s.vehicleCount, 2);
    expect(s.totalUpdates, 3);
    expect(s.vehicles[0].updateCount, 2);
    expect(s.vehicles[0].serviceRequired, isTrue);
    expect(s.vehicles[1].updateCount, 1);
    expect(s.vehicles[1].serviceRequired, isFalse);
    expect(s.vehicles[1].ecusNeedUpdate, isEmpty);
  });

  test('VIN/plaka/renk anahtarları (iç içe dahil) atılır', () {
    final s = OtaStatus.fromJson(payload);
    final ecus = s.vehicles[0].ecusNeedUpdate;
    expect(ecus, hasLength(2));
    expect(ecus[0], {
      'name': 'BCM',
      'detail': {'version': '1.2.3'},
    });
    expect(ecus[1], {'ecu': 'VCU'});
    expect(ecus.toString().contains('TESTVIN'), isFalse);
    expect(ecus.toString().contains('34ABC'), isFalse);
  });

  test('stripOtaIdentifiers büyük/küçük harf duyarsız', () {
    expect(stripOtaIdentifiers({'VIN': 'a', 'PlateNumber': 'b', 'k': 1}), {
      'k': 1,
    });
  });

  test('boş / null yanıt', () {
    expect(OtaStatus.fromJson(null).ok, isFalse);
    expect(OtaStatus.fromJson(null).vehicleCount, 0);
    expect(OtaStatus.fromJson({'vehicles': []}).ok, isFalse);
  });

  test('OtaService.fetch: GET /v1/updates, VIN yok', () async {
    late http.Request seen;
    final api = ApiClient(
      tokenProvider: () async => 'tok',
      httpClient: MockClient((req) async {
        seen = req;
        return http.Response(
          '{"vehicleCount":1,"vehicles":[{"vin":"TESTVIN0000000001","updateCount":4}]}',
          200,
        );
      }),
    );
    final s = await OtaService(api).fetch();
    expect(seen.method, 'GET');
    expect(seen.url.host, Uri.parse(ApiHosts.vehicle).host);
    expect(seen.url.path, '/v1/updates');
    expect(s.totalUpdates, 4);
  });

  test('OtaService.fetch: 204 → boş durum', () async {
    final api = ApiClient(
      tokenProvider: () async => 'tok',
      httpClient: MockClient((req) async => http.Response('', 204)),
    );
    final s = await OtaService(api).fetch();
    expect(s.ok, isFalse);
  });
}
