/// Sıcaklık kadranı (spec §5 TempDial): 270° yay (135°'den başlar), uçlar yuvarlak.
/// Zemin `track`, dolgu #5AC8FA → #34C759 → #FF9500. Ortada sıcaklık + etiket.
///
/// `onChanged == null` ise kadran pasiftir (dokunmatik sürükleme kapalı).
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class TempDial extends StatelessWidget {
  const TempDial({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.size = 270,
    this.label = 'Hedef sıcaklık',
  });

  /// Seçili hedef sıcaklık (°C).
  final double value;
  final double min;
  final double max;

  /// Tam sayı adımlarla yeni değer; null → pasif.
  final ValueChanged<double>? onChanged;
  final double size;
  final String label;

  static const double _startDeg = 135;
  static const double _sweepDeg = 270;

  double get _fraction =>
      max <= min ? 0 : ((value - min) / (max - min)).clamp(0.0, 1.0);

  /// Dokunma noktasından (merkeze göre) değer üretir.
  double _valueAt(Offset local) {
    final c = Offset(size / 2, size / 2);
    final d = local - c;
    var deg = math.atan2(d.dy, d.dx) * 180 / math.pi; // saat yönü pozitif
    if (deg < 0) deg += 360;
    var rel = (deg - _startDeg) % 360;
    if (rel < 0) rel += 360;
    double frac;
    if (rel <= _sweepDeg) {
      frac = rel / _sweepDeg;
    } else {
      // Alt boşluk: en yakın uca yapış.
      frac = rel > (_sweepDeg + 360) / 2 ? 0 : 1;
    }
    return (min + frac * (max - min)).roundToDouble();
  }

  void _handle(Offset local) {
    final cb = onChanged;
    if (cb == null) return;
    final v = _valueAt(local).clamp(min, max);
    if (v != value) cb(v);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final enabled = onChanged != null;
    final dial = SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _DialPainter(fraction: _fraction, track: t.track),
            ),
          ),
          Positioned.fill(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(value.round().toString(), style: t.dialNumber),
                    Padding(
                      padding: const EdgeInsets.only(left: 2, top: 6),
                      child: Text('°', style: t.dialDegree),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(label, style: t.bodySecondary.copyWith(fontSize: 13)),
              ],
            ),
          ),
        ],
      ),
    );

    return Semantics(
      label: '$label ${value.round()} derece',
      value: '${value.round()}',
      increasedValue: enabled && value < max ? '${value.round() + 1}' : null,
      decreasedValue: enabled && value > min ? '${value.round() - 1}' : null,
      onIncrease: enabled && value < max ? () => onChanged!(value + 1) : null,
      onDecrease: enabled && value > min ? () => onChanged!(value - 1) : null,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: enabled ? (d) => _handle(d.localPosition) : null,
          onPanUpdate: enabled ? (d) => _handle(d.localPosition) : null,
          onTapDown: enabled ? (d) => _handle(d.localPosition) : null,
          child: dial,
        ),
      ),
    );
  }
}

class _DialPainter extends CustomPainter {
  _DialPainter({required this.fraction, required this.track});

  final double fraction;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    // viewBox 230: r=100, stroke=10.
    final k = size.width / 230;
    final center = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCircle(center: center, radius: 100 * k);
    const start = TempDial._startDeg * math.pi / 180;
    const sweep = TempDial._sweepDeg * math.pi / 180;

    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10 * k
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, start, sweep, false, base..color = track);

    if (fraction > 0) {
      final fill = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10 * k
        ..strokeCap = StrokeCap.round
        ..shader = const LinearGradient(
          colors: [Color(0xFF5AC8FA), Color(0xFF34C759), Color(0xFFFF9500)],
          stops: [0, .55, 1],
        ).createShader(rect);
      canvas.drawArc(rect, start, sweep * fraction, false, fill);
    }
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.fraction != fraction || old.track != track;
}
