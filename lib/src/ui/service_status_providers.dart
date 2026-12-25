/// Servis kartları provider'ı (salt okunur).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/cloud_providers.dart';
import '../cloud/service_cards.dart';
import 'ui_providers.dart';

final serviceStatusProvider = FutureProvider.autoDispose<ServiceCards>((ref) {
  final entry = ref.watch(selectedVehicleProvider);
  if (entry == null) throw StateError('Önce bir araç seçin.');
  return ref.read(serviceCardsServiceProvider).fetch(entry.vin);
});
