/// Saat bağlantısının telefon tarafı provider'ları.
///
/// UI ekranı bu provider'ları izler; gerçek native taşıma `watch_connectivity`
/// paketidir. Testlerde `watchTransportProvider` ve `watchControllerProvider`
/// override edilir; ağ/saat çağrısı yapılmaz.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_controller.dart';
import '../cloud/models.dart';
import '../core/api_profile.dart';
import '../ui/appearance/appearance_providers.dart';
import '../ui/climate_control.dart';
import '../ui/offline_access.dart';
import '../ui/ui_providers.dart';
import 'watch_certificate_service.dart';
import 'watch_controller.dart';
import 'watch_inbox.dart';
import 'watch_models.dart';
import 'watch_snapshot.dart';
import 'watch_transport.dart';

final watchTransportProvider = Provider<WatchTransport>((ref) {
  final transport = WatchConnectivityTransport(
    inbox: ref.watch(watchInboxProvider),
  );
  ref.onDispose(transport.dispose);
  return transport;
});

/// Saatin halkasında gösterilen araç görselinin kimliği (`suv_lacivert`).
final watchLookProvider = Provider<String>(
  (ref) =>
      '${ref.watch(carModelProvider).id}_${ref.watch(carColorProvider).id}',
);

final watchControllerProvider =
    StateNotifierProvider<WatchController, WatchState>((ref) {
      // Araç değişince saat oturumu yeni aracın bağlamıyla kurulur.
      ref.watch(selectedVehicleProvider.select((v) => v?.vin));
      final transport = ref.watch(watchTransportProvider);

      late final WatchController controller;
      Map<String, dynamic>? sentClimate;
      Map<String, dynamic> climateNow() {
        final s = ref.read(climateControlProvider);
        return sentClimate = buildWatchClimate(
          on: s.requested ?? s.reported,
          pending: s.pending,
          target: s.target,
        );
      }

      // Klima veya araç görünümü telefonda değişince saat de güncellenir. Bu
      // sağlayıcılar araç verisi istediği için oturum açılmadan dinlenmez.
      var listening = false;
      void listenForChanges() {
        if (listening) return;
        listening = true;
        ref.listen(climateControlProvider, (_, next) {
          if (next.sending) return;
          final before = sentClimate;
          final now = climateNow();
          if (!mapEquals(before, now)) unawaited(controller.sendClimate(now));
        });
        ref.listen(
          watchLookProvider,
          (_, _) => unawaited(controller.sendInitialContext()),
        );
      }

      return controller = WatchController(
        transport: transport,
        provisionCertificate: (watchPublicKeyHex) async {
          final entry = ref.read(selectedVehicleProvider);
          if (entry == null) {
            throw const WatchCertificateException('Önce bir araç seçin.');
          }
          final provisioning = ref.read(
            provisioningControllerProvider.notifier,
          );
          final displayName = entry.name ?? '';
          final service = WatchCertificateService(
            certificates: ref.read(certificateServiceProvider),
            ownerShortCertificateBase64: () =>
                provisioning.watchShortCertificateForSharing(watchPublicKeyHex),
            wait: (d) => Future<void>.delayed(d),
          );
          return service.provision(
            vin: entry.vin,
            watchPublicKeyHex: watchPublicKeyHex,
            vehicleName: displayName,
          );
        },
        loadSession: () async {
          final auth = ref.read(authControllerProvider.notifier);
          final access = await auth.validAccessToken();
          if (access == null) return null;
          final tokens = await ref.read(tokenStoreProvider).read();
          if (tokens == null) return null;
          final accountId = ref.read(accountIdProvider);
          if (accountId == null) return null;
          VehicleSummary? summary;
          try {
            summary = await ref.read(vehicleSummaryProvider.future);
          } catch (_) {
            // Araç verisi yoksa oturum bağlamı yine de gönderilebilir.
          }
          // Araç verisi beklenirken çıkış yapıldıysa eski oturum saate gitmez.
          if (!ref.read(authControllerProvider).isAuthenticated) return null;
          listenForChanges();
          return WatchSessionPayload(
            accountId: accountId,
            // Oturum yalnızca eşli saate gider, loglanmaz ve state'te tutulmaz.
            jwtData: tokens.toJson(),
            vehicleData: buildWatchVehicleData(
              summary,
              look: ref.read(watchLookProvider),
              climate: climateNow(),
            ),
            bluetooth: buildWatchBluetooth(ApiProfile.active?.bluetooth),
          );
        },
        refreshVehicleData: () async {
          ref.invalidate(vehicleSummaryProvider);
          ref.invalidate(climateStatusProvider);
          // Klima durumu okunamazsa saat son bildirileni gösterir.
          final climate = ref
              .read(climateStatusProvider.future)
              .timeout(const Duration(seconds: 5))
              .then<void>((_) {}, onError: (_) {});
          try {
            await ref.read(vehicleSummaryProvider.future);
          } catch (_) {
            // Hata controller tarafından kullanıcıya sade biçimde iletilir.
          }
          await climate;
        },
        applyClimate: (request) async {
          final sent = await ref
              .read(climateControlProvider.notifier)
              .request(on: request.on, target: request.target);
          return {...climateNow(), if (!sent) 'failed': true};
        },
        loadKey: () async {
          final vin = ref.read(selectedVehicleProvider)?.vin;
          final accountId = ref.read(accountIdProvider);
          if (vin == null || accountId == null) return null;
          return ref.read(offlineVaultProvider).readWatchKey(accountId, vin);
        },
        saveKey: (record) async {
          final vin = ref.read(selectedVehicleProvider)?.vin;
          final accountId = ref.read(accountIdProvider);
          if (vin == null || accountId == null) return;
          final vault = ref.read(offlineVaultProvider);
          await vault.saveWatchKey(
            accountId,
            vin,
            record,
            session: vault.session,
          );
        },
      );
    });

/// UI katmanının "Akıllı saat" ekranı için tek okuma noktası.
final watchStateProvider = Provider<WatchState>(
  (ref) => ref.watch(watchControllerProvider),
);
