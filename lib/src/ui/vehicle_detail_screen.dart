/// Araç sekmesi: canlı araç sahnesi, enerji ve tek dokunuşluk kumanda.
///
/// Kilit, bagaj, klima ve "Aracımı bul" menüye girmeden buradan çalışır.
/// Seyrek kullanılanlar Diğer sekmesindedir; güncelleme gibi konular yalnızca
/// ilgilenilmesi gerektiğinde uyarı satırı olarak görünür.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../charging/charge_estimator.dart';
import '../charging/charge_format.dart';
import '../charging/charging_providers.dart';
import '../cloud/api_client.dart';
import '../cloud/cloud_providers.dart';
import '../cloud/models.dart';
import '../router/app_router.dart';
import '../theme/app_theme.dart';
import '../widgets/car_stage.dart';
import '../widgets/note_card.dart';
import '../widgets/segmented_battery_bar.dart';
import 'appearance/appearance_providers.dart';
import 'auto_connect_host.dart';
import 'car_pose.dart';
import 'charging_card.dart';
import 'charging_refresh_host.dart';
import 'home_controls.dart';
import 'offline_access.dart';
import 'offline_note.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';
import 'vehicle_info.dart';

/// Aracım ekranı. Şarjdayken özet 60 sn'de bir yenilenir ve her özet şarj
/// örneği olarak kaydedilir ([ChargingRefreshHost]).
class VehicleDetailScreen extends StatelessWidget {
  const VehicleDetailScreen({super.key});

  @override
  Widget build(BuildContext context) => const ChargingRefreshHost(
    child: AutoConnectHost(child: _VehicleDetailBody()),
  );
}

class _VehicleDetailBody extends ConsumerWidget {
  const _VehicleDetailBody();

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(vehicleSummaryProvider);
    ref.invalidate(otaStatusProvider);
    ref.invalidate(climateStatusProvider);
    ref.invalidate(currentRouteProvider);
    try {
      await ref.read(vehicleSummaryProvider.future);
    } catch (_) {
      // Hata gövdede gösterilir; otomatik tekrar yok.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final summaryAsync = ref.watch(vehicleSummaryProvider);
    final s = summaryAsync.valueOrNull;
    // Canlı özet gelene kadar (veya internet yokken) son bilinen batarya.
    final shown = s ?? ref.watch(lastKnownSummaryProvider).valueOrNull;
    final offline =
        summaryAsync.hasError && summaryAsync.error is ApiNetworkException;
    final ota = ref.watch(otaStatusProvider).valueOrNull;
    final route = ref.watch(currentRouteProvider).valueOrNull;
    final model = ref.watch(carModelProvider);
    final color = ref.watch(carColorProvider);
    final now = ref.watch(clockProvider)();
    // Faz, süren oturumu (kısa STANDBY/ERROR kesintileri dahil) bilen analizden gelir.
    final phase = ref.watch(chargeSnapshotProvider)?.phase ?? ChargePhase.none;
    final charging = phase == ChargePhase.charging;

    return ScreenScaffold(
      showNav: false,
      onRefresh: () => _refresh(ref),
      children: [
        // --- Başlık: ad, veri tazeliği ve bağlantı ---
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(model.displayName, style: t.modelTitle),
                    if (shown != null) ...[
                      const SizedBox(height: 2),
                      _LastDataLine(summary: shown, now: now),
                    ],
                  ],
                ),
              ),
              const LinkPill(),
            ],
          ),
        ),
        CarStage(
          model: model,
          color: color,
          pose: ref.watch(carPoseProvider),
          charging: charging,
        ),

        // --- Enerji (dokununca Şarj sekmesi) ---
        if (shown != null || !summaryAsync.hasError)
          GestureDetector(
            key: const Key('energy_block'),
            behavior: HitTestBehavior.opaque,
            onTap: () => context.go(AppRoutes.charging),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _EnergyRow(summary: shown, charging: charging),
                const SizedBox(height: 10),
                SegmentedBatteryBar(
                  percent: shown?.batteryPercent,
                  charging: charging,
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (shown?.odometer case final o?) _Odometer(value: o),
                    if (phase == ChargePhase.none &&
                        (s != null || !summaryAsync.hasError))
                      Flexible(
                        child: _MetaLine(
                          summary: s,
                          loading: summaryAsync.isLoading,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),

        if (offline) ...[
          if (shown != null) const SizedBox(height: 12),
          const OfflineNote(),
        ] else if (summaryAsync.hasError && s == null) ...[
          if (shown != null) const SizedBox(height: 12),
          NoteCard(
            icon: CupertinoIcons.exclamationmark_triangle_fill,
            iconColor: t.red,
            text: friendlyError(summaryAsync.error!),
            actionLabel: 'Yenile',
            onAction: () => ref.invalidate(vehicleSummaryProvider),
          ),
        ],

        // --- Kumanda: tek dokunuş ---
        const SizedBox(height: 14),
        const ControlPanel(),
        if (phase != ChargePhase.none) ...[
          const SizedBox(height: 12),
          const ChargingCard(),
        ],

        // --- Yalnızca ilgilenilmesi gereken bir şey varsa ---
        for (final a in _alerts(s, ota?.totalUpdates, charging)) ...[
          const SizedBox(height: 10),
          _AlertRow(alert: a),
        ],

        const SizedBox(height: 12),
        ClimateCard(inside: s?.insideTemp, outside: s?.outsideTemp),

        const SizedBox(height: 12),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Expanded(child: FindCarTile()),
              const SizedBox(width: 12),
              Expanded(
                child: InfoTile(
                  key: const Key('tile_tires'),
                  icon: CupertinoIcons.gauge,
                  color: RowIconColors.route,
                  title: 'Lastikler',
                  subtitle: tiresLine(s),
                  onTap: s == null ? null : () => showTiresSheet(context, s),
                ),
              ),
            ],
          ),
        ),
        if (route?.hasRoute ?? false) ...[
          const SizedBox(height: 12),
          InfoTile(
            key: const Key('tile_route'),
            icon: CupertinoIcons.location_north_fill,
            color: RowIconColors.route,
            title: route!.destinationName ?? 'Kayıtlı rota',
            subtitle: 'Araçtaki hedef',
            onTap: () => context.go(AppRoutes.route),
          ),
        ],
        if (s?.lastChargeTrip?.distanceKm case final km? when km >= 1) ...[
          const SizedBox(height: 12),
          InfoTile(
            key: const Key('tile_trip'),
            icon: CupertinoIcons.speedometer,
            color: RowIconColors.key,
            title: '${km.round()} km',
            subtitle: 'Son şarjdan beri',
            onTap: () => context.go(AppRoutes.driveLog),
          ),
        ],
      ],
    );
  }

  static List<_Alert> _alerts(VehicleSummary? s, int? updates, bool charging) {
    final soc = s?.batteryPercent;
    final low = s?.lowVoltagePercent;
    return [
      if (s?.brakeWarning ?? false)
        const _Alert('brake', 'Fren uyarısı var', AppRoutes.more, severe: true),
      if (s?.engineWarning ?? false)
        const _Alert(
          'engine',
          'Motor uyarısı var',
          AppRoutes.more,
          severe: true,
        ),
      if (soc != null && soc <= 20 && !charging)
        _Alert(
          'battery',
          'Batarya %$soc, şarj etmeyi planlayın',
          AppRoutes.charging,
          severe: soc <= 10,
        ),
      if (low != null && low < 40)
        _Alert('low_voltage', '12V akü düşük (%$low)', AppRoutes.more),
      if ((updates ?? 0) > 0)
        const _Alert(
          'ota',
          'Yazılım güncellemesi hazır',
          AppRoutes.ota,
          push: true,
        ),
    ];
  }
}

class _Alert {
  const _Alert(
    this.id,
    this.text,
    this.path, {
    this.severe = false,
    this.push = false,
  });

  final String id;
  final String text;
  final String path;
  final bool severe;

  /// Sekme değil, üstte açılan ekran.
  final bool push;
}

class _AlertRow extends StatelessWidget {
  const _AlertRow({required this.alert});

  final _Alert alert;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = alert.severe ? t.red : t.orange;
    return Semantics(
      button: true,
      child: GestureDetector(
        key: Key('alert_${alert.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: () =>
            alert.push ? context.push(alert.path) : context.go(alert.path),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: c.withValues(alpha: .13),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(
                alert.push
                    ? CupertinoIcons.cloud_download
                    : CupertinoIcons.exclamationmark_triangle_fill,
                size: 17,
                color: c,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(alert.text, style: t.body.copyWith(fontSize: 14)),
              ),
              Icon(CupertinoIcons.chevron_right, size: 13, color: c),
            ],
          ),
        ),
      ),
    );
  }
}

/// Batarya yüzdesi (sol) + menzil (sağ).
class _EnergyRow extends StatelessWidget {
  const _EnergyRow({required this.summary, required this.charging});

  final VehicleSummary? summary;

  /// Aktif şarj oturumu (kısa kesintiler dahil).
  final bool charging;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final soc = summary?.batteryPercent;
    final range = summary?.range;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text.rich(
          TextSpan(
            children: [
              if (soc == null)
                TextSpan(text: '—', style: t.bigPercent)
              else
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: _RollingNumber(
                    value: soc.toDouble(),
                    style: t.bigPercent,
                  ),
                ),
              if (soc != null) TextSpan(text: '%', style: t.bigPercentUnit),
              if (charging)
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Icon(
                      CupertinoIcons.bolt_fill,
                      key: const Key('charging_bolt'),
                      size: 26,
                      color: t.green,
                      semanticLabel: 'Şarj oluyor',
                    ),
                  ),
                ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  if (range == null)
                    TextSpan(text: '—', style: t.rangeValue)
                  else
                    WidgetSpan(
                      alignment: PlaceholderAlignment.baseline,
                      baseline: TextBaseline.alphabetic,
                      child: _RollingNumber(
                        value: range.value,
                        style: t.rangeValue,
                      ),
                    ),
                  if (range != null)
                    TextSpan(text: ' ${range.unit}', style: t.rangeUnit),
                ],
              ),
            ),
            const SizedBox(height: 2),
            Text('Tahmini menzil', style: t.rowSub),
          ],
        ),
      ],
    );
  }
}

/// Değer değişince eski sayıdan yenisine sayarak geçer (ilk değer anında).
class _RollingNumber extends StatelessWidget {
  const _RollingNumber({required this.value, required this.style});

  final double value;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: value),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 700),
    curve: Curves.easeOutCubic,
    builder: (_, v, _) => Text(fmtNum(v), style: style),
  );
}

/// Aracın toplam kilometresi: "24.518 km toplam".
class _Odometer extends StatelessWidget {
  const _Odometer({required this.value});

  final UnitValue value;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      key: const Key('odometer'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(CupertinoIcons.speedometer, size: 15, color: t.label2),
        const SizedBox(width: 6),
        Text.rich(
          TextSpan(
            text: fmtOdometer(value),
            style: t.rowTitle.copyWith(fontSize: 15),
            children: [TextSpan(text: '  toplam', style: t.rowSub)],
          ),
        ),
      ],
    );
  }
}

/// "Park halinde" gibi kısa durum özeti (şarj değilken).
class _MetaLine extends StatelessWidget {
  const _MetaLine({required this.summary, required this.loading});

  final VehicleSummary? summary;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final s = summary;
    // Öncelik: şarj durumu (beklemede değilse) → araç durumu. "Bilinmiyor"
    // bilgi taşımaz; gizlenir.
    final charge = s?.chargeMode;
    final status = s?.vehicleStatus;
    var text = s == null
        ? (loading ? 'Güncelleniyor…' : '—')
        : (charge != null && charge != 'Beklemede')
        ? charge
        : (status != null && status != 'Bilinmiyor')
        ? status
        : '';
    if (text.isEmpty) return const SizedBox.shrink();
    text = text[0].toUpperCase() + text.substring(1);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(CupertinoIcons.car_detailed, size: 12, color: t.label2),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            key: const Key('vehicle_meta_line'),
            style: t.rowSub,
          ),
        ),
      ],
    );
  }
}

/// Başlıkta aracın son veri zamanı: "11:46 · 2 dk önce".
/// Nokta rengi tazeliğe göre: ≤5 dk yeşil, ≤60 dk turuncu, daha eskisi label3.
/// Kaynak: telemetri `lastSyncAt`, yoksa alım zamanı. Tek satır, taşarsa "…".
class _LastDataLine extends StatelessWidget {
  const _LastDataLine({required this.summary, required this.now});

  final VehicleSummary summary;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final when =
        DateTime.tryParse(summary.lastSyncAt ?? '') ?? summary.fetchedAt;
    if (when == null) return const SizedBox.shrink();
    final t = context.tokens;
    final age = now.difference(when);
    final dot = age <= const Duration(minutes: 5)
        ? t.green
        : age <= const Duration(minutes: 60)
        ? t.orange
        : t.label3;
    final day = fmtDayTime(when, now: now);
    // Dar ekranda da kesilmeyecek kadar kısa: "13:13 · 23 dk önce".
    final at = day.startsWith('bugün ')
        ? day.substring(6)
        : '${day[0].toUpperCase()}${day.substring(1)}';
    final label = '$at · ${fmtAgoAt(when, now: now)}';
    return Row(
      key: const Key('vehicle_last_data_line'),
      children: [
        Container(
          key: const Key('last_data_dot'),
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Icon(CupertinoIcons.clock_fill, size: 11, color: t.label2),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.rowSub,
          ),
        ),
      ],
    );
  }
}
