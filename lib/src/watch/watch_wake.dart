/// Saat işleri için ekransız çalışma.
///
/// Uygulama ekran açmadan başlayabilir: saatten istek geldiğinde
/// (`ios/Runner/WatchInbox.swift`, Android'de `WatchInbox.kt`) ve arka plan
/// yenilemesinde. Arayüz yoktur; sağlayıcılar arayüzdekiyle aynı bağlantılarla
/// kurulur.
library;

import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../main.dart' show buildWiringOverrides;
import '../auth/auth_controller.dart';
import '../core/api_profile.dart';
import '../ui/appearance/appearance_providers.dart';
import '../ui/watch_sync.dart';
import 'watch_providers.dart';

/// API dosyası eklenmemişse `null`: sunucu bilinmez, oturum da kullanılamaz.
Future<ProviderContainer?> _open(List<Override> overrides) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  // Dosya, uygulama ekrandayken değişmiş olabilir; her açılışta yeniden okunur.
  await prefs.reload();
  ApiProfile.active = ApiProfileStore(prefs).load();
  if (ApiProfile.active == null) return null;
  final container = ProviderContainer(
    overrides: <Override>[
      ...buildWiringOverrides(),
      sharedPreferencesProvider.overrideWithValue(prefs),
      ...overrides,
    ],
  );
  await container.read(authControllerProvider.notifier).restore();
  return container;
}

/// Saatten gelen istekleri işler. Motoru native taraf kapatır.
Future<void> runWatchWake({List<Override> overrides = const []}) async {
  final container = await _open(overrides);
  await container?.read(watchSyncProvider).start();
}

Future<bool> _watchPaired(List<Override> overrides) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final probe = ProviderContainer(overrides: overrides);
  try {
    return (await probe.read(watchTransportProvider).getCapabilities()).paired;
  } finally {
    probe.dispose();
  }
}

/// Güncel araç verisini eşli saate yollar ki kadrandaki pil yüzdesi, iki uygulama
/// da açılmadan tazelensin. Olmazsa sonraki yenilemeye kalır.
Future<void> refreshWatchInBackground({
  List<Override> overrides = const [],
}) async {
  ProviderContainer? container;
  try {
    // Android periyodik işi saati olmayan telefonlarda da çalışır; onlarda
    // oturum açılmaz ve buluta gidilmez.
    if (defaultTargetPlatform == TargetPlatform.android &&
        !await _watchPaired(overrides)) {
      return;
    }
    container = await _open(overrides);
    // iOS arka plan yenilemesine toplam yaklaşık 30 sn verir.
    await container
        ?.read(watchSyncProvider)
        .pushOnce()
        .timeout(const Duration(seconds: 12));
  } on Object {
    // İçerik loglanmaz.
  } finally {
    container?.dispose();
  }
}
