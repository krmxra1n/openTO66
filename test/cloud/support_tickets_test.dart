// Destek talebi model/servis testleri — sentetik veri.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/support_tickets.dart';
import 'package:opento66/src/core/app_config.dart';

Map<String, dynamic> _ticket(
  String status, {
  required String created,
  required String type,
  String? end,
}) => {
  'id': 123456,
  'uuid': 'TICKET-SECRET-UUID',
  'createDate': created,
  'endDate': end,
  'channel': {'uuid': 'CHANNEL-SECRET', 'name': 'Kanal'},
  'ticketType': {'uuid': 'TYPE-SECRET', 'shortCode': 'TYPE', 'name': type},
  'category': {'uuid': 'CAT-SECRET', 'shortCode': 'CAT', 'name': 'Kategori'},
  'subCategory': {
    'uuid': 'SUBCAT-SECRET',
    'shortCode': 'SUB',
    'name': 'Alt kategori',
  },
  'priorityLevel': {
    'uuid': 'PRIORITY-SECRET',
    'shortCode': 'MEDIUM',
    'name': 'Orta',
  },
  'ticketStatus': {'shortCode': status, 'name': null},
  'description': 'Sentetik destek talebi açıklaması',
  'attributeList': [],
  'isIncomingServiceCallAvailable': false,
};

void main() {
  test('destek talepleri: sıralama, durum, açık/geçmiş, kimlik dışarıda', () {
    final d = SupportTickets.fromJson([
      _ticket('CLOSED', created: '2026-01-01T10:00:00Z', type: 'Eski talep'),
      _ticket('WORKING', created: '2026-12-20T10:00:00Z', type: 'Yeni talep'),
      _ticket('CANCELED', created: '2026-06-01T10:00:00Z', type: 'İptal talep'),
    ]);
    expect(d.records, hasLength(3));
    expect(d.records.first.typeName, 'Yeni talep');
    expect(d.records.last.typeName, 'Eski talep');
    expect(d.activeCount, 1);
    expect(d.closedCount, 2);
    expect(d.records.first.isClosed, isFalse);
    expect(d.records.last.statusLabel, 'Kapalı');
    expect(d.records[1].statusLabel, 'İptal edildi');
    expect(d.toString(), isNot(contains('TICKET-SECRET')));
  });

  test('boş/bozuk yanıt güvenli', () {
    expect(SupportTickets.fromJson(null).isEmpty, isTrue);
    expect(SupportTickets.fromJson({'x': 1}).isEmpty, isTrue);
    final t = SupportTicket.fromJson({'description': 'x'});
    expect(t.isClosed, isFalse);
    expect(t.statusLabel, 'Durum bilinmiyor');
    expect(supportTicketStatusLabel('CLOSED'), 'Kapalı');
  });

  test('destek servisi: doğru yol ve sunucu', () async {
    late http.Request seen;
    final api = ApiClient(
      tokenProvider: () async => 'tok',
      httpClient: MockClient((req) async {
        seen = req;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              _ticket(
                'CLOSED',
                created: '2026-01-01T10:00:00Z',
                type: 'Test talebi',
              ),
            ]),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final d = await SupportTicketsService(api).fetchAll();
    expect(seen.method, 'GET');
    expect(seen.url.host, Uri.parse(ApiHosts.support).host);
    expect(seen.url.path, '/v1/support/tickets');
    expect(d.records.single.typeName, 'Test talebi');
  });
}
