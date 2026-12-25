/// Widget katmanı provider'ları.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../charging/charge_estimator.dart';
import '../cloud/models.dart';
import '../ui/appearance/appearance_providers.dart';
import '../ui/appearance/car_catalog.dart';
import 'widget_bridge.dart';
import 'widget_snapshot.dart';

/// Ön plan widget yazıcısı; `shared_preferences` yoksa null (testler).
final widgetPublisherProvider = Provider<WidgetPublisher?>((ref) {
  if (ref.watch(sharedPreferencesProvider) == null) return null;
  return WidgetPublisher();
});

/// Ön plan özetinden (+ şarj çözümlemesinden) widget verisi kurar.
WidgetSnapshot buildForegroundSnapshot({
  required VehicleSummary summary,
  required ChargeSnapshot? charge,
  required DateTime now,
  required CarModel model,
  required CarColorSpec color,
}) => WidgetSnapshot.build(
  model: model,
  color: color,
  now: now,
  soc: summary.batteryPercent,
  rangeKm: summary.range?.raw,
  charging: charge?.isCharging ?? summary.isCharging,
  powerKw: charge?.powerKw,
  finishAt: charge?.eta?.finishAt,
  targetPercent: charge?.targetPercent,
  dataAt:
      charge?.dataAt ??
      DateTime.tryParse(summary.lastSyncAt ?? '') ??
      summary.fetchedAt,
  extras: WidgetExtras.of(summary),
);
