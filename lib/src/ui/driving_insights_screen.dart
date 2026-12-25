/// Sürüş içgörüleri: aylık özet, sürüş alışkanlıkları, dönem karşılaştırması
/// ve topluluk ortalaması. Yalnızca salt okunur sürüş verisi kullanır.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/drive_insights.dart';
import '../cloud/drive_models.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/grouped_list.dart';
import '../widgets/note_card.dart';
import 'drive_format.dart';
import 'drive_log_providers.dart';
import 'ui_utils.dart';

class DrivingInsightsScreen extends ConsumerWidget {
  const DrivingInsightsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    return ScreenScaffold(
      title: 'Sürüş içgörüleri',
      onRefresh: () => ref.refresh(driveInsightsProvider.future),
      children: [
        Text(
          'Bu ayki sürüşlerin, alışkanlıkların ve topluluk ortalamasıyla '
          'karşılaştırman.',
          style: t.bodySecondary,
        ),
        gap12,
        AsyncBody<DriveInsights>(
          value: ref.watch(driveInsightsProvider),
          onRetry: () => ref.invalidate(driveInsightsProvider),
          builder: (context, d) => _InsightsBody(data: d),
        ),
      ],
    );
  }
}

class _InsightsBody extends StatelessWidget {
  const _InsightsBody({required this.data});

  final DriveInsights data;

  @override
  Widget build(BuildContext context) {
    final d = data;
    final m = d.thisMonth;
    if (!d.hasData) {
      return const NoteCard(
        key: Key('insights_empty'),
        icon: CupertinoIcons.chart_bar_alt_fill,
        text: 'Bu araç için henüz sürüş içgörüsü yok.',
      );
    }
    final rows = <Widget>[
      if (m.preferredMode != null || m.preferredModeRatePct != null)
        ListRow(
          title: 'Tercih edilen sürüş modu',
          value: [
            driveModeLabel(m.preferredMode),
            if (m.preferredModeRatePct != null)
              fmtPctOrDash(m.preferredModeRatePct),
          ].join(' · '),
        ),
      if (m.airCondition != null)
        ListRow(title: 'Klima kullanımı', value: acUsageLabel(m.airCondition)),
      if (m.chargingType != null || m.chargingTypeRatePct != null)
        ListRow(
          title: 'Şarj türü',
          value: [
            chargeTypeLabel(m.chargingType),
            if (m.chargingTypeRatePct != null)
              fmtPctOrDash(m.chargingTypeRatePct),
          ].join(' · '),
        ),
    ];
    final c = d.lastCharge;
    final j = d.lastJourney;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (m.hasData) ...[
          const SectionLabel('Bu ay', padding: EdgeInsets.fromLTRB(4, 2, 4, 8)),
          _MonthStats(summary: m),
        ],
        if (rows.isNotEmpty) ...[
          const SectionLabel('Sürüş alışkanlıkları'),
          GroupedList(
            key: const Key('insights_habits'),
            inset: 14,
            children: rows,
          ),
        ],
        if (d.comparison.isNotEmpty) ...[
          const SectionLabel(
            'Geçen aya göre',
            padding: EdgeInsets.fromLTRB(4, 18, 4, 8),
          ),
          GroupedList(
            key: const Key('insights_comparison'),
            inset: 14,
            children: [
              for (final x in d.comparison)
                ListRow(title: x.label, value: _directionLabel(x.direction)),
            ],
          ),
        ],
        if (d.community.isNotEmpty &&
            d.community.any((x) => x.you != null || x.community != null)) ...[
          const SectionLabel('Toplulukla karşılaştırma'),
          GroupedList(
            key: const Key('insights_community'),
            inset: 14,
            children: [
              for (final x in d.community)
                ListRow(
                  title: x.label,
                  subtitle:
                      'Sen ${_communityValue(x, x.you)} · '
                      'Topluluk ${_communityValue(x, x.community)}',
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Text(
              'Topluluk değerleri servisin bildirdiği ortalamalardır.',
              style: context.tokens.statLabel,
            ),
          ),
        ],
        if (c != null) ...[
          const SectionLabel('Son şarj'),
          GroupedList(
            key: const Key('insights_last_charge'),
            inset: 14,
            children: [
              if (c.startedAt != null)
                ListRow(
                  title: 'Zaman',
                  value: fmtTimeRange(c.startedAt, c.endedAt),
                ),
              if (c.chargeType != null)
                ListRow(title: 'Tür', value: chargeTypeLabel(c.chargeType)),
              if (c.totalKwhAdded != null)
                ListRow(
                  title: 'Eklenen enerji',
                  value: fmtKwhOrDash(c.totalKwhAdded),
                ),
              if (c.totalPrice != null)
                ListRow(title: 'Tutar', value: _fmtPrice(c)),
              if (c.durationMin != null)
                ListRow(title: 'Süre', value: fmtMinutesOrDash(c.durationMin)),
              if (c.socStartPct != null || c.socEndPct != null)
                ListRow(
                  title: 'Batarya',
                  value: fmtSocRange(c.socStartPct, c.socEndPct),
                ),
              if (!c.place.isEmpty)
                ListRow(title: 'Konum', value: c.place.label),
            ],
          ),
        ],
        if (j != null) ...[
          const SectionLabel('Son yolculuk'),
          GroupedList(
            key: const Key('insights_last_journey'),
            inset: 14,
            children: [
              if (j.startedAt != null)
                ListRow(
                  title: 'Zaman',
                  value: fmtTimeRange(j.startedAt, j.endedAt),
                ),
              if (!j.start.isEmpty || !j.end.isEmpty)
                ListRow(
                  title: 'Güzergâh',
                  value: '${j.start.label} → ${j.end.label}',
                ),
              ListRow(title: 'Mesafe', value: fmtKmOrDash(j.distanceKm)),
              ListRow(title: 'Süre', value: fmtMinutesOrDash(j.durationMin)),
              ListRow(title: 'Ort. hız', value: fmtSpeedOrDash(j.avgSpeedKmh)),
              ListRow(
                title: 'Ort. tüketim',
                value: fmtConsumptionOrDash(j.avgKwhPer100Km),
              ),
            ],
          ),
        ],
        if (d.allTime.journeyCount != null ||
            d.allTime.totalKwhAdded != null) ...[
          const SectionLabel('Tüm zamanlar'),
          GlassCard(
            key: const Key('insights_all_time'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Wrap(
              spacing: 24,
              runSpacing: 8,
              children: [
                if (d.allTime.journeyCount != null)
                  _SmallStat(
                    label: 'Yolculuk',
                    value: '${d.allTime.journeyCount}',
                  ),
                if (d.allTime.totalKwhAdded != null)
                  _SmallStat(
                    label: 'Eklenen enerji',
                    value: fmtKwhOrDash(d.allTime.totalKwhAdded),
                  ),
                if (d.allTime.economyScore != null)
                  _SmallStat(
                    label: 'Ekonomi puanı',
                    value: fmtScoreOrDash(d.allTime.economyScore),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  static String _directionLabel(InsightDirection d) => switch (d) {
    InsightDirection.higher => '↑ Daha yüksek',
    InsightDirection.lower => '↓ Daha düşük',
    InsightDirection.equal => '= Aynı',
    InsightDirection.unknown => '—',
  };

  static String _communityValue(CommunityMetric m, double? v) {
    if (v == null) return '—';
    final whole = v == v.roundToDouble();
    return fmtNum(v, digits: whole ? 0 : 1);
  }

  static String _fmtPrice(DriveInsightLastCharge c) {
    final p = c.totalPrice;
    if (p == null) return '—';
    final currency = switch (c.currency?.toUpperCase()) {
      'TRY' || 'TL' => '₺',
      null || '' => '',
      final other => other,
    };
    final amount = fmtNum(p, digits: 2);
    return currency.isEmpty ? amount : '$amount $currency';
  }
}

class _MonthStats extends StatelessWidget {
  const _MonthStats({required this.summary});

  final DriveInsightSummary summary;

  @override
  Widget build(BuildContext context) {
    final s = summary;
    return GlassCard(
      key: const Key('insights_month'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: LayoutBuilder(
        builder: (context, c) {
          final w = (c.maxWidth - 12) / 2;
          final items = <(String, String)>[
            ('Yolculuk', s.journeyCount == null ? '—' : '${s.journeyCount}'),
            ('Mesafe', fmtKmOrDash(s.distanceKm)),
            (
              'Ort. tüketim',
              fmtConsumptionOrDash(s.monthlyAverageConsumptionKwh),
            ),
            ('Ekonomi puanı', fmtScoreOrDash(s.economyScore)),
            (
              'Sürüş süresi',
              s.drivingTimeHours == null
                  ? '—'
                  : '${fmtNum(s.drivingTimeHours!, digits: 1)} sa',
            ),
            (
              'Ort. yolculuk süresi',
              fmtMinutesOrDash(s.averageTripDurationMin),
            ),
          ];
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final (label, value) in items)
                SizedBox(
                  width: w,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(value, style: context.tokens.rowTitle),
                      const SizedBox(height: 2),
                      Text(label, style: context.tokens.statLabel),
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

class _SmallStat extends StatelessWidget {
  const _SmallStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value, style: t.rowTitle),
        const SizedBox(height: 2),
        Text(label, style: t.statLabel),
      ],
    );
  }
}
