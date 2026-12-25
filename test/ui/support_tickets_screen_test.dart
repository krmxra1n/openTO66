// Destek kayıtları ekranı — sahte provider, sentetik veri.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/support_tickets.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/support_tickets_providers.dart';
import 'package:opento66/src/ui/support_tickets_screen.dart';

final _tickets = SupportTickets.fromJson([
  {
    'createDate': '2026-12-20T10:00:00Z',
    'uuid': 'TICKET-SECRET-UUID',
    'ticketType': {'name': 'Test türü'},
    'category': {'name': 'Teslimat'},
    'subCategory': {'name': 'Durum'},
    'ticketStatus': {'shortCode': 'OPEN', 'name': 'Açık'},
    'description': 'Açık test talebi.',
  },
  {
    'createDate': '2026-01-01T10:00:00Z',
    'endDate': '2026-01-02T10:00:00Z',
    'uuid': 'TICKET-SECRET-UUID-2',
    'ticketType': {'name': 'Şarj'},
    'ticketStatus': {'shortCode': 'CLOSED', 'name': 'Kapalı'},
    'description': 'Kapanmış test talebi.',
  },
]);

Widget _app(SupportTickets data) => ProviderScope(
  overrides: [supportTicketsProvider.overrideWith((ref) async => data)],
  child: MaterialApp(
    theme: AppTheme.light(),
    home: const SupportTicketsScreen(),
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
  testWidgets('açık ve geçmiş destek talepleri listelenir, kimlikler gizli', (
    t,
  ) async {
    t.view.physicalSize = const Size(430, 2000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(_tickets));
    await _settle(t);

    expect(find.text('Destek kayıtları'), findsOneWidget);
    expect(find.text('Açık talepler'), findsOneWidget);
    expect(find.text('Geçmiş talepler'), findsOneWidget);
    expect(find.text('Açık'), findsWidgets);
    expect(find.text('Kapalı'), findsWidgets);
    expect(find.text('Test türü'), findsOneWidget);
    expect(find.text('Açık test talebi.'), findsOneWidget);
    expect(find.text('Kapanmış test talebi.'), findsOneWidget);
    expect(_text(t), isNot(contains('TICKET-SECRET')));
  });

  testWidgets('destek talebi yoksa boş mesaj', (t) async {
    t.view.physicalSize = const Size(430, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(const SupportTickets()));
    await _settle(t);
    expect(find.byKey(const Key('tickets_empty')), findsOneWidget);
  });
}
