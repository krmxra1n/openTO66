// Servis durumu ekranı — sahte provider, sentetik veri.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/service_cards.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/service_status_providers.dart';
import 'package:opento66/src/ui/service_status_screen.dart';
import 'package:opento66/src/ui/ui_providers.dart';

const _vin = 'TESTVIN0000000001';
final _vehicle = VinEntry(vin: _vin, name: 'Test aracı');

final _cards = ServiceCards.fromJson({
  'vin': _vin,
  'lastUpdatedDate': '2026-12-23T10:00:00Z',
  'datas': [
    {
      'workOrderId': 'WO-SECRET-1',
      'status': 'WORK_ORDER_OPENED',
      'currentStatus': 'WORK_ORDER_OPENED',
      'statusUpdatedAt': '2026-12-23T09:30:00Z',
      'completedOfferedReqCount': 1,
      'totalOfferedReqCount': 2,
      'offeredRequests': [
        {'description': 'Açık işlem bir', 'isCompleted': true},
        {'description': 'Açık işlem iki', 'isCompleted': false},
      ],
    },
    {
      'workOrderId': 'WO-SECRET-2',
      'status': 'DELIVERED',
      'currentStatus': 'DONE',
      'statusUpdatedAt': '2026-12-03T13:00:00Z',
      'completedOfferedReqCount': 1,
      'totalOfferedReqCount': 1,
      'offeredRequests': [
        {'description': 'Tamamlanan işlem', 'isCompleted': true},
      ],
    },
  ],
});

Widget _app(ServiceCards data) => ProviderScope(
  overrides: [
    selectedVehicleProvider.overrideWith((ref) => _vehicle),
    serviceStatusProvider.overrideWith((ref) async => data),
  ],
  child: MaterialApp(
    theme: AppTheme.light(),
    home: const ServiceStatusScreen(),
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
  testWidgets('açık işlem ve servis geçmişi durumlarıyla görünür', (t) async {
    t.view.physicalSize = const Size(430, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(_cards));
    await _settle(t);

    expect(find.text('Servis durumu'), findsOneWidget);
    expect(find.text('Açık işlem'), findsOneWidget);
    expect(find.text('Tamamlanan'), findsOneWidget);
    expect(find.text('Devam eden işlemler'), findsOneWidget);
    expect(find.text('Servis geçmişi'), findsOneWidget);
    expect(find.text('İş emri açıldı'), findsWidgets);
    expect(find.text('Teslim edildi'), findsOneWidget);
    expect(find.text('İşlemler 1/2'), findsOneWidget);
    expect(find.text('Açık işlem bir'), findsOneWidget);
    expect(find.text('Açık işlem iki'), findsOneWidget);
    expect(find.text('Tamamlanan işlem'), findsOneWidget);
    expect(_text(t), isNot(contains('WO-SECRET')));
    expect(_text(t), isNot(contains(_vin)));
  });

  testWidgets('kayıt yoksa açıkça söylenir', (t) async {
    t.view.physicalSize = const Size(430, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(const ServiceCards()));
    await _settle(t);
    expect(find.byKey(const Key('service_empty')), findsOneWidget);
    expect(
      find.textContaining('kayıtlı bir servis işlemi yok'),
      findsOneWidget,
    );
  });
}
