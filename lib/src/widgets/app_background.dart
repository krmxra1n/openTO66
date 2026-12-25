/// Her ekranın kökü: tema gradyanı + glow + (isteğe bağlı) alt kenar kaybolması.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child, this.fadeBottom = true});

  final Widget child;

  /// Alt kenarda 56 px yumuşak kaybolma (iOS hissi). Sabit alt buton olan
  /// ekranlarda (iklim) kapatılır.
  final bool fadeBottom;

  static const double fadeHeight = 56;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: t.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: CustomPaint(painter: _BackgroundPainter(t))),
          Positioned.fill(child: child),
          if (fadeBottom)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: fadeHeight,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [t.bgBottom.withValues(alpha: 0), t.bgBottom],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BackgroundPainter extends CustomPainter {
  _BackgroundPainter(this.t);

  final AppTokens t;

  /// CSS `radial-gradient(rx ry at cx cy, color, transparent stop)` eşdeğeri.
  void _glow(
    Canvas canvas,
    Size size, {
    required double rx,
    required double ry,
    required double cx,
    required double cy,
    required Color color,
    required double stop,
  }) {
    canvas.save();
    canvas.translate(size.width * cx, size.height * cy);
    canvas.scale(size.width * rx, size.height * ry);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [color, color.withValues(alpha: 0)],
        stops: [0, stop],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: 1));
    canvas.drawCircle(Offset.zero, 1, paint);
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [t.bgTop, t.bgMid, t.bgBottom],
          stops: const [0, .48, 1],
        ).createShader(rect),
    );
    if (t.isDark) {
      // Sağ üstte ek mavi glow.
      _glow(
        canvas,
        size,
        rx: .9,
        ry: .4,
        cx: .7,
        cy: 0,
        color: t.glowAccent,
        stop: .7,
      );
      // Araç arkası glow.
      _glow(
        canvas,
        size,
        rx: .55,
        ry: .30,
        cx: .5,
        cy: .28,
        color: t.glow,
        stop: .72,
      );
    } else {
      _glow(
        canvas,
        size,
        rx: .60,
        ry: .34,
        cx: .5,
        cy: .26,
        color: t.glow,
        stop: .7,
      );
    }
  }

  @override
  bool shouldRepaint(_BackgroundPainter old) => old.t != t;
}
