/// go_router yapılandırması: kimlik durumuna göre yönlendirme.
///
///  * `unknown`  → /splash (saklı oturum yükleniyor)
///  * giriş yok / giriş sürüyor / hata → /login
///  * `authenticated` → /login, /splash yerine /vehicles; araç seçilmeden
///    araç alt sayfalarına gidilemez.
library;

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoPage;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../auth/auth_controller.dart';
import '../auth/auth_models.dart';
import '../ui/api_screen.dart';
import '../ui/app_shell.dart';
import '../ui/charging_screen.dart';
import '../ui/climate_screen.dart';
import '../ui/digital_key_screen.dart';
import '../ui/driving_insights_screen.dart';
import '../ui/login_screen.dart';
import '../ui/more_screen.dart';
import '../ui/notifications_settings_screen.dart';
import '../ui/offline_access.dart';
import '../ui/ota_screen.dart';
import '../ui/route_share_screen.dart';
import '../ui/service_status_screen.dart';
import '../ui/settings_screen.dart';
import '../ui/drive_log_screen.dart';
import '../ui/smart_access_screen.dart';
import '../ui/splash_screen.dart';
import '../ui/support_tickets_screen.dart';
import '../ui/ui_providers.dart';
import '../ui/vehicle_detail_screen.dart';
import '../ui/vehicles_screen.dart';
import '../ui/watch_screen.dart';

/// Rota yolları.
class AppRoutes {
  AppRoutes._();

  static const splash = '/splash';
  static const login = '/login';
  static const vehicles = '/vehicles';

  /// Araç değiştirme (listeyi otomatik seçim yapmadan açar).
  static const switchVehicle = '/vehicles?degistir=1';
  static const vehicle = '/vehicle';
  static const ota = '/vehicle/ota';
  static const climate = '/vehicle/climate';
  static const charging = '/vehicle/charging';
  static const route = '/vehicle/route';
  static const smartAccess = '/vehicle/smart-access';
  static const digitalKey = '/vehicle/digital-key';
  static const driveLog = '/vehicle/drive-log';
  static const drivingInsights = '/vehicle/driving-insights';
  static const serviceStatus = '/vehicle/service-status';
  static const watch = '/vehicle/watch';
  static const more = '/vehicle/more';
  static const supportTickets = '/support';
  static const settings = '/settings';
  static const notifications = '/settings/notifications';

  /// API dosyası; giriş yapmadan da açılır (giriş için gereklidir).
  static const api = '/api';
}

/// Kimlik/araç seçimi değiştiğinde yönlendirmeyi yeniden değerlendirtir.
class _RouterRefresh extends ChangeNotifier {
  void poke() => notifyListeners();
}

/// Saf yönlendirme kararı (test edilebilir). `null` = yönlendirme yok.
String? decideRedirect({
  required AuthStatus status,
  required String location,
  required bool hasSelectedVehicle,
}) {
  switch (status) {
    case AuthStatus.unknown:
      return location == AppRoutes.splash ? null : AppRoutes.splash;
    case AuthStatus.authenticated:
      if (location == AppRoutes.login || location == AppRoutes.splash) {
        return AppRoutes.vehicles;
      }
      final inVehicle =
          location == AppRoutes.vehicle ||
          location.startsWith('${AppRoutes.vehicle}/');
      if (inVehicle && !hasSelectedVehicle) return AppRoutes.vehicles;
      return null;
    case AuthStatus.unauthenticated:
    case AuthStatus.authenticating:
    case AuthStatus.error:
      return location == AppRoutes.login || location == AppRoutes.api
          ? null
          : AppRoutes.login;
  }
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final refresh = _RouterRefresh();
  ref.listen<AuthState>(authControllerProvider, (_, next) {
    // Oturum kapanınca araç seçimi de kapanır; sonraki hesaba taşınmaz.
    if (next.status == AuthStatus.unauthenticated) {
      ref.read(selectedVehicleProvider.notifier).state = null;
      // İnternetsiz kullanım için saklananlar da silinir.
      unawaited(ref.read(offlineVaultProvider).clear());
    }
    refresh.poke();
  });
  ref.listen(selectedVehicleProvider, (_, _) => refresh.poke());
  ref.onDispose(refresh.dispose);

  // iOS hissi: üst düzey akış ekranları geçişsiz, alt sayfalar Cupertino
  // geçişiyle (kenardan kaydırarak geri dahil) açılır.
  Page<void> flat(GoRouterState state, Widget child) =>
      NoTransitionPage<void>(key: state.pageKey, child: child);
  Page<void> push(GoRouterState state, Widget child) =>
      CupertinoPage<void>(key: state.pageKey, child: child);

  final root = GlobalKey<NavigatorState>();
  final router = GoRouter(
    navigatorKey: root,
    initialLocation: AppRoutes.splash,
    refreshListenable: refresh,
    redirect: (context, state) => decideRedirect(
      status: ref.read(authControllerProvider).status,
      location: state.matchedLocation,
      hasSelectedVehicle: ref.read(selectedVehicleProvider) != null,
    ),
    routes: [
      GoRoute(
        path: AppRoutes.splash,
        pageBuilder: (_, s) => flat(s, const SplashScreen()),
      ),
      GoRoute(
        path: AppRoutes.login,
        pageBuilder: (_, s) => flat(s, const LoginScreen()),
      ),
      GoRoute(
        path: AppRoutes.api,
        pageBuilder: (_, s) => push(s, const ApiScreen()),
      ),
      GoRoute(
        path: AppRoutes.supportTickets,
        pageBuilder: (_, s) => push(s, const SupportTicketsScreen()),
      ),
      GoRoute(
        path: AppRoutes.vehicles,
        pageBuilder: (_, s) {
          final manual = s.uri.queryParameters.containsKey('degistir');
          final screen = VehiclesScreen(manual: manual);
          return manual ? push(s, screen) : flat(s, screen);
        },
      ),
      // Alt menü: her sekme kendi durumunu korur. Alt sayfalar menünün üstünde
      // (kök gezginde) açılır.
      StatefulShellRoute.indexedStack(
        pageBuilder: (_, s, shell) => flat(s, AppShell(shell: shell)),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.vehicle,
                pageBuilder: (_, s) => flat(s, const VehicleDetailScreen()),
                routes: [
                  GoRoute(
                    path: 'ota',
                    parentNavigatorKey: root,
                    pageBuilder: (_, s) => push(s, const OtaScreen()),
                  ),
                  GoRoute(
                    path: 'climate',
                    parentNavigatorKey: root,
                    pageBuilder: (_, s) => push(s, const ClimateScreen()),
                  ),
                  GoRoute(
                    path: 'smart-access',
                    parentNavigatorKey: root,
                    pageBuilder: (_, s) => push(s, const SmartAccessScreen()),
                  ),
                  GoRoute(
                    path: 'digital-key',
                    parentNavigatorKey: root,
                    pageBuilder: (_, s) => push(s, const DigitalKeyScreen()),
                  ),
                  GoRoute(
                    path: 'driving-insights',
                    parentNavigatorKey: root,
                    pageBuilder: (_, s) =>
                        push(s, const DrivingInsightsScreen()),
                  ),
                  GoRoute(
                    path: 'service-status',
                    parentNavigatorKey: root,
                    pageBuilder: (_, s) => push(s, const ServiceStatusScreen()),
                  ),
                  GoRoute(
                    path: 'watch',
                    parentNavigatorKey: root,
                    pageBuilder: (_, s) => push(s, const WatchScreen()),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.charging,
                pageBuilder: (_, s) => flat(s, const ChargingScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.route,
                pageBuilder: (_, s) => flat(s, const RouteShareScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.driveLog,
                pageBuilder: (_, s) => flat(s, const DriveLogScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.more,
                pageBuilder: (_, s) => flat(s, const MoreScreen()),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.settings,
        pageBuilder: (_, s) => push(s, const SettingsScreen()),
        routes: [
          GoRoute(
            path: 'notifications',
            pageBuilder: (_, s) => push(s, const NotificationsSettingsScreen()),
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
