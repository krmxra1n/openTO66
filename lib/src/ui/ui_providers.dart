/// UI katmanı provider'ları (seçili araç, özetler, BLE akışları, provisioning).
///
/// Modül provider'larını (auth/cloud/ble) DEĞİŞTİRMEZ; yalnızca bunların
/// üzerine UI'ya özel türetilmiş durum ekler.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_controller.dart';
import '../auth/jwt.dart';
import '../ble/ble.dart';
import '../ble/smart_access_providers.dart';
import '../cloud/cloud_providers.dart';
import '../cloud/models.dart';
import '../cloud/vin_service.dart';
import '../core/app_config.dart';
import '../core/feature_flags.dart';
import '../digitalkey/certificate_service.dart';
import '../digitalkey/provisioning_controller.dart';
import '../digitalkey/provisioning_models.dart';
import '../secure_key/secure_key_channel.dart';
import 'appearance/appearance_providers.dart' show sharedPreferencesProvider;
import 'offline_access.dart';
import 'vehicle_link.dart';

/// Kullanıcının seçtiği araç. Ham VIN yalnızca servis çağrıları için bellekte
/// tutulur; ekrana/loga ASLA yazılmaz (UI `maskVin` kullanır).
final selectedVehicleProvider = StateProvider<VinEntry?>((ref) => null);

/// Son kullanılan aracı hatırlar (yalnızca geri döndürülemez anahtar; VIN
/// burada saklanmaz). Uygulama açılınca doğrudan o araca girilir. İnternetsiz
/// açılış için gereken araç kaydı ayrıca şifreli depodadır
/// (bkz. offline_access.dart).
class LastVehicle {
  const LastVehicle(this._prefs);

  final SharedPreferences? _prefs;
  static const _key = 'last_vehicle_key';

  Future<void> remember(VinEntry e) async {
    await _prefs?.setString(_key, vehicleKeyFor(e.vin));
  }

  Future<void> forget() async {
    await _prefs?.remove(_key);
  }

  /// Açılışta girilecek araç: son kullanılan, yoksa hesaptaki tek araç.
  VinEntry? pick(VinLists lists) {
    final all = [...lists.ownedVins, ...lists.friendVins];
    final key = _prefs?.getString(_key);
    for (final e in all) {
      if (key != null && vehicleKeyFor(e.vin) == key) return e;
    }
    return all.length == 1 ? all.single : null;
  }
}

final lastVehicleProvider = Provider<LastVehicle>(
  (ref) => LastVehicle(ref.watch(sharedPreferencesProvider)),
);

/// Seçili aracın özeti (batarya, menzil, lastik…).
final vehicleSummaryProvider = FutureProvider.autoDispose<VehicleSummary>((
  ref,
) {
  final entry = ref.watch(selectedVehicleProvider);
  if (entry == null) {
    throw StateError('Önce bir araç seçin.');
  }
  final offline = ref.read(offlineAccessProvider);
  return ref.read(vehicleServiceProvider).fetchSummary(entry).then((s) {
    unawaited(offline.onSummary(entry, s));
    return s;
  });
});

/// Seçili aracın iklim durumu (salt okunur gRPC).
final climateStatusProvider = FutureProvider.autoDispose<ClimateStatus>((ref) {
  final entry = ref.watch(selectedVehicleProvider);
  if (entry == null) {
    throw StateError('Önce bir araç seçin.');
  }
  return ref.read(climateServiceProvider).fetchStatus(entry.vin);
});

/// Native güvenli anahtar köprüsü.
final secureKeyChannelProvider = Provider<SecureKeyChannel>(
  (ref) => SecureKeyChannel(),
);

/// Kullanıcı kimliği (keystore alias'ı için `accountId`).
///
/// DOĞRULANMADI: `accountId`nin kaynağı kesin değildir. Burada erişim token'ının
/// `sub` talebi KULLANILIR (en iyi tahmin). Token ham olarak ASLA gösterilmez.
final accountIdProvider = Provider<String?>((ref) {
  final token = ref.watch(authControllerProvider.select((s) => s.accessToken));
  final sub = decodeJwtPayload(token)?['sub'];
  return sub is String && sub.isNotEmpty ? sub : null;
});

/// Sertifika servisi: Smart Access uçları `ApiHosts.vehicle` üzerindedir
/// (`dijital anahtar uçları`). GET'te
/// parametreler query, POST'ta JSON gövde olarak gider. Bearer token ve
/// `API dosyasındaki ek` başlığını [ApiClient] ekler (yeni başlık UYDURULMAZ).
final certificateServiceProvider = Provider<CertificateService>((ref) {
  final api = ref.read(apiClientProvider);
  return CertificateService(
    call: (method, path, {query, body}) async {
      final Object? res = method == 'GET'
          ? await api.getJson(ApiHosts.vehicle, path, query: query)
          : await api.postJson(
              ApiHosts.vehicle,
              path,
              body: body ?? const <String, dynamic>{},
              query: query,
            );
      if (res is Map<String, dynamic>) return res;
      // Kök JSON liste (örn. certificateList): içerik taşınır ama gösterilmez.
      if (res is List) {
        return <String, dynamic>{CertificateService.listKey: res};
      }
      return null;
    },
  );
});

/// Dijital anahtar provisioning denetleyicisi (seçili araç + accountId gerekir).
/// Ekran, `selectedVehicleProvider` ve `accountIdProvider` doluyken izlemelidir.
///
/// Provider BİLİNÇLİ olarak `autoDispose` DEĞİLDİR: kullanıcı anahtar sağlama
/// ekranından çıkıp geri döndüğünde adımlar, public key'ler ve sertifika
/// durumu kaybolmasın. Araç/kullanıcı değişince bağımlılıklar provider'ı
/// yeniden kurar; kullanıcı ayrıca "Sıfırla" ile durumu temizleyebilir.
final provisioningControllerProvider =
    StateNotifierProvider<ProvisioningController, ProvisioningState>((ref) {
      final entry = ref.watch(selectedVehicleProvider);
      final accountId = ref.watch(accountIdProvider);
      if (entry == null || accountId == null) {
        throw StateError(
          'Provisioning için araç seçimi ve kullanıcı kimliği gerekir.',
        );
      }
      final channel = ref.read(secureKeyChannelProvider);
      return ProvisioningController(
        isEnabled: () => ref.read(featureFlagsProvider).digitalKeyProvisioning,
        accountId: accountId,
        vin: entry.vin,
        generateKeystore: channel.generateKeystore,
        getPublicKey: channel.getPublicKey,
        signMsg: channel.signMsg,
        certificateService: ref.read(certificateServiceProvider),
        isIos: defaultTargetPlatform == TargetPlatform.iOS,
        // Eşleştirme tek yerden yürür (bkz. vehicle_link.dart): kod ekranda
        // gösterilir ve eşleşme tamamlanmadan bu adım başarılı sayılmaz.
        pairVehicle: () async {
          final link = ref.read(vehicleLinkProvider.notifier);
          if (await link.connect(setup: true)) {
            return 'Araçla eşleştirme tamamlandı.';
          }
          throw VehiclePairingException(
            ref.read(vehicleLinkProvider).error ??
                'Araçla eşleştirme tamamlanamadı.',
          );
        },
      );
    });

/// Smart Access durum akışı (mevcut değerle başlar).
final smartAccessStateProvider = StreamProvider.autoDispose<SmartAccessState>((
  ref,
) async* {
  final c = ref.watch(smartAccessControllerProvider);
  yield c.state;
  yield* c.stateStream;
});

/// İmzası doğrulanmış son CarStatus akışı.
final verifiedCarStatusProvider =
    StreamProvider.autoDispose<VerifiedCarStatus?>((ref) async* {
      final c = ref.watch(smartAccessControllerProvider);
      yield c.lastStatus;
      yield* c.statusStream;
    });
