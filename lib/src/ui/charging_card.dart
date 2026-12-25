/// Aracım ekranındaki şarj kartı (yalnızca şarjda / READY2CHARGE / INIT /
/// PRECHARGE / hata hâlinde). Dokununca Şarj ekranına gider.
///
/// Değerler aracın gönderdiği batarya verilerinden HESAPLANIR ve tahminidir.
library;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../charging/charge_estimator.dart';
import '../charging/charge_format.dart';
import '../charging/charge_models.dart';
import '../charging/charging_providers.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/status_chip.dart';

class ChargingCard extends ConsumerWidget {
  const ChargingCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snap = ref.watch(chargeSnapshotProvider);
    if (snap == null || snap.phase == ChargePhase.none) {
      return const SizedBox.shrink();
    }
    final t = context.tokens;

    final (Color accent, String title) = switch (snap.phase) {
      ChargePhase.charging => (
        t.green,
        snap.isPrecharge ? 'Şarj başlıyor' : 'Şarj oluyor',
      ),
      ChargePhase.ready => (
        t.label2,
        (snap.rawMode ?? '').toUpperCase() == 'CHRGMODE_INIT'
            ? 'Şarj hazırlanıyor'
            : 'Fiş takılı · şarja hazır',
      ),
      ChargePhase.error => (t.red, 'Şarj hatası'),
      ChargePhase.none => (t.label2, ''),
    };

    final body = <Widget>[
      Row(
        children: [
          Icon(CupertinoIcons.bolt_fill, size: 16, color: accent),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title,
              key: const Key('charging_title'),
              style: t.rowTitle.copyWith(
                color: snap.phase == ChargePhase.error ? t.red : null,
              ),
            ),
          ),
          if (snap.isCharging) _TypeChip(snap: snap),
        ],
      ),
      if (snap.isCharging) ...[
        const SizedBox(height: 10),
        _PowerLine(snap: snap),
        ..._etaLines(context, snap),
        ..._miniStats(context, snap),
      ],
      const SizedBox(height: 10),
      Text(
        _footer(snap),
        key: const Key('charging_footer'),
        style: t.statLabel.copyWith(color: t.label3),
      ),
    ];

    return Semantics(
      button: true,
      label: 'Şarj ayrıntıları',
      child: GestureDetector(
        key: const Key('charging_card'),
        behavior: HitTestBehavior.opaque,
        onTap: () => context.go('/vehicle/charging'),
        child: GlassCard(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: body,
          ),
        ),
      ),
    );
  }

  static String _footer(ChargeSnapshot s) {
    final at = s.dataAt;
    final ago = at == null ? null : 'araç verisi ${fmtAgoAt(at, now: s.now)}';
    if (s.isCharging) return ['Tahmini', ?ago].join(' · ');
    return ago == null ? '—' : ago[0].toUpperCase() + ago.substring(1);
  }

  static List<Widget> _etaLines(BuildContext context, ChargeSnapshot s) {
    final t = context.tokens;
    final eta = s.eta;
    if (eta == null) return const [];
    final line = eta.remaining == Duration.zero
        ? "%${s.targetPercent} hedefine ulaşıldı"
        : "%${s.targetPercent}'e ${fmtDuration(eta.remaining)} · ~${fmtClock(eta.finishAt)}";
    return [
      const SizedBox(height: 8),
      Text(
        line,
        key: const Key('charging_eta'),
        style: t.rowTitle.copyWith(fontSize: 14),
      ),
      if (eta.to80 != null &&
          s.targetPercent > ChargeEstimator.taperFromPercent)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            "%80'e ${fmtDuration(eta.to80)}",
            key: const Key('charging_eta80'),
            style: t.rowSub,
          ),
        ),
    ];
  }

  static List<Widget> _miniStats(BuildContext context, ChargeSnapshot s) {
    final t = context.tokens;
    final tot = s.totals;
    final parts = <String>[
      if (tot.addedKwh != null) fmtKwh(tot.addedKwh!, signed: true),
      if (tot.addedKm != null) fmtKmDelta(tot.addedKm!),
      if (tot.elapsed != null && tot.elapsed! > Duration.zero)
        fmtDuration(tot.elapsed),
    ];
    if (parts.isEmpty) return const [];
    return [
      const SizedBox(height: 6),
      Text(parts.join(' · '), key: const Key('charging_mini'), style: t.rowSub),
    ];
  }
}

/// Üst satırdaki tür hapı: "AC · yavaş" / "DC · hızlı" / "Ölçülüyor".
class _TypeChip extends StatelessWidget {
  const _TypeChip({required this.snap});

  final ChargeSnapshot snap;

  @override
  Widget build(BuildContext context) {
    final label = switch (snap.type) {
      ChargeType.ac => 'AC · yavaş',
      ChargeType.dc => 'DC · hızlı',
      ChargeType.unknown => 'Ölçülüyor',
    };
    return StatusChip(key: const Key('charging_type_chip'), label: label);
  }
}

/// Büyük güç değeri (+ menzil hızı) veya "ölçülüyor" açıklaması.
class _PowerLine extends StatelessWidget {
  const _PowerLine({required this.snap});

  final ChargeSnapshot snap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final kw = snap.powerKw;
    if (kw == null) {
      return Text(
        'Hız ölçülüyor — araç birkaç veri gönderince hesaplanır',
        key: const Key('charging_measuring'),
        style: t.note,
      );
    }
    final rate = snap.rangeRateKmPerHour;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(fmtKw(kw), key: const Key('charging_power'), style: t.rangeValue),
        if (rate != null) ...[
          const SizedBox(width: 10),
          Text(
            '+${rate.round()} km/sa',
            key: const Key('charging_rate'),
            style: t.rowSub.copyWith(fontSize: 13),
          ),
        ],
      ],
    );
  }
}
