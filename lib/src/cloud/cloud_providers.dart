/// Bulut modülü Riverpod provider'ları.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/feature_flags.dart';
import 'api_client.dart';
import 'climate_grpc.dart';
import 'climate_service.dart';
import 'drive_service.dart';
import 'models.dart';
import 'ota_service.dart';
import 'route_service.dart';
import 'service_cards.dart';
import 'support_tickets.dart';
import 'vehicle_service.dart';
import 'vin_service.dart';

/// Erişim token'ı sağlayıcısı — PLACEHOLDER.
///
/// Auth modülüne doğrudan bağımlılık yoktur. UI/entegrasyon dalgası bunu
/// geçersiz kılar (override), örn.:
///
/// ```dart
/// cloudAccessTokenProvider.overrideWith(
///   (ref) => () => ref.read(authControllerProvider.notifier).validAccessToken(),
/// )
/// ```
///
/// Geçersiz kılınana kadar `null` döner → [ApiAuthException] (oturum yok).
final cloudAccessTokenProvider = Provider<AccessTokenProvider>(
  (ref) =>
      () async => null,
);

final apiClientProvider = Provider<ApiClient>((ref) {
  final client = ApiClient(
    tokenProvider: () => ref.read(cloudAccessTokenProvider)(),
  );
  ref.onDispose(client.close);
  return client;
});

final vinServiceProvider = Provider<VinService>(
  (ref) => VinService(ref.read(apiClientProvider)),
);

final otaServiceProvider = Provider<OtaService>(
  (ref) => OtaService(ref.read(apiClientProvider)),
);

final vehicleServiceProvider = Provider<VehicleService>(
  (ref) => VehicleService(ref.read(apiClientProvider)),
);

/// Sürüş günlüğü (salt okunur).
final driveHistoryServiceProvider = Provider<DriveHistoryService>(
  (ref) => DriveHistoryService(ref.read(apiClientProvider)),
);

/// Servis kartları / iş emri geçmişi (salt okunur).
final serviceCardsServiceProvider = Provider<ServiceCardsService>(
  (ref) => ServiceCardsService(ref.read(apiClientProvider)),
);

/// Destek talepleri (salt okunur, hesap bazlı).
final supportTicketsServiceProvider = Provider<SupportTicketsService>(
  (ref) => SupportTicketsService(ref.read(apiClientProvider)),
);

/// Eski navigasyon entegrasyon kayıtları (salt okunur, hesap bazlı).
final navigationJourneyServiceProvider = Provider<NavigationJourneyService>(
  (ref) => NavigationJourneyService(ref.read(apiClientProvider)),
);

final climateGrpcProvider = Provider<ClimateGrpcClient>((ref) {
  return ClimateGrpcClient(
    tokenProvider: () => ref.read(cloudAccessTokenProvider)(),
    readFlags: () => ref.read(featureFlagsProvider),
  );
});

final climateServiceProvider = Provider<ClimateService>(
  (ref) => ClimateService(ref.read(climateGrpcProvider)),
);

final routeServiceProvider = Provider<RouteService>((ref) {
  final service = RouteService(
    api: ref.read(apiClientProvider),
    readFlags: () => ref.read(featureFlagsProvider),
    vehicles: ref.read(vehicleServiceProvider),
  );
  ref.onDispose(service.close);
  return service;
});

/// Hesaptaki owned/friend VIN listesi (UI'da `friendVins` boşsa açıkça belirtin).
final vinListsProvider = FutureProvider.autoDispose<VinLists>(
  (ref) => ref.read(vinServiceProvider).fetchVinLists(),
);

/// OTA özeti.
final otaStatusProvider = FutureProvider.autoDispose<OtaStatus>(
  (ref) => ref.read(otaServiceProvider).fetch(),
);

/// Sunucuda kayıtlı rota (yoksa null).
final currentRouteProvider = FutureProvider.autoDispose<CompanionRoute?>(
  (ref) => ref.read(routeServiceProvider).fetchCurrent(),
);
