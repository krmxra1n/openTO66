// Sürüş günlüğü servis/model testleri. Tüm veriler SENTETİKTİR (gerçek VIN,
// kimlik, koordinat veya adres yok). Ağa çıkılmaz (MockClient).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/drive_models.dart';
import 'package:opento66/src/cloud/drive_service.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/ui/drive_format.dart';

const _vin = 'TESTVIN0000000001';
const _weirdVin = 'TEST VIN/0001';
const _jid = 'TESTVIN0000000001-J/0001+x';

Map<String, dynamic> _journey(
  int i, {
  int drives = 1,
  String? start,
  Object? speed = 42.5,
}) => {
  'journey_id': 'TESTVIN0000000001-J$i',
  'start_ts':
      start ?? '2026-12-${(i % 28 + 1).toString().padLeft(2, '0')}T08:00:00Z',
  'end_ts': '2026-12-${(i % 28 + 1).toString().padLeft(2, '0')}T08:30:00Z',
  'drive_count': drives,
  'total_distance_km': 12.3,
  'total_kwh_consumed': 2.1,
  'duration_min': 30,
  'avg_speed_kmh': speed,
  'avg_kwh_per_100km': 17.2,
  'end_soc_pct': 62,
  'journey_score': 84,
  'start_location': {
    'location': {'city': 'Testşehir', 'district': 'Testilçe'},
    'coordinates': {'lat': 1.234567, 'lon': 7.654321},
  },
  'end_location': {
    'location': {'city': 'Testşehir', 'district': 'Varışilçe'},
    'coordinates': {'lat': 1.111111, 'lon': 2.222222},
  },
};

Map<String, dynamic> _page(
  List<Map<String, dynamic>> journeys, {
  required int total,
  required int offset,
  required bool hasMore,
  Map<String, dynamic>? summary,
}) => {
  'from': '2026-12-01',
  'to': '2026-12-31',
  'summary':
      summary ??
      {
        'total_km': 357.4,
        'journey_count': total,
        'total_duration_min': 610,
        'avg_speed_kmh': null,
        'avg_economy_score': 81.5,
        'avg_kwh_per_100km': null,
      },
  'period_km': [],
  'journeys': journeys,
  'journeys_pagination': {
    'total': total,
    'limit': 200,
    'offset': offset,
    'has_more': hasMore,
  },
};

ApiClient _api(Future<http.Response> Function(http.Request) handler) =>
    ApiClient(
      tokenProvider: () async => 'tok',
      httpClient: MockClient(handler),
    );

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  group('dönem çapası ve aralık', () {
    final d = DateTime(2026, 12, 21); // Pazartesi

    test('hafta/ay/yıl anchor biçimi', () {
      expect(DrivePeriod.week.anchor(DateTime(2026, 3, 5)), '2026-03-05');
      expect(DrivePeriod.month.anchor(DateTime(2026, 3, 5)), '2026-03');
      expect(DrivePeriod.year.anchor(DateTime(2026, 3, 5)), '2026');
      expect(DrivePeriod.week.anchorParam, 'anchor_date');
      expect(DrivePeriod.month.anchorParam, 'anchor_month');
      expect(DrivePeriod.year.anchorParam, 'anchor_year');
    });

    test('hafta Pazartesi–Pazar, ay 1–son gün, yıl 1 Oca–31 Ara', () {
      final sun = DateTime(2026, 12, 27);
      expect(DrivePeriod.week.start(sun), DateTime(2026, 12, 21));
      expect(DrivePeriod.week.end(sun), DateTime(2026, 12, 27));
      expect(DrivePeriod.week.start(d), d);
      expect(DrivePeriod.month.start(d), DateTime(2026, 12, 1));
      expect(
        DrivePeriod.month.end(DateTime(2028, 2, 10)),
        DateTime(2028, 2, 29),
      );
      expect(DrivePeriod.year.end(d), DateTime(2026, 12, 31));
    });

    test('kaydırma: ay sınırı ve yıl dönümü', () {
      expect(
        DrivePeriod.month.shift(DateTime(2026, 1, 15), -1),
        DateTime(2025, 12),
      );
      expect(
        DrivePeriod.week.shift(DateTime(2026, 12, 30), 1),
        DateTime(2027, 1, 4),
      );
      expect(DrivePeriod.year.shift(d, -2), DateTime(2024));
    });
  });

  group('yol üretimi', () {
    test('ApiPaths sabitleri + VIN/journeyId URL-kodlanır', () {
      expect(
        DriveHistoryService.overviewPath(_vin, DrivePeriod.month),
        '/v1/drives/$_vin/monthly',
      );
      expect(
        DriveHistoryService.overviewPath(_weirdVin, DrivePeriod.week),
        '/v1/drives/TEST%20VIN%2F0001/weekly',
      );
      expect(
        DriveHistoryService.detailPath(_vin, _jid),
        '/v1/drives/$_vin/trips/'
        'TESTVIN0000000001-J%2F0001%2Bx',
      );
      expect(ApiPaths.navJourneysAll, '/v1/navigation/trips');
      expect(
        () => DriveHistoryService.overviewPath(' ', DrivePeriod.year),
        throwsArgumentError,
      );
      expect(
        () => DriveHistoryService.detailPath(_vin, ''),
        throwsArgumentError,
      );
    });

    for (final (period, anchor, endpoint, param) in [
      (DrivePeriod.week, '2026-12-21', 'weekly', 'anchor_date'),
      (DrivePeriod.month, '2026-12', 'monthly', 'anchor_month'),
      (DrivePeriod.year, '2026', 'annual', 'anchor_year'),
    ]) {
      test('istek: ${period.name} → host, path, query', () async {
        late Uri seen;
        final svc = DriveHistoryService(
          _api((req) async {
            seen = req.url;
            expect(req.method, 'GET');
            expect(req.headers['Authorization'], 'Bearer tok');
            return _json(_page([], total: 0, offset: 0, hasMore: false));
          }),
        );
        await svc.fetchOverview(_weirdVin, period, DateTime(2026, 12, 21));
        expect(seen.host, Uri.parse(ApiHosts.vehicle).host);
        expect(
          seen.toString(),
          contains('/drives/TEST%20VIN%2F0001/$endpoint'),
        );
        expect(seen.queryParameters, {
          param: anchor,
          'limit': '200',
          'offset': '0',
        });
      });
    }

    test('detay isteği kodlanmış journeyId ile gider', () async {
      late Uri seen;
      final svc = DriveHistoryService(
        _api((req) async {
          seen = req.url;
          return _json({'journey_id': _jid, 'vin_id': _vin, 'journey_log': []});
        }),
      );
      await svc.fetchDetail(_vin, _jid);
      expect(
        seen.toString(),
        endsWith('/trips/TESTVIN0000000001-J%2F0001%2Bx'),
      );
    });
  });

  group('sayfalama', () {
    test('has_more bitene kadar birleştirir; drive_count toplamı', () async {
      final offsets = <String>[];
      final svc = DriveHistoryService(
        _api((req) async {
          final off = int.parse(req.url.queryParameters['offset']!);
          offsets.add('$off');
          final items = off == 0
              ? List.generate(200, (i) => _journey(i, drives: i == 0 ? 3 : 1))
              : List.generate(50, (i) => _journey(200 + i));
          return _json(
            _page(items, total: 250, offset: off, hasMore: off == 0),
          );
        }),
      );
      final o = await svc.fetchOverview(_vin, DrivePeriod.year, DateTime(2026));
      expect(offsets, ['0', '200']);
      expect(o.journeys, hasLength(250));
      expect(o.journeyTotal, 250);
      expect(o.driveCount, 252); // 3 + 249×1
      expect(o.driveCountIsPartial, isFalse);
      expect(o.truncated, isFalse);
      expect(o.from, DateTime(2026, 12, 1));
      // en yeni önce
      for (var i = 1; i < o.journeys.length; i++) {
        expect(
          o.journeys[i - 1].startedAt!.isBefore(o.journeys[i].startedAt!),
          isFalse,
        );
      }
    });

    test('2000 kayıt / 12 sayfa güvenlik sınırı', () async {
      var calls = 0;
      final svc = DriveHistoryService(
        _api((req) async {
          calls++;
          final off = int.parse(req.url.queryParameters['offset']!);
          return _json(
            _page(
              List.generate(200, (i) => _journey(off + i)),
              total: 99999,
              offset: off,
              hasMore: true,
            ),
          );
        }),
      );
      final o = await svc.fetchOverview(_vin, DrivePeriod.year, DateTime(2026));
      expect(calls, 10);
      expect(calls, lessThanOrEqualTo(DriveHistoryConfig.maxPages));
      expect(o.journeys.length, DriveHistoryConfig.maxRecords);
      expect(o.truncated, isTrue);
      expect(o.driveCountIsPartial, isTrue);
    });

    test('küçük sayfalarda 12 sayfa sınırı', () async {
      var calls = 0;
      final svc = DriveHistoryService(
        _api((req) async {
          calls++;
          final off = int.parse(req.url.queryParameters['offset']!);
          return _json(
            _page([_journey(off)], total: 500, offset: off, hasMore: true),
          );
        }),
      );
      final o = await svc.fetchOverview(_vin, DrivePeriod.year, DateTime(2026));
      expect(calls, 12);
      expect(o.truncated, isTrue);
    });

    test('boş sayfa has_more=true olsa da döngü durur', () async {
      var calls = 0;
      final svc = DriveHistoryService(
        _api((req) async {
          calls++;
          return _json(_page([], total: 5, offset: 0, hasMore: true));
        }),
      );
      final o = await svc.fetchOverview(
        _vin,
        DrivePeriod.month,
        DateTime(2026, 12),
      );
      expect(calls, 1);
      expect(o.isEmpty, isTrue);
    });

    test('0 kayıtlı dönem hata değil, boş özet', () async {
      final svc = DriveHistoryService(
        _api(
          (req) async => _json(
            _page(
              [],
              total: 0,
              offset: 0,
              hasMore: false,
              summary: {'journey_count': 0, 'total_km': 0},
            ),
          ),
        ),
      );
      final o = await svc.fetchOverview(_vin, DrivePeriod.year, DateTime(2025));
      expect(o.isEmpty, isTrue);
      expect(o.journeyTotal, 0);
      expect(o.driveCount, 0);
    });

    test('HTTP 400 → ApiHttpException; mesajda VIN yok', () async {
      final svc = DriveHistoryService(
        _api((req) async => _json({'message': 'bad $_vin'}, 400)),
      );
      await expectLater(
        svc.fetchOverview(_vin, DrivePeriod.week, DateTime(2026, 12, 21)),
        throwsA(
          isA<ApiHttpException>()
              .having((e) => e.statusCode, 'status', 400)
              .having((e) => e.toString(), 'toString', isNot(contains(_vin))),
        ),
      );
    });

    test('detay 404 → kimliksiz "bulunamadı"', () async {
      final svc = DriveHistoryService(
        _api((req) async => http.Response('', 404)),
      );
      await expectLater(
        svc.fetchDetail(_vin, _jid),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(isNot(contains(_vin)), isNot(contains('J/0001'))),
          ),
        ),
      );
    });
  });

  group('model güvenliği', () {
    test('null değerler korunur (0 yapılmaz)', () {
      final o = DriveOverview.fromPages([
        _page([_journey(1, speed: null)], total: 1, offset: 0, hasMore: false),
      ]);
      expect(o.avgSpeedKmh, isNull);
      expect(o.avgKwhPer100Km, isNull);
      expect(o.avgEconomyScore, 81.5);
      expect(o.journeys.single.avgSpeedKmh, isNull);
      expect(driveNum('abc'), isNull);
      expect(driveNum(double.nan), isNull);
      expect(driveNum('12.5'), 12.5);
    });

    test('journey_count özetten, drive_count kayıtlardan', () {
      final o = DriveOverview.fromPages([
        _page(
          [_journey(1, drives: 2), _journey(2, drives: 4), _journey(3)],
          total: 3,
          offset: 0,
          hasMore: false,
        ),
      ]);
      expect(o.journeyTotal, 3);
      expect(o.driveCount, 7);
    });

    test('il/ilçe alınır; koordinat modele girmez; kimliksiz kayıt atılır', () {
      final j = DriveJourney.fromJson(_journey(1))!;
      expect(j.start.label, 'Testilçe, Testşehir');
      expect(j.end.district, 'Varışilçe');
      expect(
        DriveJourney.fromJson({'start_ts': '2026-12-01T00:00:00Z'}),
        isNull,
      );
      expect(j.toString(), isNot(contains('TESTVIN')));
    });

    test(
      'detay: enum, şarj adımı, negatif verimlilik, kimlik/koordinat yok',
      () {
        final d = DriveDetail.fromJson({
          'vin_id': _vin,
          'journey_id': _jid,
          'prev_journey_end_lat': 1.5,
          'prev_journey_end_lon': 2.5,
          'distance_km': 88.1,
          'trip_efficiency_pct': -12.4,
          'ac_usage': 'Intense AC',
          'elevation_profile': 'Uphill',
          'elevation_base_profile': 'Flat',
          'drive_mode_profile': 'SPORT',
          'start_location': {
            'location': {'city': 'Testşehir', 'district': 'A'},
            'coordinates': {'lat': 1.0, 'lon': 2.0},
          },
          'journey_log': [
            {
              'type': 'drive',
              'id': 'LOGID-1',
              'soc_start_pct': 80,
              'soc_end_pct': 60,
            },
            {
              'type': 'charge',
              'id': 'LOGID-2',
              'charge_type': 'Fast',
              'soc_start_pct': 60,
              'soc_end_pct': 90,
            },
            {'type': 'drive', 'charge_type': 'Fast'},
            {'type': 'teleport'},
            'çöp',
          ],
        });
        expect(d.tripEfficiencyPct, -12.4);
        expect(acUsageLabel(d.acUsage), 'Yoğun');
        expect(elevationLabel(d.elevationProfile), 'Yokuş yukarı');
        expect(elevationLabel(d.elevationBaseProfile), 'Düz');
        expect(driveModeLabel(d.driveModeProfile), 'Spor');
        expect(driveModeLabel('ECO_X'), 'ECO_X'); // bilinmeyen → ham
        expect(acUsageLabel(null), '—');
        expect(d.log, hasLength(4));
        expect(d.log[0].type, DriveLogType.drive);
        expect(d.log[1].type, DriveLogType.charge);
        expect(chargeTypeLabel(d.log[1].chargeType), 'Hızlı');
        expect(d.log[2].chargeType, isNull); // yalnızca şarjda
        expect(d.log[3].type, DriveLogType.unknown);
        expect(d.log[3].rawType, 'teleport');
        expect(d.hasTimeline, isTrue);
        expect(d.start.label, 'A, Testşehir');
      },
    );

    test('period_km kovaları: sıralı, null korunur, etiket tarihten', () {
      final o = DriveOverview.fromPages([
        {
          ..._page([_journey(1)], total: 1, offset: 0, hasMore: false),
          'period_km': [
            {
              'period_start': '2026-02-01',
              'period_end': '2026-02-28',
              'period_label': 'February',
              'km_total': 120.5,
              'journey_count': 4,
            },
            {
              'period_start': '2026-01-01',
              'period_end': '2026-01-31',
              'period_label': 'January',
              'km_total': null,
            },
            'çöp',
          ],
        },
      ]);
      expect(o.buckets, hasLength(2));
      expect(o.buckets.first.start, DateTime(2026, 1, 1));
      expect(o.buckets.first.km, isNull);
      expect(o.buckets.last.km, 120.5);
      expect(o.buckets.last.journeyCount, 4);
      expect(o.hasChart, isTrue);
      expect(
        DriveOverview.fromPages([
          {
            ..._page([], total: 0, offset: 0, hasMore: false),
            'period_km': [
              {'km_total': 0},
            ],
          },
        ]).hasChart,
        isFalse,
      );
    });

    test('grafik ve dönem etiketleri Türkçe', () {
      final day = DriveBucket(start: DateTime(2026, 12, 23), rawLabel: 'Wed');
      expect(fmtBucketLabel(DrivePeriod.week, day, 0), 'Çar');
      expect(fmtBucketLabel(DrivePeriod.year, day, 0), 'Ara');
      expect(
        fmtBucketLabel(
          DrivePeriod.month,
          DriveBucket(
            start: DateTime(2026, 12, 29),
            end: DateTime(2026, 12, 31),
          ),
          4,
        ),
        '29–31',
      );
      expect(
        fmtBucketLabel(
          DrivePeriod.month,
          const DriveBucket(rawLabel: 'Week 5'),
          4,
        ),
        'Week 5',
      );
      expect(fmtBucketLabel(DrivePeriod.month, const DriveBucket(), 4), '5');
      expect(
        fmtPeriodLabel(
          DrivePeriod.week,
          DateTime(2026, 12, 28),
          DateTime(2027, 1, 3),
        ),
        '28 Ara 2026 – 3 Oca 2027',
      );
      expect(fmtMinutesOrDash(85), '1 sa 25 dk');
      expect(fmtMinutesOrDash(null), '—');
    });

    test('tek adımlı sürüşte zaman çizelgesi gereksiz', () {
      final d = DriveDetail.fromJson({
        'journey_log': [
          {'type': 'drive'},
        ],
      });
      expect(d.hasTimeline, isFalse);
    });
  });

  group('navigasyon entegrasyon kayıtları', () {
    final raw = [
      {
        'id': 'NAVID-1',
        'ownerId': 'NAVREC-1',
        'routeId': 'ROUTEID-1',
        'sourcePoint': 'ornek_kaynak',
        'routeDistance': 7.717,
        'averageSpeed': 33.0965,
        'startingDate': '2026-11-02T09:00:00Z',
        'arrivalDate': '2026-11-02T09:14:00Z',
        'startingPoint': {
          'weather': {
            'temperature': 14,
            'temperatureType': 'Celsius',
            'status': 'Açık',
          },
          'geoLocation': {'latitude': 1.23, 'longitude': 4.56},
          'address': {
            'label': 'Test Sok. 1',
            'city': 'Testşehir',
            'county': 'Testilçe',
          },
        },
        'arrivalPoint': {
          'address': {
            'label': 'Örnek Cad. 2',
            'city': 'Testşehir',
            'district': 'B',
          },
        },
        'waypoints': [{}, {}],
      },
      {'startingDate': '2026-12-01T09:00:00Z'},
      'çöp',
    ];

    test('ayrıştırma: güvenli alanlar, en yeni önce', () {
      final list = NavJourney.listFromJson(raw);
      expect(list, hasLength(2));
      final j = list[1];
      expect(list[0].startedAt!.isAfter(j.startedAt!), isTrue);
      expect(j.routeDistanceKm, 7.717);
      expect(j.averageSpeedKmh, closeTo(33.1, 0.01));
      expect(j.start.label, 'Test Sok. 1');
      expect(j.start.area, 'Testilçe, Testşehir');
      expect(j.start.temperature, 14);
      expect(j.start.weatherStatus, 'Açık');
      expect(j.waypointCount, 2);
      expect(NavJourney.listFromJson({'x': 1}), isEmpty);
    });

    test('servis: navigation host, sorgu parametresi yok', () async {
      late Uri seen;
      final svc = NavigationJourneyService(
        _api((req) async {
          seen = req.url;
          return _json(raw);
        }),
      );
      final list = await svc.fetchAll();
      expect(seen.host, Uri.parse(ApiHosts.navigation).host);
      expect(seen.path, '/v1/navigation/trips');
      expect(seen.query, isEmpty);
      expect(list, hasLength(2));
    });
  });
}
