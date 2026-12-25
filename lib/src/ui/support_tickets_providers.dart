/// Destek talepleri provider'ı (salt okunur).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/cloud_providers.dart';
import '../cloud/support_tickets.dart';

final supportTicketsProvider = FutureProvider.autoDispose<SupportTickets>(
  (ref) => ref.read(supportTicketsServiceProvider).fetchAll(),
);
