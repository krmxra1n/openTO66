// Sürüş içgörüleri ekranı — sahte provider, sentetik veri.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/drive_insights.dart';
import 'package:opento66/src/cloud/drive_models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/driving_insights_screen.dart';
import 'package:opento66/src/ui/drive_log_providers.dart';
import 'package:opento66/src/ui/ui_providers.dart';

const _vin = 'TESTVIN0000000001';
final _vehicle = VinEntry(vin: _vin, name: 'Test aracı');

final _data = DriveInsights(
  thisMonth: const DriveInsightSummary(
    journeyCount: 20,
    distanceKm: 1000.5,
    totalKwhAdded: 150.25,
    totalConsumptionKwh: 184.5,
    economyScore: 70.5,
    monthlyAverageConsumptionKwh: 18.46,
    drivingTimeHours: 30.26,
    averageTripDurationMin: 45.5,
    airCondition: 'Intense AC',
    preferredMode: 'COMFORT',
    preferredModeRatePct: 100,
    chargingType: 'Slow',
    chargingTypeRatePct: 100,
  ),
  allTime: const DriveInsightSummary(
    journeyCount: 200,
    totalKwhAdded: 1500.5,
    economyScore: 72.5,
  ),
  comparison: const [
    InsightDelta('journey_count', 'Yolculuk sayısı', InsightDirection.lower),
    InsightDelta('economy_score', 'Ekonomi puanı', InsightDirection.higher),
  ],
  community: const [
    CommunityMetric(
      key: 'avg_consumption_per_100km',
      label: 'Ort. tüketim',
      kind: CommunityMetricKind.kwhPer100Km,
      you: 18.46,
      community: 17.42,
    ),
    CommunityMetric(
      key: 'economy_score',
      label: 'Ekonomi puanı',
      kind: CommunityMetricKind.score,
      you: 70.5,
      community: 65.25,
    ),
  ],
  lastCharge: DriveInsightLastCharge(
    startedAt: DateTime(2026, 1, 10, 13),
    endedAt: DateTime(2026, 1, 10, 15),
    durationMin: 120,
    chargeType: 'Slow',
    socStartPct: 40,
    socEndPct: 80.5,
    totalKwhAdded: 35.5,
    totalPrice: 100.25,
    currency: 'TRY',
    place: const DrivePlace(city: 'Testşehir', district: 'Testilçe'),
  ),
  lastJourney: DriveInsightLastJourney(
    startedAt: DateTime(2026, 1, 10, 11),
    endedAt: DateTime(2026, 1, 10, 11, 30),
    durationMin: 30.5,
    distanceKm: 20.5,
    avgSpeedKmh: 40.5,
    avgKwhPer100Km: 16.5,
    start: const DrivePlace(city: 'Testşehir', district: 'Bir'),
    end: const DrivePlace(city: 'Testşehir', district: 'İki'),
  ),
);

Widget _app(DriveInsights data) => ProviderScope(
  overrides: [
    selectedVehicleProvider.overrideWith((ref) => _vehicle),
    driveInsightsProvider.overrideWith((ref) async => data),
  ],
  child: MaterialApp(
    theme: AppTheme.light(),
    home: const DrivingInsightsScreen(),
  ),
);

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

String _text(WidgetTester t) => t
    .widgetList<RichText>(find.byType(RichText))
    .map((r) => r.text.toPlainText())
    .join('\n');

void main() {
  testWidgets('aylık özet, alışkanlıklar, topluluk ve son şarj görünür', (
    t,
  ) async {
    t.view.physicalSize = const Size(430, 4200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(_data));
    await _settle(t);

    expect(find.text('Sürüş içgörüleri'), findsOneWidget);
    expect(find.text('Bu ay'), findsOneWidget);
    expect(find.text('20'), findsOneWidget);
    expect(find.text('18,5 kWh/100 km'), findsOneWidget);
    expect(find.text('30,3 sa'), findsOneWidget);
    expect(find.text('Konfor · %100'), findsOneWidget);
    expect(find.text('Yoğun'), findsOneWidget);
    expect(find.text('Yavaş · %100'), findsOneWidget);
    expect(find.text('↓ Daha düşük'), findsOneWidget);
    expect(find.text('↑ Daha yüksek'), findsOneWidget);
    expect(find.text('Sen 18,5 · Topluluk 17,4'), findsOneWidget);
    expect(find.text('100,25 ₺'), findsOneWidget);
    expect(find.text('Bir, Testşehir → İki, Testşehir'), findsOneWidget);
    expect(_text(t), isNot(contains(_vin)));
    expect(_text(t), isNot(contains('SECRET')));
  });

  testWidgets('veri yoksa boş mesaj', (t) async {
    t.view.physicalSize = const Size(430, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(const DriveInsights()));
    await _settle(t);
    expect(find.byKey(const Key('insights_empty')), findsOneWidget);
    expect(find.textContaining('henüz sürüş içgörüsü yok'), findsOneWidget);
  });
}
