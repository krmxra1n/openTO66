/// openTO66 — bağımsız (resmi olmayan) araç istemcisi.
///
/// Modül bağlantıları (wiring) burada `ProviderScope` override'larıyla yapılır;
/// auth/cloud/ble/secure_key/digitalkey/core kaynakları DEĞİŞTİRİLMEZ.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'src/auth/auth_controller.dart';
import 'src/auth/token_endpoint.dart';
import 'src/background/scheduler.dart';
import 'src/ble/smart_access_providers.dart';
import 'src/cloud/api_client.dart';
import 'src/cloud/cloud_providers.dart';
import 'src/core/api_profile.dart';
import 'src/router/app_router.dart';
import 'src/secure_key/secure_key_channel.dart';
import 'src/theme/app_theme.dart';
import 'src/ui/appearance/appearance_providers.dart';
import 'src/ui/monitor_lifecycle_host.dart';
import 'src/ui/offline_access.dart';
import 'src/ui/ui_providers.dart';
import 'src/ui/watch_sync.dart';
import 'src/watch/watch_wake.dart';

/// Modüller arası bağlantı override'ları.
///
///  1. `cloudAccessTokenProvider` ← `AuthController.validAccessToken()`
///     (cloud modülü auth'a doğrudan bağımlı değildir; token buradan akar).
///  2. `smartAccessSignerProvider` ← `SecureKeyChannel.signMsg` (seçili araç VIN'i
///     + accountId ile). Native tarafın döndürdüğü 128 karakterlik hex, BLE'ye
///     yazılmadan ÖNCE 64 bayta hex-decode edilir.
///  3. `appCertificateProvider` ← telefon anahtarının 0x21 için kullanılan
///     sertifikası. Telefonda şifreli saklı kopya varsa hemen o verilir (araca
///     internetsiz bağlanılır) ve arkada `certificateGet` ile tazelenir; yoksa
///     sunucudan alınır. Smart Access el sıkışması bu sertifika gönderilmeden
///     tamamlanmıyor.
///
/// `samPublicKeyProvider` bilerek varsayılan (null) bırakılır: SAM anahtarı ilk
/// bağlantıda (TOFU) araçtan öğrenilir.
List<Override> buildWiringOverrides() => <Override>[
  cloudAccessTokenProvider.overrideWith(
    (ref) => () async {
      try {
        return await ref
            .read(authControllerProvider.notifier)
            .validAccessToken();
      } on TokenEndpointException catch (e) {
        // Süresi dolan token internetsiz yenilenemez; oturum açık kalır,
        // sunucu isteği ise internet hatası olarak bildirilir.
        if (e.isTemporary) {
          throw const ApiNetworkException(
            'Servise ulaşılamadı. İnternet bağlantınızı kontrol edin.',
          );
        }
        throw const ApiAuthException();
      }
    },
  ),
  smartAccessSignerProvider.overrideWith(
    (ref) => (Uint8List data) async {
      final vin = ref.read(selectedVehicleProvider)?.vin;
      final accountId = ref.read(accountIdProvider);
      if (vin == null || accountId == null) {
        throw StateError(
          'İmzalama için araç seçimi ve kullanıcı kimliği (accountId) gerekir.',
        );
      }
      final hex = await ref
          .read(secureKeyChannelProvider)
          .signMsg(data, accountId, vin);
      return SecureKeyChannel.decodeHex(hex);
    },
  ),
  appCertificateProvider.overrideWith((ref) {
    return () async {
      final vin = ref.read(selectedVehicleProvider)?.vin;
      final accountId = ref.read(accountIdProvider);
      if (vin == null || accountId == null) {
        throw StateError(
          'Dijital anahtar için araç seçimi ve kullanıcı kimliği gerekir.',
        );
      }
      return ref
          .read(appCertificateSourceProvider)
          .load(vin: vin, accountId: accountId);
    };
  }),
];

Future<void> main() => runOpenTo66();

/// [overrides] yalnızca sunucudaki uçtan uca test içindir
/// (`test_driver/saat_uyandirma.dart`).
Future<void> runOpenTo66({List<Override> overrides = const []}) async {
  WidgetsFlutterBinding.ensureInitialized();
  // UI tercihleri (tema modu, araç modeli/rengi) — hassas veri DEĞİL.
  final prefs = await SharedPreferences.getInstance();
  // Sunucu bilgileri kodda yoktur; kullanıcının eklediği API dosyasından gelir.
  ApiProfile.active = ApiProfileStore(prefs).load();
  // Arka plan izleme: eklenti başlatma izin İSTEMEZ; planlama yalnızca kullanıcı
  // Ayarlar > Bildirimler'den açtıysa yapılır (MonitorLifecycleHost).
  try {
    await const WorkmanagerScheduler().initialize();
  } on Object {
    // Platform eklentisi yoksa (masaüstü/test) uygulama yine açılır.
  }
  runApp(
    ProviderScope(
      overrides: <Override>[
        ...buildWiringOverrides(),
        sharedPreferencesProvider.overrideWithValue(prefs),
        ...overrides,
      ],
      child: const OpenTo66App(),
    ),
  );
}

/// Uygulama saatten gelen istek için ekransız açıldıysa çalışır
/// (`ios/Runner/WatchInbox.swift`, Android'de `WatchInbox.kt`). Ekran açılınca
/// kapatılır.
@pragma('vm:entry-point')
Future<void> watchWakeMain() => runWatchWake();

/// Kök uygulama: açılışta saklı oturumu yükler, router + açık/koyu tema
/// (varsayılan: sistem teması).
class OpenTo66App extends ConsumerStatefulWidget {
  const OpenTo66App({super.key});

  @override
  ConsumerState<OpenTo66App> createState() => _OpenTo66AppState();
}

class _OpenTo66AppState extends ConsumerState<OpenTo66App> {
  @override
  void initState() {
    super.initState();
    // Saklı token'ı yükle (gerekirse yeniler). Router `unknown` durumunda
    // /splash'te bekler, sonuca göre /login veya /vehicles'a yönlenir.
    // API dosyası yoksa eski oturum kullanılamaz (iOS, uygulama silinse de
    // oturumu saklar); giriş ekranı dosyayı ister.
    Future<void>.microtask(() {
      final auth = ref.read(authControllerProvider.notifier);
      return ApiProfile.active == null ? auth.logout() : auth.restore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: 'openTO66',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ref.watch(themeModeProvider),
      routerConfig: router,
      builder: (context, child) => MonitorLifecycleHost(
        child: WatchLifecycleHost(child: child ?? const SizedBox.shrink()),
      ),
    );
  }
}
