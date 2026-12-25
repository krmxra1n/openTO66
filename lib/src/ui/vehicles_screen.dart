/// Araç listesi / seçimi (ownedVins + friendVins). VIN yalnızca maskeli gösterilir.
library;

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../cloud/cloud_providers.dart';
import '../cloud/vin_service.dart';
import '../core/mask.dart';
import '../notifications/notification_providers.dart'
    show pendingNotifyTargetProvider;
import '../router/app_router.dart';
import '../theme/app_theme.dart';
import '../widgets/car_stage.dart';
import '../widgets/glass_card.dart';
import '../widgets/glass_circle_button.dart';
import '../widgets/note_card.dart';
import 'appearance/appearance_providers.dart';
import 'appearance/car_catalog.dart';
import 'splash_screen.dart';
import 'offline_access.dart';
import 'route_send.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';

class VehiclesScreen extends ConsumerStatefulWidget {
  const VehiclesScreen({super.key, this.manual = false});

  /// Kullanıcı "Değiştir" ile geldi: otomatik seçim yapılmaz.
  final bool manual;

  @override
  ConsumerState<VehiclesScreen> createState() => _VehiclesScreenState();
}

class _VehiclesScreenState extends ConsumerState<VehiclesScreen> {
  bool _entered = false;

  /// Telefonda saklı araç aranıyor (çok kısa sürer).
  late bool _lookingUp = !widget.manual;

  @override
  void initState() {
    super.initState();
    if (_lookingUp) unawaited(_enterStored());
  }

  /// Son kullanılan araca listeyi beklemeden gir; internet yokken de açılır.
  /// Aracın hâlâ hesapta olduğu arkada doğrulanır.
  Future<void> _enterStored() async {
    final offline = ref.read(offlineAccessProvider);
    final e = await offline.storedVehicle();
    if (!mounted) return;
    if (e == null || _entered) {
      setState(() => _lookingUp = false);
      return;
    }
    _select(e);
    unawaited(offline.verify(e));
  }

  void _select(VinEntry e) {
    _entered = true;
    unawaited(ref.read(lastVehicleProvider).remember(e));
    // Bildirimden gelindiyse hedefi araç seçilince bildirim katmanı açar.
    // Paylaşılan konum da aynı şekilde Rota sekmesini açar.
    final notified =
        ref.read(pendingNotifyTargetProvider) != null ||
        ref.read(pendingShareProvider) != null;
    ref.read(selectedVehicleProvider.notifier).state = e;
    unawaited(ref.read(offlineAccessProvider).remember(e));
    if (!notified) context.go(AppRoutes.vehicle);
  }

  /// Açılışta son kullanılan (veya tek) araca doğrudan gir.
  void _autoEnter(VinLists lists) {
    if (widget.manual || _entered) return;
    final e = ref.read(lastVehicleProvider).pick(lists);
    if (e == null) return;
    _entered = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _select(e);
    });
  }

  @override
  Widget build(BuildContext context) {
    final lists = ref.watch(vinListsProvider);
    final t = context.tokens;
    final data = lists.valueOrNull;
    if (data != null) _autoEnter(data);
    // Araca girilecekse liste hiç görünmesin.
    if (!widget.manual &&
        (_entered || _lookingUp || (lists.isLoading && data == null))) {
      return const SplashScreen();
    }

    return ScreenScaffold(
      showNav: widget.manual,
      onRefresh: () async {
        ref.invalidate(vinListsProvider);
        try {
          await ref.read(vinListsProvider.future);
        } catch (_) {
          // Hata gövdede gösterilir; otomatik tekrar yok.
        }
      },
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4, left: 2, bottom: 10),
          child: Row(
            children: [
              Expanded(child: Text('Araçlarım', style: t.largeTitle)),
              GlassCircleButton(
                key: const Key('refresh_vehicles'),
                icon: CupertinoIcons.arrow_clockwise,
                iconSize: 18,
                semanticLabel: 'Yenile',
                onPressed: () => ref.invalidate(vinListsProvider),
              ),
              const SizedBox(width: 10),
              if (!widget.manual)
                GlassCircleButton(
                  key: const Key('open_settings'),
                  icon: CupertinoIcons.gear_alt_fill,
                  semanticLabel: 'Ayarlar',
                  onPressed: () => context.push('/settings'),
                ),
            ],
          ),
        ),
        AsyncBody<VinLists>(
          value: lists,
          onRetry: () => ref.invalidate(vinListsProvider),
          builder: (context, data) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _VehicleGroup(
                title: 'Kendi araçlarım',
                entries: data.ownedVins,
                emptyText: 'Bu hesapta kayıtlı araç bulunamadı.',
                onSelect: _select,
              ),
              _VehicleGroup(
                title: 'Benimle paylaşılan araçlar',
                entries: data.friendVins,
                emptyText: 'Bu hesapla paylaşılan araç yok',
                onSelect: _select,
              ),
              const SizedBox(height: 18),
              Text(
                'Şasi numarası ve plaka güvenliğiniz için gizlenerek gösterilir.',
                style: t.rowSub,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _VehicleGroup extends ConsumerWidget {
  const _VehicleGroup({
    required this.title,
    required this.entries,
    required this.emptyText,
    required this.onSelect,
  });

  final String title;
  final List<VinEntry> entries;
  final String emptyText;
  final void Function(VinEntry) onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choice = ref.watch(carModelChoiceProvider);
    final color = ref.watch(carColorChoiceProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(title),
        if (entries.isEmpty)
          NoteCard(text: emptyText, icon: CupertinoIcons.info_circle_fill)
        else
          for (final (i, e) in entries.indexed) ...[
            if (i > 0) const SizedBox(height: 12),
            _VehicleCard(
              // Kullanıcı seçimi varsa o; yoksa aracın kendi modeli.
              model: choice ?? guessCarModel([e.model, e.name]),
              colorId: color,
              title: _title(e),
              plate: maskPlate(e.plate),
              vin: maskVin(e.vin),
              onTap: () => onSelect(e),
            ),
          ],
      ],
    );
  }

  static String _title(VinEntry e) {
    if (e.name != null && e.name!.isNotEmpty) return e.name!;
    final parts = [
      e.brand,
      e.model,
      e.year,
    ].whereType<String>().where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? 'Araç' : parts.join(' ');
  }
}

/// Büyük araç kartı: görsel + ad, plaka ve şasi (maskeli).
class _VehicleCard extends StatelessWidget {
  const _VehicleCard({
    required this.model,
    required this.colorId,
    required this.title,
    required this.plate,
    required this.vin,
    required this.onTap,
  });

  final CarModel model;
  final String? colorId;
  final String title;
  final String plate;
  final String vin;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final spec = model.resolveColor(colorId);
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: GlassCard(
          padding: const EdgeInsets.fromLTRB(16, 4, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              IgnorePointer(
                child: CarStage(model: model, color: spec, height: 190),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: t.rowTitle.copyWith(fontSize: 17)),
                        const SizedBox(height: 3),
                        Text('Plaka $plate  ·  Şasi no $vin', style: t.rowSub),
                      ],
                    ),
                  ),
                  Icon(CupertinoIcons.chevron_right, size: 15, color: t.label3),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
