/// Oturum grafiği: % – zaman çizgisi (yeşil çizgi + altında yumuşak dolgu).
/// Hedef % yatay kesikli çizgi (görünür aralıktaysa). X ekseninde başlangıç ve
/// "şimdi" saati ayrı Text'lerle gösterilir.
library;

import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../charging/charge_format.dart';
import '../charging/charge_models.dart';
import '../theme/app_theme.dart';

/// Grafikte çizilecek (zaman, yüzde) noktaları: % değeri olan örnekler.
List<(DateTime, int)> chargeChartPoints(List<ChargeSample> samples) => [
  for (final s in samples)
    if (s.soc != null) (s.at, s.soc!),
];

/// Grafik için yeterli veri var mı (≥ 2 farklı zamanlı nokta).
bool chargeChartHasData(List<ChargeSample> samples) {
  final pts = chargeChartPoints(samples);
  return pts.length >= 2 && pts.last.$1.isAfter(pts.first.$1);
}

class ChargeChart extends StatelessWidget {
  const ChargeChart({
    super.key,
    required this.samples,
    required this.targetPercent,
    this.height = 140,
    this.startKnown = true,
  });

  final List<ChargeSample> samples;
  final int targetPercent;
  final double height;

  /// false → başlangıç saati "≤" ile (en geç) gösterilir.
  final bool startKnown;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pts = chargeChartPoints(samples);
    if (pts.length < 2) return SizedBox(height: height);
    final start = pts.first.$1;
    final end = pts.last.$1;
    final range = _yRange(pts, targetPercent);
    final showTarget = targetPercent >= range.$1 && targetPercent <= range.$2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: height,
          child: CustomPaint(
            painter: _ChartPainter(
              points: pts,
              yMin: range.$1,
              yMax: range.$2,
              target: showTarget ? targetPercent : null,
              line: t.green,
              grid: t.separator,
              targetColor: t.label3,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '${startKnown ? '' : '≤ '}${fmtClock(start)}',
              key: const Key('charge_chart_start'),
              style: t.statLabel,
            ),
            if (showTarget) Text('Hedef %$targetPercent', style: t.statLabel),
            Text(
              '${fmtClock(end)} · şimdi',
              key: const Key('charge_chart_end'),
              style: t.statLabel,
            ),
          ],
        ),
      ],
    );
  }

  /// Y aralığı: veriye 2 puan pay; hedef yakınsa (≤ 25 puan) aralığa katılır.
  static (double, double) _yRange(List<(DateTime, int)> pts, int target) {
    var lo = pts.map((p) => p.$2).reduce((a, b) => a < b ? a : b).toDouble();
    var hi = pts.map((p) => p.$2).reduce((a, b) => a > b ? a : b).toDouble();
    if (target - hi <= 25 && target >= hi) hi = target.toDouble();
    lo = (lo - 2).clamp(0, 100);
    hi = (hi + 2).clamp(0, 100);
    if (hi - lo < 6) hi = (lo + 6).clamp(0, 100);
    return (lo, hi);
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.points,
    required this.yMin,
    required this.yMax,
    required this.target,
    required this.line,
    required this.grid,
    required this.targetColor,
  });

  final List<(DateTime, int)> points;
  final double yMin;
  final double yMax;
  final int? target;
  final Color line;
  final Color grid;
  final Color targetColor;

  @override
  void paint(Canvas canvas, Size size) {
    const padX = 6.0;
    const padY = 8.0;
    final w = size.width - padX * 2;
    final h = size.height - padY * 2;
    final t0 = points.first.$1.millisecondsSinceEpoch.toDouble();
    final span = points.last.$1.millisecondsSinceEpoch - t0;
    if (span <= 0 || yMax <= yMin) return;

    Offset at(DateTime time, num v) => Offset(
      padX + (time.millisecondsSinceEpoch - t0) / span * w,
      padY + (1 - (v - yMin) / (yMax - yMin)) * h,
    );

    // Yatay kılavuz çizgileri.
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 0.5;
    for (var i = 0; i <= 2; i++) {
      final y = padY + h * i / 2;
      canvas.drawLine(Offset(padX, y), Offset(padX + w, y), gridPaint);
    }

    // Hedef: kesikli yatay çizgi.
    final tg = target;
    if (tg != null) {
      final y = at(points.first.$1, tg).dy;
      final path = Path()
        ..moveTo(padX, y)
        ..lineTo(padX + w, y);
      final dashPaint = Paint()
        ..color = targetColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;
      for (final PathMetric m in path.computeMetrics()) {
        var d = 0.0;
        while (d < m.length) {
          canvas.drawPath(
            m.extractPath(d, (d + 5).clamp(0, m.length)),
            dashPaint,
          );
          d += 9;
        }
      }
    }

    // Çizgi + dolgu.
    final linePath = Path();
    for (var i = 0; i < points.length; i++) {
      final o = at(points[i].$1, points[i].$2);
      if (i == 0) {
        linePath.moveTo(o.dx, o.dy);
      } else {
        linePath.lineTo(o.dx, o.dy);
      }
    }
    final last = at(points.last.$1, points.last.$2);
    final first = at(points.first.$1, points.first.$2);
    final fillPath = Path.from(linePath)
      ..lineTo(last.dx, padY + h)
      ..lineTo(first.dx, padY + h)
      ..close();
    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [line.withValues(alpha: .28), line.withValues(alpha: 0)],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );
    canvas.drawPath(
      linePath,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    // Son nokta.
    canvas.drawCircle(last, 6, Paint()..color = line.withValues(alpha: .25));
    canvas.drawCircle(last, 3.5, Paint()..color = line);
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.points != points ||
      old.yMin != yMin ||
      old.yMax != yMax ||
      old.target != target ||
      old.line != line ||
      old.grid != grid ||
      old.targetColor != targetColor;
}
