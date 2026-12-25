/// "Aracı çalıştır" şeridi: yanlışlıkla tetiklenmesin diye basılı tutulur.
library;

import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoIcons;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'glass_card.dart';

/// 1 sn basılı tutunca çalışan düğme; dolan şerit ilerlemeyi gösterir.
class HoldBar extends StatefulWidget {
  const HoldBar({
    super.key,
    required this.running,
    required this.started,
    required this.onHeld,
  });

  final bool running;
  final bool started;
  final VoidCallback? onHeld;

  @override
  State<HoldBar> createState() => _HoldBarState();
}

class _HoldBarState extends State<HoldBar> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(
        vsync: this,
        duration: const Duration(seconds: 1),
        reverseDuration: const Duration(milliseconds: 200),
      )..addStatusListener((s) {
        if (s == AnimationStatus.completed) {
          _c.value = 0;
          widget.onHeld?.call();
        }
      });

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _release() {
    if (_c.isAnimating) _c.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final enabled = widget.onHeld != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: 'Aracı çalıştır, basılı tutun',
      onLongPress: widget.onHeld,
      excludeSemantics: true,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: enabled ? (_) => _c.forward() : null,
        onPointerUp: (_) => _release(),
        onPointerCancel: (_) => _release(),
        child: GlassCard(
          child: SizedBox(
            height: 62,
            child: Stack(
              children: [
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _c,
                    builder: (_, _) => FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: _c.value,
                      child: ColoredBox(color: t.green.withValues(alpha: .28)),
                    ),
                  ),
                ),
                Positioned.fill(
                  left: 14,
                  right: 14,
                  child: Row(
                    children: [
                      if (widget.running)
                        const CupertinoActivityIndicator(radius: 11)
                      else
                        Icon(
                          CupertinoIcons.power,
                          size: 22,
                          color: widget.started ? t.green : t.label,
                        ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text('Aracı çalıştır', style: t.rowTitle),
                      ),
                      Text(
                        widget.started ? 'Sürüşe hazır' : 'Basılı tutun',
                        style: t.rowSub,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
