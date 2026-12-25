/// Sürüş günlüğü ekranı provider'ları.
///
/// Eski (stale) cevap koruması: [driveOverviewProvider] seçili aracı ve dönemi
/// `watch` eder; biri değişince Riverpod önceki hesaplamayı atar ve yalnızca
/// en son isteğin sonucu duruma yazılır. Otomatik yeniden deneme YOKTUR.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../charging/charging_providers.dart' show clockProvider;
import '../cloud/cloud_providers.dart';
import '../cloud/drive_insights.dart';
import '../cloud/drive_models.dart';
import 'ui_providers.dart';

/// Seçili dönem: tür + dönem başlangıcı (hafta için Pazartesi).
class DriveQuery {
  const DriveQuery(this.period, this.anchor);

  final DrivePeriod period;

  /// Dönemin ilk günü (yerel tarih).
  final DateTime anchor;

  DateTime get start => period.start(anchor);
  DateTime get end => period.end(anchor);

  DriveQuery shift(int delta) =>
      DriveQuery(period, period.shift(anchor, delta));

  /// Dönem türünü değiştirir. Mevcut dönem bugünü içeriyorsa bugüne, aksi
  /// halde mevcut dönemin başına göre yeni dönemi seçer.
  DriveQuery withPeriod(DrivePeriod p, DateTime today) {
    final t = DateTime(today.year, today.month, today.day);
    final ref = (!t.isBefore(start) && !t.isAfter(end)) ? t : start;
    return DriveQuery(p, p.start(ref));
  }

  /// Sonraki dönem bugünden sonra mı başlıyor?
  bool canGoNext(DateTime today) {
    final t = DateTime(today.year, today.month, today.day);
    return !period.shift(anchor, 1).isAfter(t);
  }

  @override
  bool operator ==(Object other) =>
      other is DriveQuery && other.period == period && other.anchor == anchor;

  @override
  int get hashCode => Object.hash(period, anchor);
}

/// Varsayılan: içinde bulunulan ay. Ekrandan çıkınca sıfırlanır.
final driveQueryProvider = StateProvider.autoDispose<DriveQuery>((ref) {
  final now = ref.read(clockProvider)();
  return DriveQuery(DrivePeriod.month, DrivePeriod.month.start(now));
});

/// Seçili araç + dönem için tüm sayfalar birleştirilmiş sürüş günlüğü.
final driveOverviewProvider = FutureProvider.autoDispose<DriveOverview>((ref) {
  final entry = ref.watch(selectedVehicleProvider);
  if (entry == null) throw StateError('Önce bir araç seçin.');
  final q = ref.watch(driveQueryProvider);
  return ref
      .read(driveHistoryServiceProvider)
      .fetchOverview(entry.vin, q.period, q.anchor);
});

/// Yolculuk detayı — yalnızca kullanıcı bir kaydı açınca çağrılır.
/// Anahtar nesnenin kendisidir (kimlik `toString`'e girmez).
final driveDetailProvider = FutureProvider.autoDispose
    .family<DriveDetail, DriveJourney>((ref, journey) {
      final entry = ref.watch(selectedVehicleProvider);
      if (entry == null) throw StateError('Önce bir araç seçin.');
      return ref
          .read(driveHistoryServiceProvider)
          .fetchDetail(entry.vin, journey.journeyId);
    });

/// Eski navigasyon entegrasyon kayıtları — hesap bazlı (aktif araçtan
/// bağımsız). Yalnızca ilgili sekme açıkken izlenir (tembel yükleme).
final navJourneysProvider = FutureProvider.autoDispose<List<NavJourney>>(
  (ref) => ref.read(navigationJourneyServiceProvider).fetchAll(),
);

/// Sürüş içgörüleri — "bu ay" özeti, alışkanlıklar ve topluluk karşılaştırması.
final driveInsightsProvider = FutureProvider.autoDispose<DriveInsights>((ref) {
  final entry = ref.watch(selectedVehicleProvider);
  if (entry == null) throw StateError('Önce bir araç seçin.');
  return ref.read(driveHistoryServiceProvider).fetchInsights(entry.vin);
});
