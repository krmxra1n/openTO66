/// "Diğer" sekmesi: seyrek kullanılan araç bilgileri ve uygulama ayarları.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../cloud/cloud_providers.dart';
import '../core/mask.dart';
import '../router/app_router.dart';
import '../theme/app_theme.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import '../widgets/status_chip.dart';
import 'appearance/appearance_providers.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';
import 'vehicle_info.dart';

class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = ref.watch(selectedVehicleProvider);
    final s = ref.watch(vehicleSummaryProvider).valueOrNull;
    final updates = ref.watch(otaStatusProvider).valueOrNull?.totalUpdates;
    final plate = s?.plate ?? entry?.plate;

    return ScreenScaffold(
      tabTitle: 'Diğer',
      children: [
        GroupedList(
          children: [
            ListRow(
              key: const Key('row_switch_vehicle'),
              icon: CupertinoIcons.car_detailed,
              iconColor: RowIconColors.location,
              title: entry?.name ?? ref.watch(carModelProvider).displayName,
              subtitle: [
                ref.watch(carColorProvider).name,
                if (plate != null && plate.isNotEmpty) maskPlate(plate),
              ].join(' · '),
              value: 'Değiştir',
              chevron: true,
              onTap: () => context.push(AppRoutes.switchVehicle),
            ),
          ],
        ),
        const SectionLabel('Araç'),
        GroupedList(
          children: [
            ListRow(
              key: const Key('row_smart_access'),
              icon: CupertinoIcons.lock_shield_fill,
              iconColor: RowIconColors.key,
              title: 'Dijital anahtar',
              subtitle: 'Bağlantı, kurulum ve tüm kontroller',
              chevron: true,
              onTap: () => context.push(AppRoutes.smartAccess),
            ),
            ListRow(
              key: const Key('row_watch'),
              icon: Icons.watch_rounded,
              iconColor: RowIconColors.location,
              title: 'Akıllı saat',
              subtitle: 'Bağlantı ve anahtar paylaşımı',
              chevron: true,
              onTap: () => context.push(AppRoutes.watch),
            ),
            ListRow(
              key: const Key('row_tires'),
              icon: CupertinoIcons.gauge,
              iconColor: RowIconColors.route,
              title: 'Lastikler',
              subtitle: tiresLine(s),
              chevron: true,
              onTap: s == null ? null : () => showTiresSheet(context, s),
            ),
            ListRow(
              key: const Key('row_status'),
              icon: CupertinoIcons.info_circle_fill,
              iconColor: RowIconColors.neutral,
              title: 'Araç durumu',
              subtitle: 'Sıcaklıklar, 12V akü ve uyarılar',
              chevron: true,
              onTap: s == null ? null : () => showStatusSheet(context, s),
            ),
            ListRow(
              key: const Key('row_ota'),
              icon: CupertinoIcons.cloud_download,
              iconColor: RowIconColors.software,
              title: 'Yazılım',
              subtitle: s?.softwareVersion ?? '—',
              trailing: (updates ?? 0) > 0
                  ? StatusChip(label: '$updates güncelleme', warn: true)
                  : null,
              chevron: true,
              onTap: () => context.push(AppRoutes.ota),
            ),
            ListRow(
              key: const Key('row_service_status'),
              icon: CupertinoIcons.wrench_fill,
              iconColor: RowIconColors.route,
              title: 'Servis durumu',
              subtitle: 'İş emri takibi ve servis geçmişi',
              chevron: true,
              onTap: () => context.push(AppRoutes.serviceStatus),
            ),
          ],
        ),
        const SectionLabel('Uygulama'),
        GroupedList(
          children: [
            ListRow(
              key: const Key('row_notifications'),
              icon: CupertinoIcons.bell_fill,
              iconColor: RowIconColors.danger,
              title: 'Bildirimler',
              subtitle: 'Şarj, batarya ve güncelleme uyarıları',
              chevron: true,
              onTap: () => context.push(AppRoutes.notifications),
            ),
            ListRow(
              key: const Key('row_support_tickets'),
              icon: CupertinoIcons.chat_bubble_2_fill,
              iconColor: RowIconColors.key,
              title: 'Destek kayıtları',
              subtitle: 'Talepleriniz ve geçmişi',
              chevron: true,
              onTap: () => context.push(AppRoutes.supportTickets),
            ),
            ListRow(
              key: const Key('row_settings'),
              icon: CupertinoIcons.gear_alt_fill,
              iconColor: RowIconColors.neutral,
              title: 'Ayarlar',
              subtitle: 'Görünüm, gizlilik ve hesap',
              chevron: true,
              onTap: () => context.push(AppRoutes.settings),
            ),
          ],
        ),
      ],
    );
  }
}
