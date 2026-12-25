/// Sürüş günlüğü (araç sunucusu) + ayrı sekmede eski
/// navigasyon entegrasyon kayıtları. Salt okunur.
///
/// Gizlilik: VIN, sürüş kimliği, koordinat, navigasyon kimlikleri ekrana
/// yazılmaz; konum yalnızca il/ilçe (navigasyonda ek olarak adres etiketi).
/// API'de rota geometrisi yoktur → harita gösterilmez.
library;

import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart'
    show CupertinoIcons, CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../charging/charging_providers.dart' show clockProvider;
import '../cloud/drive_models.dart';
import '../router/app_router.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/glass_circle_button.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import '../widgets/status_chip.dart';
import 'drive_format.dart';
import 'drive_log_providers.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';

/// Navigasyon sekmesindeki kapsam uyarısı.
const navScopeNote =
    'Yalnızca araç içi navigasyon oturumları; tüm sürüşler değil. '
    "Tüm sürüşler için Sürüş Günlüğü'nü kullanın.";

enum DriveLogTab { driveLog, navigation }

class DriveLogScreen extends ConsumerStatefulWidget {
  const DriveLogScreen({super.key});

  @override
  ConsumerState<DriveLogScreen> createState() => _DriveLogScreenState();
}

class _DriveLogScreenState extends ConsumerState<DriveLogScreen> {
  DriveLogTab _tab = DriveLogTab.driveLog;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final isDrive = _tab == DriveLogTab.driveLog;

    final header = <Widget>[
      Text(
        isDrive ? 'Sürüş günlüğü · tüm sürüşler' : 'Navigasyon kayıtları',
        style: t.bodySecondary,
      ),
      gap12,
      CupertinoSlidingSegmentedControl<DriveLogTab>(
        key: const Key('seyahat_tab'),
        groupValue: _tab,
        backgroundColor: t.fill,
        thumbColor: t.segmentThumb,
        children: {
          DriveLogTab.driveLog: _segText('Sürüş Günlüğü', t),
          DriveLogTab.navigation: _segText('Navigasyon kayıtları', t),
        },
        onValueChanged: (v) {
          if (v != null) setState(() => _tab = v);
        },
      ),
      gap12,
    ];

    if (isDrive) {
      final view = _DriveLogView.build(context, ref);
      return ScreenScaffold(
        tabTitle: 'Sürüşler',
        onRefresh: () => ref.refresh(driveOverviewProvider.future),
        slivers: view.slivers,
        children: [...header, const _InsightsLink(), gap12, ...view.children],
      );
    }
    final view = _NavView.build(context, ref);
    return ScreenScaffold(
      tabTitle: 'Sürüşler',
      onRefresh: () => ref.refresh(navJourneysProvider.future),
      slivers: view.slivers,
      children: [...header, ...view.children],
    );
  }
}

Widget _segText(String s, AppTokens t) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 6),
  child: Text(s, style: t.segmentLabel, maxLines: 1),
);

/// Gövde parçaları: sabit çocuklar + tembel liste sliver'ları.
class _ViewParts {
  const _ViewParts(this.children, this.slivers);
  final List<Widget> children;
  final List<Widget> slivers;
}

// ---------------------------------------------------------------------------
// Sürüş Günlüğü
// ---------------------------------------------------------------------------

class _DriveLogView {
  static _ViewParts build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(driveQueryProvider);
    final value = ref.watch(driveOverviewProvider);
    final now = ref.watch(clockProvider)();
    // Yenilemede (pull-to-refresh) eski veri kalır; dönem/araç değişiminde
    // (reload) yükleniyor gösterilir → eski dönemin verisi görünmez.
    final data = value.when(
      data: (d) => d,
      loading: () => null,
      error: (_, _) => null,
    );

    final children = <Widget>[
      _PeriodPicker(query: q, now: now, overview: data),
      gap12,
      AsyncBody<DriveOverview>(
        value: value,
        onRetry: () => ref.invalidate(driveOverviewProvider),
        builder: (context, d) => _OverviewHeader(overview: d, period: q.period),
      ),
    ];
    final slivers = <Widget>[
      if (data != null && data.journeys.isNotEmpty)
        SliverList.builder(
          itemCount: data.journeys.length,
          itemBuilder: (context, i) {
            final j = data.journeys[i];
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _JourneyCard(
                key: ValueKey('drive_item_$i'),
                journey: j,
                onTap: () => showDriveDetailSheet(context, j),
              ),
            );
          },
        ),
    ];
    return _ViewParts(children, slivers);
  }
}

class _PeriodPicker extends ConsumerWidget {
  const _PeriodPicker({
    required this.query,
    required this.now,
    required this.overview,
  });

  final DriveQuery query;
  final DateTime now;
  final DriveOverview? overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final ctrl = ref.read(driveQueryProvider.notifier);
    // Dönem etiketi: yanıttaki from/to (varsa), yoksa yerel hesap.
    final from = overview?.from ?? query.start;
    final to = overview?.to ?? query.end;
    return GlassCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CupertinoSlidingSegmentedControl<DrivePeriod>(
            key: const Key('drive_period_segment'),
            groupValue: query.period,
            backgroundColor: t.fill,
            thumbColor: t.segmentThumb,
            children: {
              for (final p in DrivePeriod.values) p: _segText(p.label, t),
            },
            onValueChanged: (p) {
              if (p != null && p != query.period) {
                ctrl.state = query.withPeriod(p, now);
              }
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              GlassCircleButton(
                key: const Key('drive_period_prev'),
                icon: CupertinoIcons.chevron_left,
                size: 36,
                semanticLabel: 'Önceki dönem',
                onPressed: () => ctrl.state = query.shift(-1),
              ),
              Expanded(
                child: Text(
                  fmtPeriodLabel(query.period, from, to),
                  key: const Key('drive_period_label'),
                  textAlign: TextAlign.center,
                  style: t.rowTitle,
                ),
              ),
              GlassCircleButton(
                key: const Key('drive_period_next'),
                icon: CupertinoIcons.chevron_right,
                size: 36,
                semanticLabel: 'Sonraki dönem',
                onPressed: query.canGoNext(now)
                    ? () => ctrl.state = query.shift(1)
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OverviewHeader extends StatelessWidget {
  const _OverviewHeader({required this.overview, required this.period});

  final DriveOverview overview;
  final DrivePeriod period;

  @override
  Widget build(BuildContext context) {
    final o = overview;
    if (o.isEmpty) {
      return const NoteCard(
        key: Key('drive_empty'),
        icon: CupertinoIcons.calendar,
        text: 'Bu dönemde kayıtlı sürüş yok.',
      );
    }
    final drives = o.driveCountIsPartial
        ? '${o.driveCount}+'
        : '${o.driveCount}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatGrid(
          key: const Key('drive_summary'),
          items: [
            ('Yolculuk', '${o.journeyTotal}', const Key('stat_journeys')),
            ('Sürüş', drives, const Key('stat_drives')),
            ('Toplam mesafe', fmtKmOrDash(o.totalKm), null),
            ('Toplam süre', fmtMinutesOrDash(o.totalDurationMin), null),
            ('Ort. hız', fmtSpeedOrDash(o.avgSpeedKmh), null),
            ('Ort. tüketim', fmtConsumptionOrDash(o.avgKwhPer100Km), null),
            ('Ekonomi puanı', fmtScoreOrDash(o.avgEconomyScore), null),
          ],
        ),
        if (o.hasChart) ...[
          gap12,
          DriveKmChart(buckets: o.buckets, period: period),
        ],
        if (o.truncated) ...[
          gap12,
          const NoteCard(
            key: Key('drive_truncated'),
            text:
                'Güvenlik sınırı nedeniyle bu dönemin yalnızca ilk '
                'kayıtları yüklendi; sürüş toplamı eksik olabilir.',
          ),
        ],
        gap16,
        SectionLabel('Yolculuklar (${o.journeys.length})'),
      ],
    );
  }
}

/// Dönem kilometre dağılımı: basit çubuk grafik (ek bağımlılık yok).
class DriveKmChart extends StatelessWidget {
  const DriveKmChart({super.key, required this.buckets, required this.period});

  final List<DriveBucket> buckets;
  final DrivePeriod period;

  static const double _barMax = 90;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final maxKm = buckets.fold<double>(
      0,
      (m, b) => (b.km ?? 0) > m ? b.km! : m,
    );
    var peak = 0;
    for (var i = 0; i < buckets.length; i++) {
      if ((buckets[i].km ?? 0) == maxKm) peak = i;
    }
    return GlassCard(
      key: const Key('drive_km_chart'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Kilometre dağılımı', style: t.rowTitle)),
              Text(
                'En yüksek: ${fmtBucketLabel(period, buckets[peak], peak)} · '
                '${fmtKmOrDash(maxKm)}',
                key: const Key('drive_km_peak'),
                style: t.rowSub,
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: _barMax + 22,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < buckets.length; i++)
                  Expanded(
                    child: Semantics(
                      label:
                          '${fmtBucketLabel(period, buckets[i], i)}: '
                          '${fmtKmOrDash(buckets[i].km)}',
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            key: Key('drive_km_bar_$i'),
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            height: maxKm <= 0
                                ? 2
                                : (_barMax * (buckets[i].km ?? 0) / maxKm)
                                      .clamp(2, _barMax),
                            decoration: BoxDecoration(
                              color: i == peak
                                  ? t.blue
                                  : t.blue.withValues(alpha: .45),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            fmtBucketLabel(period, buckets[i], i),
                            style: t.statLabel,
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                            softWrap: false,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// İki sütunlu metrik ızgarası (cam kart içinde).
class _StatGrid extends StatelessWidget {
  const _StatGrid({super.key, required this.items});

  final List<(String, String, Key?)> items;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: LayoutBuilder(
        builder: (context, c) {
          final w = (c.maxWidth - 12) / 2;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final (label, value, key) in items)
                SizedBox(
                  width: w,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(value, key: key, style: t.rowTitle),
                      const SizedBox(height: 2),
                      Text(label, style: t.statLabel),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _JourneyCard extends StatelessWidget {
  const _JourneyCard({super.key, required this.journey, required this.onTap});

  final DriveJourney journey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final j = journey;
    final drives = j.driveCount ?? 0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: GlassCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          fmtTimeRange(j.startedAt, j.endedAt),
                          style: t.rowSub,
                        ),
                      ),
                      if (drives > 1)
                        StatusChip(
                          key: const Key('drive_count_badge'),
                          label: '$drives sürüş',
                          color: t.blue,
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${j.start.label} → ${j.end.label}',
                    style: t.rowTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      fmtKmOrDash(j.distanceKm),
                      fmtMinutesOrDash(j.durationMin),
                      fmtSpeedOrDash(j.avgSpeedKmh),
                      fmtConsumptionOrDash(j.avgKwhPer100Km),
                    ].join(' · '),
                    style: t.rowSub,
                  ),
                  Text(
                    'Şarj sonu ${fmtPctOrDash(j.endSocPct)} · '
                    'Puan ${fmtScoreOrDash(j.economyScore)}',
                    style: t.rowSub,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(CupertinoIcons.chevron_right, size: 14, color: t.label3),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Detay alt sayfası
// ---------------------------------------------------------------------------

/// Yolculuk detayını alt sayfada açar (yalnızca dokununca çağrı yapılır).
Future<void> showDriveDetailSheet(BuildContext context, DriveJourney journey) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    elevation: 0,
    isScrollControlled: true,
    barrierColor: const Color(0x61000000),
    builder: (_) => DriveDetailSheet(journey: journey),
  );
}

class DriveDetailSheet extends ConsumerWidget {
  const DriveDetailSheet({super.key, required this.journey});

  final DriveJourney journey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Araç veya dönem değişirse eski detay açık kalmaz.
    void close() => Navigator.of(context).maybePop();
    ref.listen(selectedVehicleProvider, (_, _) => close());
    ref.listen(driveQueryProvider, (_, _) => close());

    final t = context.tokens;
    final value = ref.watch(driveDetailProvider(journey));
    const r = BorderRadius.vertical(top: Radius.circular(24));
    final maxH = MediaQuery.sizeOf(context).height * 0.88;
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: t.sheet,
            borderRadius: r,
            border: Border.all(color: t.cardStroke, width: 0.5),
          ),
          child: SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
                child: Column(
                  key: const Key('drive_detail_sheet'),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 5,
                        decoration: BoxDecoration(
                          color: t.label3,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      fmtTimeRange(journey.startedAt, journey.endedAt),
                      textAlign: TextAlign.center,
                      style: t.navTitle,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${journey.start.label} → ${journey.end.label}',
                      textAlign: TextAlign.center,
                      style: t.bodySecondary,
                    ),
                    const SizedBox(height: 14),
                    Flexible(
                      child: SingleChildScrollView(
                        child: AsyncBody<DriveDetail>(
                          value: value,
                          onRetry: () =>
                              ref.invalidate(driveDetailProvider(journey)),
                          builder: (context, d) => _DetailBody(detail: d),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailBody extends StatelessWidget {
  const _DetailBody({required this.detail});

  final DriveDetail detail;

  @override
  Widget build(BuildContext context) {
    final d = detail;
    String temp() {
      if (d.outsideTempStartC == null && d.outsideTempEndC == null) return '—';
      final base =
          '${fmtTempOrDash(d.outsideTempStartC)} → ${fmtTempOrDash(d.outsideTempEndC)}';
      final ch = d.outsideTempChangeC;
      if (ch == null) return base;
      return '$base (${ch > 0 ? '+' : ''}${fmtTempOrDash(ch)})';
    }

    String elevation() {
      final p = elevationLabel(d.elevationProfile);
      final b = d.elevationBaseProfile;
      return b == null || b == d.elevationProfile
          ? p
          : '$p (temel: ${elevationLabel(b)})';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatGrid(
          key: const Key('drive_detail_metrics'),
          items: [
            ('Mesafe', fmtKmOrDash(d.distanceKm), null),
            ('Süre', fmtMinutesOrDash(d.durationMin), null),
            ('Ort. hız', fmtSpeedOrDash(d.avgSpeedKmh), null),
            ('Ort. tüketim', fmtConsumptionOrDash(d.avgKwhPer100Km), null),
            ('Enerji', fmtKwhOrDash(d.energyKwh), null),
            ('Batarya', fmtSocRange(d.socStartPct, d.socEndPct), null),
          ],
        ),
        gap12,
        GroupedList(
          inset: 14,
          children: [
            ListRow(title: 'Dış sıcaklık', value: temp()),
            ListRow(
              title: 'Ekonomi puanı',
              value: fmtScoreOrDash(d.economyScore),
            ),
            ListRow(
              title: 'Verimlilik',
              value: d.tripEfficiencyPct == null
                  ? '—'
                  : '%${fmtNum(d.tripEfficiencyPct!, digits: 1)}',
            ),
            ListRow(title: 'Klima kullanımı', value: acUsageLabel(d.acUsage)),
            ListRow(title: 'Yükseklik profili', value: elevation()),
            ListRow(
              title: 'Yükseklik değişimi',
              value: d.elevationChangeM == null
                  ? '—'
                  : '${fmtNum(d.elevationChangeM!)} m',
            ),
            ListRow(
              title: 'Sürüş modu',
              value: driveModeLabel(d.driveModeProfile),
            ),
            ListRow(
              title: 'Tercih edilen mod oranı',
              value: fmtPctOrDash(d.preferredModeRatePct),
            ),
          ],
        ),
        if (d.hasTimeline) ...[
          gap16,
          const SectionLabel('Sürüş ve şarj adımları'),
          GroupedList(
            key: const Key('drive_timeline'),
            children: [
              for (var i = 0; i < d.log.length; i++) _logRow(d.log[i], i),
            ],
          ),
        ],
      ],
    );
  }

  Widget _logRow(DriveLogEntry e, int i) {
    final isCharge = e.type == DriveLogType.charge;
    final title = switch (e.type) {
      DriveLogType.drive => 'Sürüş',
      DriveLogType.charge =>
        e.chargeType == null
            ? 'Şarj'
            : 'Şarj · ${chargeTypeLabel(e.chargeType)}',
      DriveLogType.unknown => e.rawType ?? 'Adım',
    };
    final place = isCharge || e.start.label == e.end.label
        ? e.start.label
        : '${e.start.label} → ${e.end.label}';
    return ListRow(
      key: Key('drive_log_$i'),
      icon: isCharge ? CupertinoIcons.bolt_fill : CupertinoIcons.car_detailed,
      iconColor: isCharge ? RowIconColors.software : RowIconColors.location,
      title: title,
      subtitle: '${fmtTimeRange(e.startedAt, e.endedAt)}\n$place',
      subtitleMaxLines: 2,
      value: fmtSocRange(e.socStartPct, e.socEndPct),
    );
  }
}

// ---------------------------------------------------------------------------
// Navigasyon entegrasyon kayıtları (ayrı; birleştirilmez)
// ---------------------------------------------------------------------------

class _NavView {
  static _ViewParts build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(navJourneysProvider);
    final data = value.when(
      data: (d) => d,
      loading: () => null,
      error: (_, _) => null,
    );
    final children = <Widget>[
      const NoteCard(
        key: Key('nav_scope_note'),
        icon: CupertinoIcons.exclamationmark_circle_fill,
        text: '$navScopeNote Hesap bazlıdır; seçili araçtan bağımsızdır.',
      ),
      gap12,
      AsyncBody<List<NavJourney>>(
        value: value,
        onRetry: () => ref.invalidate(navJourneysProvider),
        builder: (context, list) => list.isEmpty
            ? const NoteCard(
                key: Key('nav_empty'),
                text: 'Navigasyon entegrasyon kaydı yok.',
              )
            : SectionLabel('Kayıtlar (${list.length})'),
      ),
    ];
    final slivers = <Widget>[
      if (data != null && data.isNotEmpty)
        SliverList.builder(
          itemCount: data.length,
          itemBuilder: (context, i) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _NavCard(key: ValueKey('nav_item_$i'), journey: data[i]),
          ),
        ),
    ];
    return _ViewParts(children, slivers);
  }
}

class _NavCard extends StatelessWidget {
  const _NavCard({super.key, required this.journey});

  final NavJourney journey;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final j = journey;
    String point(NavPoint p) => p.label ?? p.area;
    String weather(NavPoint p) {
      final parts = <String>[
        if (p.temperature != null)
          '${fmtNum(p.temperature!)}°${(p.temperatureType ?? 'C').toUpperCase().startsWith('F') ? 'F' : 'C'}',
        if (p.weatherStatus != null) p.weatherStatus!,
      ];
      return parts.join(' ');
    }

    final w = weather(j.start);
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(fmtTimeRange(j.startedAt, j.arrivedAt), style: t.rowSub),
          const SizedBox(height: 4),
          Text(
            '${point(j.start)} → ${point(j.arrival)}',
            style: t.rowTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          Text('${j.start.area} → ${j.arrival.area}', style: t.rowSub),
          const SizedBox(height: 4),
          Text(
            [
              fmtKmOrDash(j.routeDistanceKm),
              fmtSpeedOrDash(j.averageSpeedKmh),
              if (j.waypointCount > 0) '${j.waypointCount} ara durak',
              if (w.isNotEmpty) w,
            ].join(' · '),
            style: t.rowSub,
          ),
        ],
      ),
    );
  }
}

class _InsightsLink extends StatelessWidget {
  const _InsightsLink();

  @override
  Widget build(BuildContext context) {
    return GroupedList(
      children: [
        ListRow(
          key: const Key('row_driving_insights'),
          icon: CupertinoIcons.chart_bar_alt_fill,
          iconColor: RowIconColors.location,
          title: 'Sürüş içgörüleri',
          subtitle: 'Aylık özet, alışkanlıklar ve topluluk karşılaştırması',
          chevron: true,
          onTap: () => context.push(AppRoutes.drivingInsights),
        ),
      ],
    );
  }
}
