/// 24 parçalı batarya çubuğu (spec §5): aralık 3, yükseklik 6, radius 3.
/// Dolu parçalar `green`; ≤%20 `orange`, ≤%10 `red`; boşlar `track`.
///
/// [charging] açıkken dolmakta olan ilk boş parça yeşil nabız gibi yanıp söner.
/// Sistem "hareketi azalt" ayarı açıksa animasyon durur, parça yarı dolu kalır.
library;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class SegmentedBatteryBar extends StatefulWidget {
  const SegmentedBatteryBar({
    super.key,
    required this.percent,
    this.charging = false,
  });

  /// 0–100; null → tüm parçalar boş.
  final int? percent;

  /// Araç şarj oluyorsa true.
  final bool charging;

  static const int segments = 24;

  /// Dolu parça sayısı (yuvarlanır; %0'dan büyükse en az 1).
  static int filledCount(int? percent) {
    if (percent == null) return 0;
    final p = percent.clamp(0, 100);
    final n = (p / 100 * segments).round();
    return p > 0 && n == 0 ? 1 : n;
  }

  @override
  State<SegmentedBatteryBar> createState() => _SegmentedBatteryBarState();
}

class _SegmentedBatteryBarState extends State<SegmentedBatteryBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(SegmentedBatteryBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final shouldRun = widget.charging && !reduceMotion;
    if (shouldRun && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!shouldRun && _pulse.isAnimating) {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = widget.percent;
    final on = SegmentedBatteryBar.filledCount(p);
    final charging = widget.charging;
    final fill = charging
        ? t.green
        : (p != null && p <= 10)
        ? t.red
        : (p != null && p <= 20)
        ? t.orange
        : t.green;
    // Şarjda dolmakta olan parça (doluysa yok).
    final pulseIndex = charging && on < SegmentedBatteryBar.segments ? on : -1;
    final label = p == null
        ? 'Batarya bilgisi yok'
        : charging
        ? 'Batarya yüzde $p, şarj oluyor'
        : 'Batarya yüzde $p';
    return Semantics(
      label: label,
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _pulse,
          builder: (context, _) {
            final reduceMotion =
                MediaQuery.maybeDisableAnimationsOf(context) ?? false;
            final pulseColor = Color.lerp(
              t.track,
              t.green,
              reduceMotion ? 0.5 : 0.25 + 0.75 * _pulse.value,
            )!;
            return Row(
              children: [
                for (var i = 0; i < SegmentedBatteryBar.segments; i++) ...[
                  if (i > 0) const SizedBox(width: 3),
                  Expanded(
                    child: Container(
                      height: 6,
                      decoration: BoxDecoration(
                        color: i < on
                            ? fill
                            : i == pulseIndex
                            ? pulseColor
                            : t.track,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
