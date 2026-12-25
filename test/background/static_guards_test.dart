// Kaynak/yapılandırma taramaları: yalnızca GET, komut yok, exact alarm yok,
// gerekli native izin ve tanımlar yerinde, hassas veri sızıntı desenleri yok.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

List<File> dartFiles(String dir) => [
  for (final e in Directory(dir).listSync(recursive: true))
    if (e is File && e.path.endsWith('.dart')) e,
];

void main() {
  final files = [
    ...dartFiles('lib/src/background'),
    ...dartFiles('lib/src/notifications'),
    File('lib/src/ui/notifications_settings_screen.dart'),
    File('lib/src/ui/monitor_lifecycle_host.dart'),
  ];

  test('arka plan/bildirim kodu yalnızca GET: POST/komut çağrısı yok', () {
    final banned = [
      'postJson',
      '.post(',
      'http.post',
      'sendClimate',
      'ClimateService',
      'RouteService',
      'SmartAccessController',
      'sendCommand',
      'StopCharge',
      'stopCharging',
    ];
    for (final f in files) {
      final src = f.readAsStringSync();
      for (final b in banned) {
        expect(src.contains(b), isFalse, reason: '${f.path}: $b');
      }
    }
  });

  test('bildirim/log çağrılarında VIN/token değişkeni yok', () {
    for (final f in files) {
      final src = f.readAsStringSync();
      expect(
        RegExp(r'print\(|debugPrint\(|log\(').hasMatch(src),
        isFalse,
        reason: '${f.path}: log çağrısı',
      );
      // Bildirim metni kuran dosyalar VIN/plaka alanlarına dokunmaz.
      if (f.path.contains('notification_content') ||
          f.path.contains('notifier')) {
        expect(src.contains('.vin'), isFalse, reason: f.path);
        expect(src.contains('plate'), isFalse, reason: f.path);
        expect(src.contains('accessToken'), isFalse, reason: f.path);
      }
    }
  });

  test('Android manifest: izinler, servis, ikon; exact alarm YOK', () {
    final m = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    for (final p in [
      'POST_NOTIFICATIONS',
      'FOREGROUND_SERVICE"',
      'FOREGROUND_SERVICE_DATA_SYNC',
      'RECEIVE_BOOT_COMPLETED',
    ]) {
      expect(m.contains('android.permission.$p'), isTrue, reason: p);
    }
    expect(m.contains('SCHEDULE_EXACT_ALARM'), isFalse);
    expect(m.contains('USE_EXACT_ALARM'), isFalse);
    expect(
      m.contains(
        'com.pravera.flutter_foreground_task.service.ForegroundService',
      ),
      isTrue,
    );
    expect(m.contains('android:foregroundServiceType="dataSync"'), isTrue);
    expect(m.contains('@drawable/ic_stat_bolt'), isTrue);
    // Mevcut girişler bozulmadı.
    expect(m.contains('flutter_web_auth_2.CallbackActivity'), isTrue);
    expect(m.contains('BLUETOOTH_CONNECT'), isTrue);
    expect(
      File('android/app/src/main/res/drawable/ic_stat_bolt.xml').existsSync(),
      isTrue,
    );
  });

  test('iOS: BGTask kimliği Info.plist, AppDelegate ve Dart\'ta aynı', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist.contains('BGTaskSchedulerPermittedIdentifiers'), isTrue);
    expect(plist.contains('dev.opento66.refresh'), isTrue);
    expect(plist.contains('<string>fetch</string>'), isTrue);
    expect(plist.contains('<string>processing</string>'), isTrue);
    final del = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect(del.contains('dev.opento66.refresh'), isTrue);
    expect(del.contains('SmartAccessKeyPlugin.register'), isTrue); // bozulmadı
    final entry = File('lib/src/background/background_entry.dart')
        .readAsStringSync();
    expect(entry.contains("'dev.opento66.refresh'"), isTrue);
  });

  test('izinsiz ilk açılış: başlatma izin istemez, izin yalnızca butonda', () {
    final n = File('lib/src/notifications/notifier.dart').readAsStringSync();
    expect(n.contains('requestAlertPermission: false'), isTrue);
    expect(n.contains('requestSoundPermission: false'), isTrue);
    expect(n.contains('requestBadgePermission: false'), isTrue);
    // requestPermission() yalnızca NotificationSetup.enable() içinden çağrılır.
    for (final f in [...dartFiles('lib')]) {
      if (f.path.endsWith('notifier.dart')) continue;
      final src = f.readAsStringSync();
      if (src.contains('.requestPermission(')) {
        expect(
          f.path.endsWith('notification_providers.dart'),
          isTrue,
          reason: f.path,
        );
      }
    }
  });
}
