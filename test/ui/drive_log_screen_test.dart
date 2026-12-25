// Sürüş günlüğü widget testleri — sahte servisler (ağ YOK), sentetik veri.

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/charging/charging_providers.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/drive_insights.dart';
import 'package:opento66/src/cloud/drive_models.dart';
import 'package:opento66/src/cloud/drive_service.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/drive_log_screen.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/widgets/glass_circle_button.dart';

const _vinA = 'TESTVIN0000000001';
const _vinB = 'TESTVIN0000000002';
final _vehicleA = VinEntry(vin: _vinA, name: 'Test A');
final _vehicleB = VinEntry(vin: _vinB, name: 'Test B');

/// Pazartesi.
final DateTime _now = DateTime(2026, 12, 21, 10);

String _d(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Map<String, dynamic> _rawJourney(int i, {int drives = 1}) => {
  'journey_id': 'TESTVIN0000000001-JOURNEY-$i',
  'start_ts': '2026-12-${(20 - i).toString().padLeft(2, '0')}T08:00:00Z',
  'end_ts': '2026-12-${(20 - i).toString().padLeft(2, '0')}T08:40:00Z',
  'drive_count': drives,
  'total_distance_km': 25.5,
  'total_kwh_consumed': 4.2,
  'duration_min': 40,
  'avg_speed_kmh': null,
  'avg_kwh_per_100km': 16.4,
  'end_soc_pct': 55,
  'journey_score': 77,
  'start_location': {
    'location': {'city': 'Testşehir', 'district': 'Başilçe'},
    'coordinates': {'lat': 1.234567, 'lon': 7.654321},
  },
  'end_location': {
    'location': {'city': 'Testşehir', 'district': 'Sonilçe'},
    'coordinates': {'lat': 1.111111, 'lon': 2.222222},
  },
};

DriveOverview _overview(DrivePeriod p, DateTime anchor, List<int> drives) =>
    DriveOverview.fromPages([
      {
        'from': _d(p.start(anchor)),
        'to': _d(p.end(anchor)),
        'summary': {
          'journey_count': drives.length,
          'total_km': 25.5 * drives.length,
          'total_duration_min': 40 * drives.length,
          'avg_speed_kmh': null,
          'avg_economy_score': 77,
          'avg_kwh_per_100km': 16.4,
        },
        'period_km': [
          {
            'period_start': '2026-12-01',
            'period_end': '2026-12-07',
            'period_label': 'Week 1',
            'km_total': 10,
            'journey_count': 1,
          },
          {
            'period_start': '2026-12-08',
            'period_end': '2026-12-14',
            'period_label': 'Week 2',
            'km_total': 0,
            'journey_count': 0,
          },
          {
            'period_start': '2026-12-15',
            'period_end': '2026-12-21',
            'period_label': 'Week 3',
            'km_total': 51,
            'journey_count': 2,
          },
        ],
        'journeys': [
          for (var i = 0; i < drives.length; i++)
            _rawJourney(i, drives: drives[i]),
        ],
        'journeys_pagination': {
          'total': drives.length,
          'limit': 200,
          'offset': 0,
          'has_more': false,
        },
      },
    ]);

final _detailMulti = DriveDetail.fromJson({
  'vin_id': _vinA,
  'journey_id': 'TESTVIN0000000001-JOURNEY-0',
  'prev_journey_end_lat': 9.876543,
  'distance_km': 120.4,
  'duration_min': 95,
  'avg_speed_kmh': 76,
  'kwh_consumed': 21.3,
  'avg_kwh_per_100km': 17.7,
  'soc_start_pct': 90,
  'soc_end_pct': 30,
  'trip_efficiency_pct': -8.5,
  'ac_usage': 'Medium AC',
  'elevation_profile': 'Downhill',
  'drive_mode_profile': 'COMFORT',
  'journey_log': [
    {'type': 'drive', 'id': 'LOGID-1', 'soc_start_pct': 90, 'soc_end_pct': 20},
    {
      'type': 'charge',
      'id': 'LOGID-2',
      'charge_type': 'Fast',
      'soc_start_pct': 20,
      'soc_end_pct': 80,
    },
    {'type': 'drive', 'id': 'LOGID-3', 'soc_start_pct': 80, 'soc_end_pct': 30},
  ],
});

/// Sahte sürüş günlüğü servisi: çağrıları kaydeder; isteğe bağlı olarak
/// Completer ile bekletir.
class _FakeDrive implements DriveHistoryService {
  _FakeDrive({this.drives = const [3, 1]});

  List<int> drives;
  Object? error;
  final calls = <(String, DrivePeriod, String)>[];
  final pending = <String, Completer<DriveOverview>>{};
  bool hold = false;
  int detailCalls = 0;
  DriveDetail detail = _detailMulti;

  @override
  Future<DriveOverview> fetchOverview(
    String vin,
    DrivePeriod period,
    DateTime anchorDate,
  ) {
    calls.add((vin, period, period.anchor(anchorDate)));
    if (error != null) return Future.error(error!);
    if (hold) {
      final c = Completer<DriveOverview>();
      pending[vin] = c;
      return c.future;
    }
    return Future.value(_overview(period, anchorDate, drives));
  }

  @override
  Future<DriveDetail> fetchDetail(String vin, String journeyId) async {
    detailCalls++;
    return detail;
  }

  @override
  Future<DriveInsights> fetchInsights(String vin) async =>
      DriveInsights.fromJson(const {});
}

class _FakeNav implements NavigationJourneyService {
  int calls = 0;

  @override
  Future<List<NavJourney>> fetchAll() async {
    calls++;
    return NavJourney.listFromJson([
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
          'weather': {'temperature': 14, 'status': 'Açık'},
          'geoLocation': {'latitude': 4.444444, 'longitude': 5.555555},
          'address': {
            'label': 'Örnek Sok.',
            'city': 'Testşehir',
            'district': 'X',
          },
        },
        'arrivalPoint': {
          'address': {
            'label': 'Deneme Cad.',
            'city': 'Testşehir',
            'district': 'Y',
          },
        },
        'waypoints': [{}],
      },
    ]);
  }
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(430, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

List<Override> _ov(_FakeDrive drive, _FakeNav nav, {VinEntry? vehicle}) => [
  tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
  selectedVehicleProvider.overrideWith((ref) => vehicle ?? _vehicleA),
  clockProvider.overrideWithValue(() => _now),
  driveHistoryServiceProvider.overrideWithValue(drive),
  navigationJourneyServiceProvider.overrideWithValue(nav),
];

Widget _app(List<Override> overrides) => ProviderScope(
  overrides: overrides,
  child: MaterialApp(theme: AppTheme.light(), home: const DriveLogScreen()),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Ekrandaki tüm görünür metin.
String _allText(WidgetTester tester) => tester
    .widgetList<RichText>(find.byType(RichText))
    .map((r) => r.text.toPlainText())
    .join('\n');

void _expectNoSecrets(String text) {
  for (final secret in [
    'TESTVIN',
    'JOURNEY-',
    'LOGID',
    '1.234567',
    '1,234567',
    '7.654321',
    '9.876543',
    '4.444444',
    'NAVID',
    'NAVREC',
    'ROUTEID',
    'client_id',
    'Bearer',
  ]) {
    expect(text, isNot(contains(secret)), reason: 'sızıntı: $secret');
  }
}

void main() {
  testWidgets('yükleniyor → liste, özet, rozet; VIN/kimlik/koordinat yok', (
    tester,
  ) async {
    _phone(tester);
    final logs = <String>[];
    final oldPrint = debugPrint;
    debugPrint = (m, {wrapWidth}) => logs.add(m ?? '');

    final drive = _FakeDrive()..hold = true;
    await tester.pumpWidget(_app(_ov(drive, _FakeNav())));
    await tester.pump();
    expect(find.byType(CupertinoActivityIndicator), findsWidgets);
    expect(find.text('Aralık 2026'), findsOneWidget);

    drive.pending[_vinA]!.complete(
      _overview(DrivePeriod.month, DateTime(2026, 12), [3, 1]),
    );
    await _settle(tester);
    expect(find.byKey(const Key('drive_summary')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('stat_journeys'))).data,
      '2',
    );
    expect(tester.widget<Text>(find.byKey(const Key('stat_drives'))).data, '4');
    expect(find.byKey(const ValueKey('drive_item_0')), findsOneWidget);
    expect(find.byKey(const ValueKey('drive_item_1')), findsOneWidget);
    expect(find.byKey(const Key('drive_count_badge')), findsOneWidget);
    expect(find.text('3 sürüş'), findsOneWidget);
    expect(
      find.textContaining('Başilçe, Testşehir → Sonilçe, Testşehir'),
      findsNWidgets(2),
    );
    // null ortalama hız "—"; 0 yazılmaz.
    expect(find.textContaining('— · 16,4 kWh/100 km'), findsNWidgets(2));
    // Kilometre dağılımı grafiği (period_km).
    expect(find.byKey(const Key('drive_km_chart')), findsOneWidget);
    expect(find.byKey(const Key('drive_km_bar_2')), findsOneWidget);
    expect(find.text('En yüksek: 15–21 · 51,0 km'), findsOneWidget);
    expect(find.text('Week 1'), findsNothing); // İngilizce ham etiket yok
    expect(
      tester.getSize(find.byKey(const Key('drive_km_bar_2'))).height,
      greaterThan(
        tester.getSize(find.byKey(const Key('drive_km_bar_0'))).height,
      ),
    );
    expect(drive.detailCalls, 0);
    debugPrint = oldPrint;
    _expectNoSecrets(_allText(tester));
    _expectNoSecrets(logs.join('\n'));
  });

  testWidgets('boş dönem: hata değil, bilgi notu', (tester) async {
    _phone(tester);
    final drive = _FakeDrive(drives: const []);
    await tester.pumpWidget(_app(_ov(drive, _FakeNav())));
    await _settle(tester);
    expect(find.byKey(const Key('drive_empty')), findsOneWidget);
    expect(find.byKey(const Key('drive_km_chart')), findsNothing);
    expect(find.text('Yenile'), findsNothing);
  });

  testWidgets('hata → friendlyError + Yenile (otomatik tekrar yok)', (
    tester,
  ) async {
    _phone(tester);
    final drive = _FakeDrive()
      ..error = const ApiHttpException(
        'Servis hatası (HTTP 400).',
        statusCode: 400,
      );
    await tester.pumpWidget(_app(_ov(drive, _FakeNav())));
    await _settle(tester);
    expect(find.text('Servis hatası (HTTP 400).'), findsOneWidget);
    expect(drive.calls, hasLength(1));
    await tester.pump(const Duration(seconds: 5));
    expect(drive.calls, hasLength(1));

    drive.error = null;
    await tester.tap(find.text('Yenile'));
    await _settle(tester);
    expect(drive.calls, hasLength(2));
    expect(find.byKey(const Key('drive_summary')), findsOneWidget);
  });

  testWidgets('çekerek yenile servisi yeniden çağırır', (tester) async {
    _phone(tester);
    final drive = _FakeDrive();
    await tester.pumpWidget(_app(_ov(drive, _FakeNav())));
    await _settle(tester);
    expect(drive.calls, hasLength(1));
    // İçgörü bağlantısı eklendikten sonra gövde uzadı; yenileme hareketini
    // etkileşimli satırların üstünden değil, listenin üst bölgesinden başlat.
    await tester.dragFrom(
      tester.getTopLeft(find.byType(CustomScrollView)) + const Offset(215, 320),
      const Offset(0, 300),
      touchSlopY: 0,
    );
    await tester.pump();
    await _settle(tester);
    expect(drive.calls.length, greaterThanOrEqualTo(2));
  });

  testWidgets('Hafta → Ay → Yıl ve önceki/sonraki dönem', (tester) async {
    _phone(tester);
    final drive = _FakeDrive();
    await tester.pumpWidget(_app(_ov(drive, _FakeNav())));
    await _settle(tester);
    String label() =>
        tester.widget<Text>(find.byKey(const Key('drive_period_label'))).data!;
    expect(label(), 'Aralık 2026');

    await tester.tap(find.text('Hafta'));
    await _settle(tester);
    expect(drive.calls.last, (_vinA, DrivePeriod.week, '2026-12-21'));
    expect(label(), '21–27 Ara 2026');

    await tester.tap(find.byKey(const Key('drive_period_prev')));
    await _settle(tester);
    expect(drive.calls.last, (_vinA, DrivePeriod.week, '2026-12-14'));
    expect(label(), '14–20 Ara 2026');

    await tester.tap(find.text('Ay'));
    await _settle(tester);
    expect(drive.calls.last, (_vinA, DrivePeriod.month, '2026-12'));

    await tester.tap(find.text('Yıl'));
    await _settle(tester);
    expect(drive.calls.last, (_vinA, DrivePeriod.year, '2026'));
    expect(label(), '2026');

    // Gelecek dönem kapalı.
    final next = tester.widget<GlassCircleButton>(
      find.byKey(const Key('drive_period_next')),
    );
    expect(next.onPressed, isNull);

    await tester.tap(find.byKey(const Key('drive_period_prev')));
    await _settle(tester);
    expect(drive.calls.last, (_vinA, DrivePeriod.year, '2025'));
    final next2 = tester.widget<GlassCircleButton>(
      find.byKey(const Key('drive_period_next')),
    );
    expect(next2.onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('drive_period_next')));
    await _settle(tester);
    expect(drive.calls.last, (_vinA, DrivePeriod.year, '2026'));
  });

  testWidgets(
    'detay: yalnızca dokununca yüklenir, çok adımlı zaman çizelgesi',
    (tester) async {
      _phone(tester);
      final drive = _FakeDrive();
      await tester.pumpWidget(_app(_ov(drive, _FakeNav())));
      await _settle(tester);
      expect(drive.detailCalls, 0);

      await tester.tap(find.byKey(const ValueKey('drive_item_0')));
      await _settle(tester);
      expect(drive.detailCalls, 1);
      expect(find.byKey(const Key('drive_detail_sheet')), findsOneWidget);
      expect(find.byKey(const Key('drive_timeline')), findsOneWidget);
      expect(find.text('Şarj · Hızlı'), findsOneWidget);
      expect(find.byKey(const Key('drive_log_2')), findsOneWidget);
      expect(find.text('%-8,5'), findsOneWidget); // negatif ham değer
      expect(find.text('Orta'), findsOneWidget);
      expect(find.text('Yokuş aşağı'), findsOneWidget);
      expect(find.text('Konfor'), findsOneWidget);
      _expectNoSecrets(_allText(tester));
    },
  );

  testWidgets('tek adımlı sürüşte zaman çizelgesi gizli', (tester) async {
    _phone(tester);
    final drive = _FakeDrive()
      ..detail = DriveDetail.fromJson({
        'distance_km': 5,
        'journey_log': [
          {'type': 'drive'},
        ],
      });
    await tester.pumpWidget(_app(_ov(drive, _FakeNav())));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('drive_item_1')));
    await _settle(tester);
    expect(find.byKey(const Key('drive_detail_sheet')), findsOneWidget);
    expect(find.byKey(const Key('drive_timeline')), findsNothing);
  });

  testWidgets('araç değişince detay kapanır ve yeni VIN yüklenir', (
    tester,
  ) async {
    _phone(tester);
    final drive = _FakeDrive();
    await tester.pumpWidget(_app(_ov(drive, _FakeNav())));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('drive_item_0')));
    await _settle(tester);
    expect(find.byKey(const Key('drive_detail_sheet')), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DriveLogScreen)),
    );
    container.read(selectedVehicleProvider.notifier).state = _vehicleB;
    await _settle(tester);
    expect(find.byKey(const Key('drive_detail_sheet')), findsNothing);
    expect(drive.calls.last.$1, _vinB);
  });

  testWidgets('eski aracın geç gelen cevabı yenisini ezmez', (tester) async {
    _phone(tester);
    final drive = _FakeDrive()..hold = true;
    await tester.pumpWidget(_app(_ov(drive, _FakeNav())));
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DriveLogScreen)),
    );
    container.read(selectedVehicleProvider.notifier).state = _vehicleB;
    await tester.pump();
    expect(drive.pending.keys, containsAll([_vinA, _vinB]));

    drive.pending[_vinB]!.complete(
      _overview(DrivePeriod.month, DateTime(2026, 12), [1, 1, 1, 1, 1]),
    );
    await _settle(tester);
    drive.pending[_vinA]!.complete(
      _overview(DrivePeriod.month, DateTime(2026, 12), [2]),
    );
    await _settle(tester);
    expect(
      tester.widget<Text>(find.byKey(const Key('stat_journeys'))).data,
      '5',
    );
  });

  testWidgets('navigasyon sekmesi tembel yüklenir, uyarı gösterir', (
    tester,
  ) async {
    _phone(tester);
    final nav = _FakeNav();
    await tester.pumpWidget(_app(_ov(_FakeDrive(), nav)));
    await _settle(tester);
    expect(nav.calls, 0);
    expect(find.byKey(const Key('nav_scope_note')), findsNothing);

    await tester.tap(find.text('Navigasyon kayıtları'));
    await _settle(tester);
    expect(nav.calls, 1);
    expect(find.byKey(const Key('nav_scope_note')), findsOneWidget);
    expect(find.textContaining('tüm sürüşler değil'), findsOneWidget);
    expect(find.byKey(const ValueKey('nav_item_0')), findsOneWidget);
    expect(find.text('Örnek Sok. → Deneme Cad.'), findsOneWidget);
    expect(find.textContaining('1 ara durak'), findsOneWidget);
    // Sürüş günlüğü kartları bu sekmede yok (listeler birleştirilmez).
    expect(find.byKey(const ValueKey('drive_item_0')), findsNothing);
    _expectNoSecrets(_allText(tester));
  });
}
