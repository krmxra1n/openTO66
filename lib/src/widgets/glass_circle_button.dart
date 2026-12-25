/// Yuvarlak "cam" buton: çap 40 (üst bar), 56 (hızlı eylem), 58 (±), 62 (komut).
///
/// `onPressed == null` → pasif görünüm (opacity .42). [GlassCircleButton.decorative]
/// yalnızca dekoratif önizleme içindir: tıklanamaz, erişilebilirlik ağacından
/// çıkarılır, handler taşımaz.
library;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class GlassCircleButton extends StatefulWidget {
  const GlassCircleButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.size = 40,
    this.iconSize,
    this.iconColor,
    this.semanticLabel,
  }) : decorative = false;

  /// Dekoratif, soluk, tıklanamaz önizleme (handler YOK, semantics yok).
  const GlassCircleButton.decorative({
    super.key,
    required this.icon,
    this.size = 62,
    this.iconSize,
  }) : onPressed = null,
       iconColor = null,
       semanticLabel = null,
       decorative = true;

  final IconData icon;
  final VoidCallback? onPressed;
  final double size;
  final double? iconSize;
  final Color? iconColor;
  final String? semanticLabel;
  final bool decorative;

  /// Simge ölçüleri: 40 → 20, diğerleri ~%38.
  double get _iconSize => iconSize ?? (size <= 40 ? 20 : size * .38);

  @override
  State<GlassCircleButton> createState() => _GlassCircleButtonState();
}

class _GlassCircleButtonState extends State<GlassCircleButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final enabled = widget.onPressed != null;

    Widget circle = AnimatedScale(
      scale: _down && enabled ? .92 : 1,
      duration: const Duration(milliseconds: 90),
      child: Container(
        width: widget.size,
        height: widget.size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: t.button,
          border: Border.all(color: t.buttonStroke, width: 0.5),
          boxShadow: t.buttonShadow,
        ),
        child: Icon(
          widget.icon,
          size: widget._iconSize,
          color: widget.iconColor ?? t.label,
        ),
      ),
    );

    circle = Opacity(opacity: enabled ? 1 : .42, child: circle);

    if (widget.decorative) {
      return ExcludeSemantics(child: IgnorePointer(child: circle));
    }

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapCancel: enabled ? () => setState(() => _down = false) : null,
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTap: widget.onPressed,
        child: circle,
      ),
    );
  }
}
