/// Dijital anahtar kurulumu: tek düğmeyle başlayan, adımları kendisi yürüten
/// akış. Tamamlanan adımlar atlanır; hata sonrası kaldığı yerden sürer.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/smart_access_providers.dart';
import '../digitalkey/app_certificate_loader.dart';
import '../digitalkey/blockers.dart';
import '../digitalkey/provisioning_controller.dart';
import '../digitalkey/provisioning_models.dart';
import '../offline/offline_vault.dart';
import 'offline_access.dart';
import 'ui_providers.dart';
import 'vehicle_link.dart';

/// Kullanıcıya gösterilen adımlar.
enum KeySetupStage { prepare, register, pair, connect }

@immutable
class KeySetupState {
  const KeySetupState({
    this.running = false,
    this.stage = KeySetupStage.prepare,
    this.done = const <KeySetupStage>{},
    this.error,
  });

  final bool running;

  /// Yürüyen (veya hata alan) adım.
  final KeySetupStage stage;
  final Set<KeySetupStage> done;
  final String? error;

  bool get finished => done.length == KeySetupStage.values.length;
  bool get started => running || done.isNotEmpty || error != null;
}

final keySetupProvider =
    StateNotifierProvider<KeySetupController, KeySetupState>((ref) {
      ref.watch(selectedVehicleProvider.select((v) => v?.vin));
      ref.watch(accountIdProvider);
      return KeySetupController(ref);
    });

/// Bu telefonda kullanılabilir dijital anahtar var mı? `null` → bilinmiyor.
final digitalKeyReadyProvider = FutureProvider.autoDispose<bool?>((ref) async {
  ref.watch(selectedVehicleProvider);
  final load = ref.watch(appCertificateProvider);
  if (load == null) return null;
  try {
    await load();
    return true;
  } on DigitalKeyMissingError {
    return false;
  } catch (_) {
    return null;
  }
});

class KeySetupController extends StateNotifier<KeySetupState> {
  KeySetupController(this._ref) : super(const KeySetupState());

  final Ref _ref;

  Future<void> run() async {
    if (state.running || state.finished) return;
    final p = _ref.read(provisioningControllerProvider.notifier);
    ProvisioningState ps() => _ref.read(provisioningControllerProvider);

    Future<bool> step(
      ProvisioningStep s,
      Future<void> Function({ProvisioningConsent consent}) call,
    ) async {
      if (ps().completedSteps.contains(s)) return true;
      // Kullanıcı "Kurulumu başlat" ile tüm akışı onayladı.
      await call(
        consent: ProvisioningConsent(
          stepConfirmed: true,
          acknowledgedBlockerIds: {
            for (final b in ps().blockers) b.id,
            BlockerIds.claimChangesOwnership,
          },
        ),
      );
      return mounted && ps().completedSteps.contains(s);
    }

    // 1) Anahtarlar (mevcutlar yeniden üretilmez).
    _enter(KeySetupStage.prepare);
    if (!await step(ProvisioningStep.generatingKey, p.generateKey) ||
        !await step(ProvisioningStep.gettingPublicKey, p.getPublicKey)) {
      return _fail(ps());
    }
    _finish(KeySetupStage.prepare);

    // 2) Sunucu kaydı (geçerli kayıt varsa aynen kullanılır).
    _enter(KeySetupStage.register);
    if (!ps().completedSteps.contains(ProvisioningStep.creatingCertificate)) {
      final adopted = await p.adoptExistingCertificate();
      if (!mounted) return;
      if (!adopted) {
        if (ps().step == ProvisioningStep.error) return _fail(ps());
        if (!await step(
              ProvisioningStep.creatingOwnerCertificate,
              p.createOwnerCertificate,
            ) ||
            !await step(ProvisioningStep.claimingOwnership, p.claimOwnership) ||
            !await step(
              ProvisioningStep.creatingCertificate,
              p.requestCertificate,
            )) {
          return _fail(ps());
        }
      }
    }
    // Sunucudan yeni alınan sertifikayı eşleştirmeden ÖNCE cihazda sakla.
    // Önceden burada eski kopya silinip sertifika bağlantı sırasında yeniden
    // indiriliyordu; o aralıkta internet kesilirse sunucuda anahtar oluşmuş
    // olmasına rağmen kurulum eşleştirme adımında kalıyordu.
    await _persistCertificate(p);
    if (!mounted) return;
    _finish(KeySetupStage.register);
    _ref.invalidate(digitalKeyReadyProvider);

    // 3-4) Eşleştirme (kod zorunlu) ve ardından güvenli bağlantı.
    _enter(KeySetupStage.pair);
    final sub = _ref.listen<VehicleLinkState>(vehicleLinkProvider, (_, s) {
      if (!mounted) return;
      if (s.phase == VehicleLinkPhase.connecting) {
        _finish(KeySetupStage.pair);
        _enter(KeySetupStage.connect);
      }
    });
    try {
      final ok = await step(ProvisioningStep.pairingVehicle, p.pairVehicle);
      if (!mounted) return;
      if (!ok) {
        final error = _ref.read(vehicleLinkProvider).error;
        state = KeySetupState(
          stage: state.stage,
          done: state.done,
          error: error,
        );
        return;
      }
      state = KeySetupState(
        stage: KeySetupStage.connect,
        done: KeySetupStage.values.toSet(),
      );
    } finally {
      sub.close();
    }
  }

  /// Süren eşleştirmeyi durdurur; tamamlanan adımlar korunur.
  Future<void> cancelPairing() =>
      _ref.read(vehicleLinkProvider.notifier).disconnect();

  /// Son çekilen 247 baytlık uygulama sertifikasını offline kasaya yazar.
  /// Beklenen sertifika yoksa eski kayıt kullanılmasın diye siler.
  Future<void> _persistCertificate(ProvisioningController p) async {
    final entry = _ref.read(selectedVehicleProvider);
    final accountId = _ref.read(accountIdProvider);
    final raw = p.serverCertificateBase64;
    final phoneKey = p.phonePublicKey;
    final vault = _ref.read(offlineVaultProvider);
    if (entry != null && accountId != null && raw != null && phoneKey != null) {
      try {
        final bytes = base64Decode(raw);
        if (bytes.length == OfflineVault.certificateLength) {
          await vault.saveCertificate(
            accountId: accountId,
            vin: entry.vin,
            phonePublicKey: phoneKey,
            certificate: bytes,
            session: vault.session,
          );
          _ref.invalidate(offlineKeyReadyProvider);
          return;
        }
      } on FormatException {
        // Bozuk yanıt eski/sonraki kayda dönüşmesin; aşağıda silinir.
      }
    }
    await vault.removeCertificate();
  }

  void _enter(KeySetupStage s) {
    if (mounted) {
      state = KeySetupState(running: true, stage: s, done: state.done);
    }
  }

  void _finish(KeySetupStage s) {
    if (mounted) {
      state = KeySetupState(
        running: true,
        stage: state.stage,
        done: {...state.done, s},
      );
    }
  }

  void _fail(ProvisioningState p) {
    if (!mounted) return;
    state = KeySetupState(
      stage: state.stage,
      done: state.done,
      error: setupErrorText(state.stage, p),
    );
  }
}

/// Kurulum hatasının sade karşılığı. Sunucu hatasında destek için kısa kod.
String setupErrorText(KeySetupStage stage, ProvisioningState p) {
  final status = p.lastHttpStatus;
  switch (p.serverRejection) {
    case ServerRejection.unauthorized:
      return 'Oturumunuzun süresi dolmuş. Yeniden giriş yapıp kuruluma devam '
          'edin.';
    case ServerRejection.forbidden:
    case ServerRejection.deviceVerification:
      return 'Bu telefon için anahtar isteği kabul edilmedi. Aracın '
          'hesabınıza kayıtlı olduğundan emin olun.'
          '${status == null ? '' : ' (Kod: $status)'}';
    case ServerRejection.none:
      break;
  }
  if (stage == KeySetupStage.prepare) {
    return 'Telefonda güvenli anahtar hazırlanamadı. Ekran kilidinizin açık '
        'olduğundan emin olup yeniden deneyin.';
  }
  if (status == null) {
    return 'Sunucuya ulaşılamadı. İnternet bağlantınızı kontrol edip yeniden '
        'deneyin.';
  }
  return 'Anahtar araca tanımlanamadı. Lütfen biraz sonra yeniden deneyin.'
      '${status == 200 ? '' : ' (Kod: $status)'}';
}
