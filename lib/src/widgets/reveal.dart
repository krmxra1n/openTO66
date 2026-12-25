/// Ekran açılışında öğeyi yumuşakça yerine oturtan geçiş (bir kez).
/// Sistemde "hareketi azalt" açıksa doğrudan son hâli çizilir.
library;

import 'package:flutter/material.dart';

class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.index, required this.child});

  /// Sıra: sonraki öğeler çok az gecikmeyle gelir.
  final int index;
  final Widget child;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 360 + 35 * widget.index.clamp(0, 8)),
  );
  late final Animation<double> _a = CurvedAnimation(
    parent: _c,
    curve: Interval(
      .10 * widget.index.clamp(0, 8) / 2,
      1,
      curve: Curves.easeOutCubic,
    ),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _a,
    child: AnimatedBuilder(
      animation: _a,
      builder: (_, child) => Transform.translate(
        offset: Offset(0, 14 * (1 - _a.value)),
        child: child,
      ),
      child: widget.child,
    ),
  );
}
