// Servis kartları model/servis testleri — sentetik veri.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/service_cards.dart';
import 'package:opento66/src/core/app_config.dart';

const _vin = 'TESTVIN0000000001';

Map<String, dynamic> _cardsJson() => {
  'vin': _vin,
  'plate': '34TEST123',
  'lastUpdatedDate': '2026-12-23T10:00:00Z',
  'datas': [
    {
      'workOrderId': 'WO-SECRET-1',
      'processType': 'NON_WORKSHOP',
      'status': 'DELIVERED',
      'currentStatus': 'DONE',
      'statusUpdatedAt': '2026-12-03T13:00:00.500+00:00',
      'offeredRequestProgress': '1/1',
      'completedOfferedReqCount': 1,
      'totalOfferedReqCount': 1,
      'offeredRequests': [
        {'description': 'Test servis işlemi', 'isCompleted': true},
      ],
    },
    {
      'workOrderId': 'WO-SECRET-2',
      'processType': 'NON_WORKSHOP',
      'status': 'WORK_ORDER_OPENED',
      'currentStatus': 'WORK_ORDER_OPENED',
      'statusUpdatedAt': '2026-12-23T09:30:00Z',
      'offeredRequestProgress': '1/2',
      'completedOfferedReqCount': 1,
      'totalOfferedReqCount': 2,
      'offeredRequests': [
        {'description': 'Açık işlem bir', 'isCompleted': true},
        {'description': 'Açık işlem iki', 'isCompleted': false},
      ],
    },
  ],
};

void main() {
  test('servis kartları: sıralama, durum, ilerleme, açık/tamamlanan', () {
    final d = ServiceCards.fromJson(_cardsJson());
    expect(d.isEmpty, isFalse);
    expect(d.activeCount, 1);
    expect(d.completedCount, 1);
    // En yeni güncelleme önce.
    expect(d.records.first.status, 'WORK_ORDER_OPENED');
    expect(d.records.last.status, 'DELIVERED');
    expect(d.records.first.isCompleted, isFalse);
    expect(d.records.last.isCompleted, isTrue);
    expect(d.records.first.offeredRequests, hasLength(2));
    expect(d.records.first.offeredRequests.last.completed, isFalse);
    expect(d.lastUpdatedAt, isNotNull);
    expect(d.toString(), isNot(contains('WO-SECRET')));
  });

  test('boş veri ve bilinmeyen durum güvenli', () {
    final empty = ServiceCards.fromJson({'vin': _vin, 'datas': []});
    expect(empty.isEmpty, isTrue);
    expect(empty.activeCount, 0);
    expect(serviceStatusLabel('YENI_DURUM'), 'YENI_DURUM');
    expect(serviceStatusLabel(null), 'Durum bilinmiyor');
    expect(serviceStatusLabel('WORK_ORDER_OPENED'), 'İş emri açıldı');
    final r = ServiceRecord.fromJson({'offeredRequests': 'bozuk'});
    expect(r.offeredRequests, isEmpty);
    expect(r.isCompleted, isFalse);
  });

  test('servis servisi: GET, host/path, VIN kodlanır', () async {
    late http.Request seen;
    final api = ApiClient(
      tokenProvider: () async => 'tok',
      httpClient: MockClient((req) async {
        seen = req;
        return http.Response.bytes(
          utf8.encode(jsonEncode(_cardsJson())),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final d = await ServiceCardsService(api).fetch(_vin);
    expect(seen.method, 'GET');
    expect(seen.url.host, Uri.parse(ApiHosts.vehicle).host);
    expect(seen.url.path, '/v1/service-cards/$_vin');
    expect(d.records, hasLength(2));
    expect(
      ServiceCardsService.path('TEST VIN/1'),
      '/v1/service-cards/TEST%20VIN%2F1',
    );
    expect(() => ServiceCardsService.path(' '), throwsArgumentError);
  });
}
