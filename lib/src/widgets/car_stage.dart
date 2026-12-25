/// Araç sahnesi: [CarPainter] çiziminin aracın durumuna göre hareketi.
///
/// Kapılar, bagaj, farlar ve şarj kablosu [CarPose] ile `charging` değerini
/// izler. İlk çizimde duruş hazır gelir; geçiş yalnızca değişimde oynar.
/// Sistemde "hareketi azalt" açıksa geçişler anında olur.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../ui/appearance/car_catalog.dart';
import '../ui/car_pose.dart';
import 'car_painter.dart';

class CarStage extends StatefulWidget {
  const CarStage({
    super.key,
    required this.model,
    required this.color,
    this.pose = const CarPose(),
    this.charging = false,
    this.height,
    this.bleed = 0,
  });

  final CarModel model;
  final CarColorSpec color;

  /// Kapı, bagaj ve ışık duruşu.
  final CarPose pose;

  /// Şarj görünümü (fiş takılı, enerji akıyor).
  final bool charging;

  /// `null` → genişliğe göre tam boy sahne; verilirse bu yüksekliğe sığar.
  final double? height;

  /// Üst öğenin yatay dolgusu kadar dışarı taşma.
  final double bleed;

  @override
  State<CarStage> createState() => CarStageState();
}

@visibleForTesting
class CarStageState extends State<CarStage> with TickerProviderStateMixin {
  late final _doors = _controller(700);
  late final _trunk = _controller(900);
  late final _charge = _controller(1100);
  late final _light = _controller(420);

  /// Kilitlenip açılınca iki kez yanıp sönme; 1 → bitti.
  late final _flash = _controller(1100)..value = 1;
  late final _flow = _controller(1900);
  late final Listenable _all = Listenable.merge([
    _doors,
    _trunk,
    _charge,
    _light,
    _flash,
    _flow,
  ]);

  bool _reduce = false;
  bool _started = false;

  AnimationController _controller(int ms) => AnimationController(
    vsync: this,
    duration: Duration(milliseconds: ms),
  );

  @visibleForTesting
  double get doorsValue => _doors.value;
  @visibleForTesting
  double get trunkValue => _trunk.value;
  @visibleForTesting
  double get chargeValue => _charge.value;
  @visibleForTesting
  double get lightValue => _light.value;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _sync(animate: _started && !_reduce);
    _started = true;
  }

  @override
  void didUpdateWidget(CarStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final locked = widget.pose.locked;
    if (!_reduce && locked != null && locked != oldWidget.pose.locked) {
      _flash.forward(from: 0);
    }
    _sync(animate: !_reduce);
  }

  void _sync({required bool animate}) {
    void go(AnimationController c, bool on) {
      final to = on ? 1.0 : 0.0;
      if (!animate) {
        c.value = to;
      } else if (c.value != to || c.isAnimating) {
        c.animateTo(to, curve: Curves.easeInOutCubic);
      }
    }

    go(_doors, widget.pose.doorsOpen);
    go(_trunk, widget.pose.trunkOpen);
    go(_charge, widget.charging);
    go(_light, widget.pose.started);
    if (_reduce) _flash.value = 1;
    if (widget.charging && !_reduce) {
      if (!_flow.isAnimating) _flow.repeat();
    } else {
      _flow.stop();
    }
  }

  @override
  void dispose() {
    for (final c in [_doors, _trunk, _charge, _light, _flash, _flow]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _label => [
    '${widget.color.name} ${widget.model.displayName}',
    if (widget.pose.trunkOpen) 'bagaj açık',
    if (widget.pose.doorsOpen) 'kilit açık',
    if (widget.charging) 'şarj oluyor',
  ].join(', ');

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return LayoutBuilder(
      builder: (context, c) {
        var w = c.maxWidth + widget.bleed * 2;
        var h = w / CarPainter.aspect;
        final maxH = widget.height;
        if (maxH != null && h > maxH) {
          h = maxH;
          w = h * CarPainter.aspect;
        }
        return Semantics(
          image: true,
          label: _label,
          child: SizedBox(
            height: h,
            child: OverflowBox(
              minWidth: w,
              maxWidth: w,
              minHeight: h,
              maxHeight: h,
              child: AnimatedBuilder(
                animation: _all,
                builder: (context, _) {
                  final flash = _flash.value < 1
                      ? math
                            .pow(math.sin(_flash.value * 2 * math.pi), 2)
                            .toDouble()
                      : 0.0;
                  return CustomPaint(
                    key: const Key('car_stage_canvas'),
                    size: Size(w, h),
                    painter: CarPainter(
                      model: widget.model,
                      color: widget.color.swatch,
                      accent: t.green,
                      doors: _doors.value,
                      trunk: _trunk.value,
                      charge: _charge.value,
                      light: math.max(flash, _light.value),
                      beam: _light.value,
                      flow: widget.charging && !_reduce ? _flow.value : null,
                      dark: t.isDark,
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
