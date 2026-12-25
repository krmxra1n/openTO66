// Yeni UI bileşenleri + Ayarlar kuralları (STOP yok, özellik anahtarı yok).

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/settings_screen.dart';
import 'package:opento66/src/widgets/glass_circle_button.dart';
import 'package:opento66/src/widgets/segmented_battery_bar.dart';
import 'package:opento66/src/widgets/temp_dial.dart';

Widget _host(Widget child, {List<Override> overrides = const []}) =>
    ProviderScope(
      overrides: [
        tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        ...overrides,
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        home: Scaffold(body: child),
      ),
    );

void main() {
  group('SegmentedBatteryBar', () {
    test('dolu parça sayısı', () {
      expect(SegmentedBatteryBar.filledCount(null), 0);
      expect(SegmentedBatteryBar.filledCount(0), 0);
      expect(SegmentedBatteryBar.filledCount(1), 1);
      expect(SegmentedBatteryBar.filledCount(58), 14);
      expect(SegmentedBatteryBar.filledCount(100), 24);
      expect(SegmentedBatteryBar.filledCount(250), 24);
    });

    testWidgets('24 parça çizer', (tester) async {
      await tester.pumpWidget(_host(const SegmentedBatteryBar(percent: 58)));
      final boxes = tester
          .widgetList<Container>(
            find.descendant(
              of: find.byType(SegmentedBatteryBar),
              matching: find.byType(Container),
            ),
          )
          .length;
      expect(boxes, SegmentedBatteryBar.segments);
    });
  });

  group('TempDial', () {
    testWidgets('dokunma değer üretir; pasifken üretmez', (tester) async {
      final values = <double>[];
      await tester.pumpWidget(
        _host(
          Center(
            child: TempDial(
              key: const Key('dial'),
              value: 22,
              min: 16,
              max: 30,
              onChanged: values.add,
            ),
          ),
        ),
      );
      final center = tester.getCenter(find.byKey(const Key('dial')));
      // Üst orta = yayın ortası → (16+30)/2 = 23.
      await tester.tapAt(center + const Offset(0, -100));
      expect(values, [23]);

      values.clear();
      await tester.pumpWidget(
        _host(
          const Center(
            child: TempDial(
              key: Key('dial'),
              value: 22,
              min: 16,
              max: 30,
              onChanged: null,
            ),
          ),
        ),
      );
      await tester.tapAt(center + const Offset(0, -100));
      expect(values, isEmpty);
    });
  });

  group('GlassCircleButton', () {
    testWidgets('pasifken tıklanamaz; dekoratif olan semantics\'ten çıkar', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        _host(
          Row(
            children: [
              GlassCircleButton(
                key: const Key('active'),
                icon: Icons.add,
                onPressed: () => taps++,
              ),
              const GlassCircleButton(
                key: Key('disabled'),
                icon: Icons.add,
                onPressed: null,
              ),
              const GlassCircleButton.decorative(
                key: Key('deco'),
                icon: Icons.add,
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('active')));
      await tester.tap(find.byKey(const Key('disabled')), warnIfMissed: false);
      await tester.tap(find.byKey(const Key('deco')), warnIfMissed: false);
      expect(taps, 1);
      final deco = tester.widget<GlassCircleButton>(
        find.byKey(const Key('deco')),
      );
      expect(deco.decorative, isTrue);
      expect(deco.onPressed, isNull);
    });
  });

  group('Ayarlar güvenliği', () {
    Future<void> pumpSettings(
      WidgetTester tester, {
      List<Override> overrides = const [],
    }) async {
      tester.view.physicalSize = const Size(900, 3600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _host(const SettingsScreen(), overrides: overrides),
      );
      await tester.pump();
    }

    testWidgets('"Yakınken bağlan" dokununca kapanır, yeniden açılır', (
      tester,
    ) async {
      await pumpSettings(tester);
      final row = find.byKey(const Key('auto_connect_row'));
      final button = find.descendant(
        of: row,
        matching: find.byType(CupertinoSwitch),
      );
      bool on() => tester.widget<CupertinoSwitch>(button).value;
      await tester.ensureVisible(row);
      expect(on(), isTrue);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(on(), isFalse);
      // Düğmenin dışına, satıra dokunmak da çalışır.
      await tester.tap(find.text('Yakınken bağlan'));
      await tester.pumpAndSettle();
      expect(on(), isTrue);
    });

    testWidgets('"Yakınken bağlan" dışında özellik anahtarı, deneysel bölüm '
        'yok', (tester) async {
      await pumpSettings(tester);
      expect(find.byType(CupertinoSwitch), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
      expect(find.textContaining('Deneysel'), findsNothing);
    });

    testWidgets('ekranda Stop / Durdur metni yok', (tester) async {
      await pumpSettings(tester);
      expect(find.textContaining('Stop'), findsNothing);
      expect(find.textContaining('Durdur'), findsNothing);
      expect(find.textContaining('durdur'), findsNothing);
    });
  });
}
