/// Şarj halkası: TempDial ile aynı 270° dil (135°'den başlar), yeşil dolgu.
/// Ortada "%48", altında menzil; hedef % halka üzerinde ince işaretle gösterilir.
///
/// Salt gösterge: dokunma/sürükleme YOKTUR; hedef yalnızca tahmindir.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class ChargeRing extends StatelessWidget {
  const ChargeRing({
    super.key,
    required this.percent,
    required this.targetPercent,
    this.subtitle,
    this.size = 236,
  });

  /// Güncel batarya yüzdesi (null → boş halka, "—").
  final int? percent;

  /// Tahmin hedefi (halka üzerinde işaret).
  final int targetPercent;

  /// Yüzdenin altındaki metin (örn. "115 km").
  final String? subtitle;
  final double size;

  static const double _startDeg = 135;
  static const double _sweepDeg = 270;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = percent;
    final fraction = p == null ? 0.0 : (p.clamp(0, 100) / 100);
    return Semantics(
      label: p == null
          ? 'Batarya bilgisi yok'
          : 'Batarya yüzde $p, tahmin hedefi yüzde $targetPercent',
      child: ExcludeSemantics(
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _RingPainter(
                    fraction: fraction,
                    target: targetPercent.clamp(0, 100) / 100,
                    track: t.track,
                    fill: t.green,
                    marker: t.label,
                  ),
                ),
              ),
              Positioned.fill(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        if (p != null) Text('%', style: t.bigPercentUnit),
                        const SizedBox(width: 2),
                        Text(p?.toString() ?? '—', style: t.bigPercent),
                      ],
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle!,
                        key: const Key('charge_ring_subtitle'),
                        style: t.rowTitle.copyWith(color: t.label2),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.fraction,
    required this.target,
    required this.track,
    required this.fill,
    required this.marker,
  });

  final double fraction;
  final double target;
  final Color track;
  final Color fill;
  final Color marker;

  @override
  void paint(Canvas canvas, Size size) {
    // viewBox 230: r=100, stroke=10 (TempDial ile aynı oran).
    final k = size.width / 230;
    final center = Offset(size.width / 2, size.height / 2);
    final r = 100 * k;
    final rect = Rect.fromCircle(center: center, radius: r);
    const start = ChargeRing._startDeg * math.pi / 180;
    const sweep = ChargeRing._sweepDeg * math.pi / 180;

    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10 * k
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, start, sweep, false, base..color = track);

    if (fraction > 0) {
      final f = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10 * k
        ..strokeCap = StrokeCap.round
        ..color = fill;
      canvas.drawArc(rect, start, sweep * fraction, false, f);
    }

    // Hedef işareti: halkayı kesen ince radyal çizgi.
    final angle = start + sweep * target;
    final inner = Offset(
      center.dx + math.cos(angle) * (r - 11 * k),
      center.dy + math.sin(angle) * (r - 11 * k),
    );
    final outer = Offset(
      center.dx + math.cos(angle) * (r + 11 * k),
      center.dy + math.sin(angle) * (r + 11 * k),
    );
    canvas.drawLine(
      inner,
      outer,
      Paint()
        ..color = marker
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction ||
      old.target != target ||
      old.track != track ||
      old.fill != fill ||
      old.marker != marker;
}
