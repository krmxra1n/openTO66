/// İnternetsiz kullanım: son aracı, dijital anahtarı ve son bilinen bataryayı
/// telefonda hazır tutar; internet gelince sunucuyla karşılaştırır.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/smart_access_providers.dart';
import '../cloud/api_client.dart';
import '../cloud/cloud_providers.dart';
import '../cloud/models.dart';
import '../cloud/vin_service.dart';
import '../digitalkey/app_certificate_source.dart';
import '../digitalkey/certificate_dates.dart';
import '../digitalkey/certificate_renewer.dart';
import '../offline/offline_vault.dart';
import 'key_setup.dart';
import 'ui_providers.dart';

/// Şifreli yerel kayıt (çıkışta silinir).
final offlineVaultProvider = Provider<OfflineVault>(
  (ref) => OfflineVault(const SecureSecretStore()),
);

/// Dijital anahtar sertifikası: önce telefondaki, yoksa sunucudaki.
final appCertificateSourceProvider = Provider<AppCertificateSource>(
  (ref) => AppCertificateSource(
    vault: ref.read(offlineVaultProvider),
    service: ref.read(certificateServiceProvider),
    getPublicKey: ref.read(secureKeyChannelProvider).getPublicKey,
    renew: ({required vin, required phonePublicKey}) => CertificateRenewer(
      certificates: ref.read(certificateServiceProvider),
      ownerShortCertificate: () => ref
          .read(provisioningControllerProvider.notifier)
          .ownerShortCertificateForSharing(fresh: true),
    ).renew(vin: vin, phonePublicKey: phonePublicKey),
    onRevoked: () {
      ref.invalidate(digitalKeyReadyProvider);
      ref.invalidate(offlineKeyReadyProvider);
    },
  ),
);

final offlineAccessProvider = Provider<OfflineAccess>(OfflineAccess.new);

/// Seçili aracın anahtarı ne zamana kadar geçerli? Kendiliğinden yenilenir.
final keyDatesProvider = FutureProvider.autoDispose<CertificateDates?>((
  ref,
) async {
  final vin = ref.watch(selectedVehicleProvider.select((v) => v?.vin));
  final accountId = ref.watch(accountIdProvider);
  if (vin == null || accountId == null) return null;
  return ref
      .read(appCertificateSourceProvider)
      .dates(vin: vin, accountId: accountId);
});

/// Seçili aracın anahtarı internetsiz bağlanmaya hazır mı?
final offlineKeyReadyProvider = FutureProvider.autoDispose<bool>((ref) async {
  final vin = ref.watch(selectedVehicleProvider.select((v) => v?.vin));
  final accountId = ref.watch(accountIdProvider);
  if (vin == null || accountId == null) return false;
  final cert = await ref
      .read(offlineVaultProvider)
      .readCertificate(accountId: accountId, vin: vin);
  return cert != null;
});

/// Son bilinen batarya ve menzil. Yalnızca GÖSTERİM içindir: şarj takibi ve
/// uyarılar canlı özetten beslenir, buradan beslenmez.
final lastKnownSummaryProvider = FutureProvider.autoDispose<VehicleSummary?>((
  ref,
) async {
  final entry = ref.watch(selectedVehicleProvider);
  final accountId = ref.watch(accountIdProvider);
  if (entry == null || accountId == null) return null;
  final e = await ref
      .read(offlineVaultProvider)
      .readEnergy(accountId, entry.vin);
  if (e == null) return null;
  return VehicleSummary(
    vehicleKey: entry.vehicleKey,
    name: entry.name ?? 'Araç',
    batteryPercent: e.percent,
    range: e.range,
    odometer: e.odometer,
    fetchedAt: e.at,
  );
});

class OfflineAccess {
  OfflineAccess(this._ref);

  final Ref _ref;

  /// İnternet olmadığı için yarım kalan işler; ilk başarılı yanıtta tamamlanır.
  bool _keyPending = false;
  VinEntry? _unverified;

  OfflineVault get _vault => _ref.read(offlineVaultProvider);

  /// Bu hesapta en son kullanılan araç.
  Future<VinEntry?> storedVehicle() async {
    final accountId = _ref.read(accountIdProvider);
    return accountId == null ? null : _vault.readVehicle(accountId);
  }

  /// Seçilen aracı ve anahtarını sonraki internetsiz kullanıma hazırlar.
  Future<void> remember(VinEntry e) async {
    final accountId = _ref.read(accountIdProvider);
    if (accountId == null) return;
    await _vault.saveVehicle(accountId, e, session: _vault.session);
    await _prepareKey();
  }

  Future<void> _prepareKey() async {
    final load = _ref.read(appCertificateProvider);
    if (load == null || _ref.read(selectedVehicleProvider) == null) return;
    _keyPending = false;
    try {
      await load();
      _ref.invalidate(offlineKeyReadyProvider);
    } on ApiNetworkException {
      _keyPending = true;
    } catch (_) {
      // Anahtar kurulmamış olabilir; kurulum ekranı bunu ayrıca gösterir.
    }
  }

  /// Saklı araçla girildi: araç hâlâ hesapta mı? Kaldırıldıysa telefondaki
  /// kayıtlar silinir ve araç listesine dönülür. İnternet yoksa sonra bakılır.
  Future<void> verify(VinEntry e) async {
    _unverified = null;
    final session = _vault.session;
    // Liste ekranı kapansa da sürmekte olan istek paylaşılır.
    final sub = _ref.listen(vinListsProvider.future, (_, _) {});
    try {
      final current = (await sub.read()).byKey(e.vehicleKey);
      if (session != _vault.session) return;
      final accountId = _ref.read(accountIdProvider);
      if (current != null) {
        if (accountId != null && _isSelected(e)) {
          await _vault.saveVehicle(accountId, current, session: session);
        }
        return;
      }
      await _vault.clear();
      await _ref.read(lastVehicleProvider).forget();
      if (_isSelected(e)) {
        _ref.read(selectedVehicleProvider.notifier).state = null;
      }
    } catch (_) {
      if (session == _vault.session) _unverified = e;
    } finally {
      sub.close();
    }
  }

  bool _isSelected(VinEntry e) =>
      _ref.read(selectedVehicleProvider)?.vehicleKey == e.vehicleKey;

  /// Araç özeti sunucudan geldi: son bilinen değerleri sakla, internet
  /// yokken yapılamayanları tamamla.
  Future<void> onSummary(VinEntry entry, VehicleSummary s) async {
    final accountId = _ref.read(accountIdProvider);
    final at = DateTime.tryParse(s.lastSyncAt ?? '') ?? s.fetchedAt;
    if (accountId != null &&
        at != null &&
        (s.batteryPercent != null || s.range != null)) {
      await _vault.saveEnergy(
        accountId,
        entry.vin,
        LastKnownEnergy(
          at: at,
          percent: s.batteryPercent,
          range: s.range,
          odometer: s.odometer,
        ),
        session: _vault.session,
      );
    }
    if (_keyPending) await _prepareKey();
    final pending = _unverified;
    if (pending != null && _isSelected(pending)) await verify(pending);
  }
}
