// Sürüş içgörüleri model/servis testleri — sentetik veri.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/drive_insights.dart';
import 'package:opento66/src/cloud/drive_models.dart';
import 'package:opento66/src/cloud/drive_service.dart';
import 'package:opento66/src/core/app_config.dart';

const _vin = 'TESTVIN0000000001';

Map<String, dynamic> _insightsJson() => {
  'vin_id': _vin,
  'this_month': {
    'journey_count': 20,
    'distance_km': 1000.5,
    'total_kwh_added': 150.25,
    'total_consumption_kwh': 184.5,
    'economy_score': 70.5,
    'monthly_average_consumption_kwh': 18.46,
    'driving_time_hours': 30.26,
    'average_trip_duration_min': 45.5,
    'air_condition': 'Intense AC',
    'preferred_mode': 'COMFORT',
    'preferred_mode_rate_pct': 100,
    'charging_type': 'Slow',
    'charging_type_rate_pct': 100,
  },
  'all_time': {
    'journey_count': 200,
    'total_kwh_added': 1500.5,
    'consumption_kwh': 1600.5,
    'economy_score': 72.5,
  },
  'comparison': {
    'journey_count': 'lower',
    'economy_score': 'higher',
    'driving_time_hours': 'equal',
  },
  'community_comparison': {
    'avg_consumption_per_100km': {'you': 18.46, 'community': 17.42},
    'total_trips': {'you': 25, 'community': 30.5},
    'monthly_charges': {'you': 8, 'community': 6.5},
    'economy_score': {'you': 70.5, 'community': 65.25},
    'total_journeys': {'you': 20, 'community': 30.5},
  },
  'last_journey': {
    'journey_id': 'TESTVIN0000000001-JOURNEY-SECRET',
    'start_time': '2026-01-10T08:00:00.000Z',
    'end_time': '2026-01-10T08:30:30.000Z',
    'duration_min': 30.5,
    'distance_km': 20.5,
    'avg_speed_kmh': 40.5,
    'avg_kwh_per_100km': 18.5,
    'start_location': {
      'location': {'city': 'Testşehir', 'district': 'Bir'},
      'coordinates': {'lat': 1.234567, 'lon': 7.654321},
    },
    'end_location': {
      'location': {'city': 'Testşehir', 'district': 'İki'},
      'coordinates': {'lat': 2.345678, 'lon': 8.765432},
    },
  },
  'last_charge': {
    'charge_id': 'CHARGE-SECRET',
    'start_time': '2026-01-10T10:00:00.000Z',
    'end_time': '2026-01-10T12:00:00.000Z',
    'duration_min': 120,
    'charge_type': 'Slow',
    'soc_start_pct': 40,
    'soc_end_pct': 80.5,
    'total_kwh_added': 35.5,
    'total_price': 100.25,
    'currency': 'TRY',
    'start_location': {
      'location': {'city': 'Testşehir', 'district': 'Üç'},
    },
  },
};

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  test('içgörüler: özet, alışkanlık, karşılaştırma ve son şarj/yolculuk', () {
    final d = DriveInsights.fromJson(_insightsJson());
    expect(d.thisMonth.journeyCount, 20);
    expect(d.thisMonth.monthlyAverageConsumptionKwh, 18.46);
    expect(d.thisMonth.preferredMode, 'COMFORT');
    expect(d.thisMonth.airCondition, 'Intense AC');
    expect(d.thisMonth.chargingType, 'Slow');
    expect(d.comparison.map((e) => e.direction), [
      InsightDirection.lower,
      InsightDirection.higher,
      InsightDirection.equal,
    ]);
    expect(d.community, hasLength(5));
    expect(d.community.first.label, 'Ort. tüketim');
    expect(d.community.first.you, 18.46);
    expect(d.community[3].community, 65.25);
    expect(d.lastCharge!.totalPrice, 100.25);
    expect(d.lastCharge!.currency, 'TRY');
    expect(d.lastCharge!.place.label, 'Üç, Testşehir');
    expect(d.lastJourney!.start.label, 'Bir, Testşehir');
    expect(d.lastJourney!.durationMin, 30.5);
    expect(d.allTime.journeyCount, 200);
    expect(d.allTime.totalKwhAdded, 1500.5);
    expect(d.toString(), isNot(contains('SECRET')));
  });

  test('boş/bozuk yanıt güvenli: null 0 yapılmaz', () {
    final d = DriveInsights.fromJson(null);
    expect(d.hasData, isFalse);
    expect(d.thisMonth.journeyCount, isNull);
    expect(d.comparison, isEmpty);
    final malformed = DriveInsights.fromJson({
      'this_month': 'x',
      'comparison': {'unknown_metric': 'higher'},
      'community_comparison': {
        'economy_score': {'you': 'n/a', 'community': null},
      },
    });
    expect(malformed.hasData, isFalse);
    expect(malformed.comparison, isEmpty);
  });

  test('insights isteği GET + doğru host/path', () async {
    late http.Request seen;
    final api = ApiClient(
      tokenProvider: () async => 'tok',
      httpClient: MockClient((req) async {
        seen = req;
        return _json(_insightsJson());
      }),
    );
    final d = await DriveHistoryService(api).fetchInsights(_vin);
    expect(seen.method, 'GET');
    expect(seen.url.host, Uri.parse(ApiHosts.vehicle).host);
    expect(seen.url.path, '/v1/drives/$_vin/insights');
    expect(seen.url.query, isEmpty);
    expect(d.thisMonth.journeyCount, 20);
  });

  test('VIN yol için kodlanır; yeni etiketler çevrilir', () {
    expect(
      DriveHistoryService.insightsPath('TEST VIN/1'),
      '/v1/drives/TEST%20VIN%2F1/insights',
    );
    expect(driveModeLabel('ECO'), 'Eko');
    expect(chargeTypeLabel('Slow'), 'Yavaş');
  });
}
