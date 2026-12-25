// Kaynak/yapılandırma taramaları: widget katmanında hassas veri, ağ, komut ve
// yasaklı sözcük YOK; native taraflar Dart anahtarları/kimlikleriyle uyumlu;
// Android/iOS dosyaları yerinde.

import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/home_widget/app_group.dart';
import 'package:opento66/src/home_widget/widget_bridge.dart';
import 'package:opento66/src/home_widget/widget_launch.dart';
import 'package:opento66/src/home_widget/widget_snapshot.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/settings_screen.dart';
import 'package:opento66/src/ui/ui_providers.dart';

const _kt = 'android/app/src/main/kotlin/dev/opento66/app';
const _res = 'android/app/src/main/res';

List<File> _files(String dir, bool Function(String) test) => [
  for (final e in Directory(dir).listSync(recursive: true))
    if (e is File && test(e.path.replaceAll('\\', '/'))) e,
];

String _read(String p) => File(p).readAsStringSync();

/// Yorumları ayıklar: güvenlik notları ("VIN yok") taramayı tetiklemesin.
String _code(String p) =>
    _read(p)
        .replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '')
        .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
        .replaceAll(RegExp(r'(^|\s)//.*$', multiLine: true), '');

/// Widget'a ait tüm kaynaklar (Dart + Kotlin + Swift + XML + plist).
List<File> _widgetSources() => [
  ..._files('lib/src/home_widget', (p) => p.endsWith('.dart')),
  ..._files(_kt, (p) => p.contains(RegExp(r'/openTO66\w*Widget\w*\.kt$'))),
  ..._files(_res, (p) => p.contains('/tw_') && p.endsWith('.xml')),
  ..._files('ios/OpenTo66Widget', (p) => !p.endsWith('.png')),
  File('ios/Runner/Runner.entitlements'),
];

const _extraKeys = [
  WidgetKeys.energy,
  WidgetKeys.inside,
  WidgetKeys.outside,
  WidgetKeys.tireFrontLeft,
  WidgetKeys.tireFrontRight,
  WidgetKeys.tireRearLeft,
  WidgetKeys.tireRearRight,
  WidgetKeys.tireUnit,
];

Set<String> _constKeys(String src, RegExp re) => {
  for (final m in re.allMatches(src)) m.group(1)!,
};

void main() {
  test('widget kaynaklarında VIN/plaka/konum/token ve yasaklı sözcük yok', () {
    final banned = RegExp(
      r'\bvin\b|\.vin\b|plate|plaka|accessToken|refreshToken|latitude|longitude|'
      r'password|secret|Stop|Durdur',
      caseSensitive: false,
    );
    for (final f in _widgetSources()) {
      final src = _code(f.path);
      final m = banned.firstMatch(src);
      expect(m, isNull, reason: '${f.path}: ${m?.group(0)}');
    }
  });

  test('widget katmanında ağ/POST/komut çağrısı ve log yok', () {
    for (final f in _files('lib/src/home_widget', (p) => p.endsWith('.dart'))) {
      final src = _read(f.path);
      for (final b in [
        'package:http',
        'HttpClient',
        'Uri.http',
        '.post(',
        'postJson',
        'SmartAccessController',
        'ClimateService',
        'RouteService',
        'sendCommand',
      ]) {
        expect(src.contains(b), isFalse, reason: '${f.path}: $b');
      }
      expect(
        RegExp(r'\bprint\(|debugPrint\(').hasMatch(src),
        isFalse,
        reason: f.path,
      );
    }
  });

  test('Kotlin anahtarları WidgetKeys ile aynı', () {
    final kt = _read('$_kt/OpenTo66WidgetData.kt');
    final keys = _constKeys(kt, RegExp(r'const val K_\w+ = "(tw_\w+)"'));
    expect(keys, isNotEmpty);
    final dartKeys = {...WidgetKeys.data, WidgetKeys.carFile};
    for (final k in keys) {
      expect(dartKeys.contains(k), isTrue, reason: 'Kotlin: $k');
    }
    // Kotlin'in okuduğu her şey yazılıyor; (model/renk/şema/carId yalnız yazılır).
    for (final k in [
      WidgetKeys.soc,
      WidgetKeys.rangeKm,
      WidgetKeys.charging,
      WidgetKeys.power,
      WidgetKeys.eta,
      WidgetKeys.remaining,
      ..._extraKeys,
      WidgetKeys.updatedMs,
      WidgetKeys.updatedText,
      WidgetKeys.carFile,
    ]) {
      expect(keys.contains(k), isTrue, reason: 'Kotlin okumuyor: $k');
    }
  });

  test('Swift anahtarları WidgetKeys ile aynı; kind ve App Group eşleşir', () {
    final sw = [
      for (final f in _files('ios/OpenTo66Widget', (p) => p.endsWith('.swift')))
        _read(f.path),
    ].join('\n');
    final keys = _constKeys(sw, RegExp(r'"(tw_\w+)"'));
    for (final k in keys) {
      expect(
        {...WidgetKeys.data, WidgetKeys.carFile}.contains(k),
        isTrue,
        reason: 'Swift: $k',
      );
    }
    for (final k in [
      WidgetKeys.soc,
      WidgetKeys.rangeKm,
      WidgetKeys.charging,
      WidgetKeys.power,
      WidgetKeys.eta,
      WidgetKeys.remaining,
      ..._extraKeys,
      WidgetKeys.updatedMs,
      WidgetKeys.updatedText,
    ]) {
      expect(keys.contains(k), isTrue, reason: 'Swift okumuyor: $k');
    }
    for (final kind in kIosWidgetKinds) {
      expect(sw.contains('"$kind"'), isTrue, reason: kind);
    }
    // Ortak alan adı tek yerden okunur; uygulama ve widget aynı kuralı izler.
    expect(sw.contains('SharedGroup.identifier'), isTrue);
    expect(sw.contains('"$kAppGroupId"'), isFalse);
    expect(
      _read(
        'ios/OpenTo66Watch/Core/Sources/OpenTo66WatchCore/Support/SharedGroup.swift',
      ).contains('"$kAppGroupId"'),
      isTrue,
    );
    expect(sw.contains('tw_car.png'), isTrue);
    for (final fam in [
      '.systemSmall',
      '.systemMedium',
      '.systemLarge',
      '.accessoryCircular',
      '.accessoryRectangular',
      '.accessoryInline',
    ]) {
      expect(sw.contains(fam), isTrue, reason: fam);
    }
    expect(sw.contains('TimelineProvider'), isTrue);
    expect(sw.contains('WidgetBundle'), isTrue);
    expect(sw.contains('homeWidget'), isTrue);
  });

  test('widget düğmelerinin hedefleri üç tarafta da aynı', () {
    final swift = _read('ios/OpenTo66Widget/OpenTo66Data.swift');
    final kotlin = _read('$_kt/OpenTo66WidgetRenderer.kt');
    final activity = _read('$_kt/MainActivity.kt');
    for (final target in ['vehicle', 'charging', 'climate', 'key', 'route']) {
      expect(parseWidgetTarget(target), isNotNull, reason: target);
      expect(swift.contains(RegExp('\\b$target\\b')), isTrue, reason: target);
      expect(kotlin.contains('= "$target"'), isTrue, reason: target);
    }
    // Android bilinmeyen hedefi yok sayar.
    expect(activity.contains('in OpenTo66WidgetRenderer.TARGETS'), isTrue);
    expect(parseWidgetTarget('unlock'), isNull);
  });

  test('iOS: entitlements ve Info.plist; widget uygulamaya gömülü', () {
    for (final p in [
      'ios/OpenTo66Widget/OpenTo66Widget.entitlements',
      'ios/Runner/Runner.entitlements',
    ]) {
      final s = _read(p);
      expect(s.contains('com.apple.security.application-groups'), isTrue);
      expect(s.contains(kAppGroupId), isTrue);
    }
    expect(
      _read('ios/OpenTo66Widget/Info.plist')
          .contains('com.apple.widgetkit-extension'),
      isTrue,
    );
    expect(
      _read('ios/Runner/Info.plist').contains('<string>opento66</string>'),
      isTrue,
    );
    expect(
      _read('ios/Runner/Info.plist').contains('dev.opento66.refresh'),
      isTrue,
    ); // bozulmadı
    final pbx = _read('ios/Runner.xcodeproj/project.pbxproj');
    expect(pbx.contains('OpenTo66Widget.appex in Embed'), isTrue);
    expect(pbx.contains('OpenTo66Face.appex in Embed'), isTrue);
    for (final f in _files('ios/OpenTo66Widget', (p) => p.endsWith('.swift'))) {
      final name = f.uri.pathSegments.last;
      expect(pbx.contains('$name in Sources'), isTrue, reason: name);
    }
  });

  test('Android: manifest kayıtları, appwidget-provider XML, önizleme', () {
    final m = _read('android/app/src/main/AndroidManifest.xml');
    for (final provider in kAndroidWidgetProviders) {
      final c = provider.split('.').last;
      expect(provider, 'dev.opento66.app.$c');
      expect(m.contains('android:name=".$c"'), isTrue, reason: c);
      expect(File('$_kt/$c.kt').existsSync(), isTrue, reason: c);
    }
    expect(m.contains('android.appwidget.provider'), isTrue);
    expect(m.contains('@xml/tw_widget_small_info'), isTrue);
    expect(m.contains('@xml/tw_widget_medium_info'), isTrue);
    expect(
      m.contains('es.antonborri.home_widget.HomeWidgetScheduledUpdateReceiver'),
      isTrue,
    );
    expect(m.contains('SCHEDULE_EXACT_ALARM'), isFalse);
    expect(m.contains('USE_EXACT_ALARM'), isFalse);
    for (final n in ['battery', 'charge', 'climate', 'tires', 'shortcuts']) {
      final x = _read('$_res/xml/tw_widget_${n}_info.xml');
      expect(x.contains('android:updatePeriodMillis="0"'), isTrue, reason: n);
      expect(x.contains('android:widgetCategory="home_screen"'), isTrue);
      expect(x.contains('android:previewImage='), isTrue, reason: n);
      expect(x.contains('android:minWidth='), isTrue);
      expect(m.contains('@xml/tw_widget_${n}_info'), isTrue, reason: n);
      expect(File('$_res/layout/tw_widget_$n.xml').existsSync(), isTrue);
    }

    for (final n in ['small', 'medium']) {
      final x = _read('$_res/xml/tw_widget_${n}_info.xml');
      expect(x.contains('android:updatePeriodMillis="0"'), isTrue, reason: n);
      expect(x.contains('android:widgetCategory="home_screen"'), isTrue);
      expect(
        x.contains('android:previewImage="@drawable/tw_preview_$n"'),
        isTrue,
      );
      expect(x.contains('android:minWidth='), isTrue);
      expect(
        File('$_res/drawable-nodpi/tw_preview_$n.png').existsSync(),
        isTrue,
      );
      expect(File('$_res/layout/tw_widget_$n.xml').existsSync(), isTrue);
    }
  });

  test('Android: açık/koyu renkler eşleşir; yeşil/turuncu/kırmızı tanımlı', () {
    final light = _constKeys(
      _read('$_res/values/tw_widget.xml'),
      RegExp(r'<color name="(tw_\w+)"'),
    );
    final dark = _constKeys(
      _read('$_res/values-night/tw_widget.xml'),
      RegExp(r'<color name="(tw_\w+)"'),
    );
    expect(light, isNotEmpty);
    expect(dark, light);
    expect(
      light.containsAll(['tw_green', 'tw_orange', 'tw_red', 'tw_track']),
      isTrue,
    );
  });

  test('Android layout: RemoteViews desteklemeyen görünüm yok', () {
    // Güvenli küme: FrameLayout, LinearLayout, TextView, ImageView (+ ProgressBar,
    // RelativeLayout, Button vb. izinli ama kullanılmıyor). <View>, ConstraintLayout,
    // CardView, ScrollView, Space, EditText vb. KULLANILMAZ.
    const allowed = {'FrameLayout', 'LinearLayout', 'TextView', 'ImageView'};
    for (final n in ['small', 'medium']) {
      final src = _read('$_res/layout/tw_widget_$n.xml');
      final tags = {
        for (final m in RegExp(r'<([A-Za-z][\w.]*)').allMatches(src))
          m.group(1)!,
      };
      expect(allowed.containsAll(tags), isTrue, reason: '$n: $tags');
    }
    final medium = _read('$_res/layout/tw_widget_medium.xml');
    for (var i = 0; i < 24; i++) {
      expect(medium.contains('@+id/tw_seg_$i"'), isTrue, reason: 'seg $i');
    }
    expect(medium.contains('@+id/tw_seg_24"'), isFalse); // 24 parça
  });

  test(
    'Android: Kotlin kanal adı Dart ile aynı, intent veri URI\'si taşımaz',
    () {
      final main = _read('$_kt/MainActivity.kt');
      expect(main.contains('"dev.opento66/widget_launch"'), isTrue);
      expect(main.contains('SmartAccessKeyPlugin()'), isTrue); // bozulmadı
      final r = _read('$_kt/OpenTo66WidgetRenderer.kt');
      expect(r.contains('FLAG_IMMUTABLE'), isTrue);
      expect(r.contains('intent.data'), isFalse);
      expect(r.contains('setData'), isFalse);
      expect(r.contains('setAlpha'), isTrue); // soluk gösterim
      expect(
        r.contains('STALE') ||
            File('$_kt/OpenTo66WidgetData.kt')
                .readAsStringSync()
                .contains('STALE_AFTER_MS'),
        isTrue,
      );
    },
  );

  test('canlı şarj servisi yalnızca bildirim + canlı takip açıkken; widget başlatmaz', () {
    final e = _read('lib/src/background/background_entry.dart');
    expect(e.contains('!out.widgetOnly'), isTrue);
    expect(e.contains('np.enabled'), isTrue);
    expect(e.contains('np.liveCharge'), isTrue);
    expect(
      _read('lib/src/background/live_charge_service.dart')
          .contains('!out.widgetOnly'),
      isTrue,
    );
  });

  testWidgets('Ayarlar: "Widget\'lar" bilgi satırı nasıl ekleneceğini söyler', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 3600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
          selectedVehicleProvider.overrideWith(
            (ref) => VinEntry(vin: 'TESTVIN0000000001', plate: '34TEST123'),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pump();
    expect(find.text("Widget'lar"), findsOneWidget);
    expect(find.byKey(const Key('widgets_info')), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.square_grid_2x2_fill), findsOneWidget);
    // Android varsayılan test platformu.
    expect(find.textContaining("Widget'lar › openTO66"), findsOneWidget);
    // Tercihlere hassas bir şey yazılmadı.
    expect(prefs.getKeys().every((k) => k.startsWith('ui.')), isTrue);
  });

  test(
    'widgetHelpText: platforma göre yönerge; "canlı" iddiası ve komut yok',
    () {
      final a = widgetHelpText(TargetPlatform.android);
      final i = widgetHelpText(TargetPlatform.iOS);
      expect(a.contains("Widget'lar › openTO66"), isTrue);
      expect(i.contains('Kilit'), isTrue);
      expect(i.contains('+'), isTrue);
      for (final t in [a, i]) {
        expect(t.toLowerCase().contains('canlı'), isFalse);
        expect(t.contains('2 saat'), isTrue);
        expect(
          t.contains('Bildirim'),
          isFalse,
        ); // widget bildirimlerden bağımsız
        expect(t.contains('Stop') || t.contains('Durdur'), isFalse);
      }
    },
  );

  test(
    'WidgetSnapshot anahtarları tw_ önekli (Kotlin/Swift yalnız bunları okur)',
    () {
      expect(
        WidgetKeys.data.every((k) => k.startsWith(WidgetKeys.prefix)),
        isTrue,
      );
      expect(kWidgetStaleAfter, const Duration(hours: 2));
    },
  );
}
