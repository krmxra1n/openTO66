/// "Cam" kart: radius 20, BackdropFilter blur 20, 0.5 px stroke (spec §5).
library;

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding,
    this.radius = 20,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double radius;

  /// Varsayılan `card` yerine özel dolgu (ör. uyarı kartları).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final r = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color ?? t.card,
            borderRadius: r,
            border: Border.all(color: t.cardStroke, width: 0.5),
          ),
          child: padding == null
              ? child
              : Padding(padding: padding!, child: child),
        ),
      ),
    );
  }
}
