/// Markasız, vektör araç çizimi (yandan görünüm, önü solda).
///
/// Hiçbir üreticinin görseli kullanılmaz; gövde [CarModel] biçimine ve
/// [CarColorSpec] rengine göre kodla çizilir. Koordinatlar [CarPainter.design]
/// kutusuna göredir ve verilen alana ölçeklenir.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ui/appearance/car_catalog.dart';

/// Gövde biçimine özgü noktalar.
class _Shape {
  const _Shape({
    required this.hood,
    required this.windshieldTop,
    required this.roofRear,
    required this.tailTop,
    required this.tail,
    required this.hatchHinge,
    required this.hatchAngle,
    required this.port,
  });

  /// Ön cam tabanı.
  final Offset hood;
  final Offset windshieldTop;
  final Offset roofRear;

  /// Arka camın alt ucu.
  final Offset tailTop;
  final Offset tail;
  final Offset hatchHinge;

  /// Bagaj tam açıkken dönüş (radyan, yukarı).
  final double hatchAngle;
  final Offset port;

  static _Shape of(CarModel m) => switch (m) {
    CarModel.suv => const _Shape(
      hood: Offset(122, 98),
      windshieldTop: Offset(168, 60),
      roofRear: Offset(296, 58),
      tailTop: Offset(342, 98),
      tail: Offset(354, 112),
      hatchHinge: Offset(300, 59),
      hatchAngle: 1.15,
      port: Offset(327, 116),
    ),
    CarModel.sedan => const _Shape(
      hood: Offset(118, 106),
      windshieldTop: Offset(174, 72),
      roofRear: Offset(258, 73),
      tailTop: Offset(338, 102),
      tail: Offset(358, 108),
      hatchHinge: Offset(272, 76),
      hatchAngle: .75,
      port: Offset(330, 118),
    ),
  };
}

class CarPainter extends CustomPainter {
  const CarPainter({
    required this.model,
    required this.color,
    required this.accent,
    this.doors = 0,
    this.trunk = 0,
    this.charge = 0,
    this.light = 0,
    this.beam = 0,
    this.flow,
    this.dark = false,
  });

  /// Çizim kutusu; oranı sahnenin en-boy oranıdır.
  static const Size design = Size(400, 212);
  static const double aspect = 400 / 212;

  static const Offset _front = Offset(98, 160);
  static const Offset _rear = Offset(300, 160);
  static const double _wheel = 26;

  final CarModel model;
  final Color color;

  /// Şarj vurgusu.
  final Color accent;

  /// 0 kapalı … 1 açık.
  final double doors;
  final double trunk;
  final double charge;

  /// Far parlaklığı ve zemine düşen ışık (0–1).
  final double light;
  final double beam;

  /// Kabloda akan enerjinin konumu (0–1); `null` → akış yok.
  final double? flow;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width / design.width, size.height / design.height);
    canvas.save();
    canvas.translate(
      (size.width - design.width * s) / 2,
      (size.height - design.height * s) / 2,
    );
    canvas.scale(s);
    final shape = _Shape.of(model);
    final body = _body(shape);

    _ground(canvas);
    if (beam > 0) _beam(canvas);
    _cavity(canvas, shape, body);
    _shell(canvas, shape, body);
    _hatch(canvas, shape, body);
    _cabin(canvas, shape, body);
    _wheelAt(canvas, _front);
    _wheelAt(canvas, _rear);
    _lamps(canvas, shape);
    if (charge > 0) _charging(canvas, shape);
    canvas.restore();
  }

  // ---- gövde ---------------------------------------------------------------

  Path _body(_Shape s) {
    const arch = _wheel + 5;
    return Path()
      ..moveTo(44, 168)
      ..quadraticBezierTo(34, 164, 35, 144)
      ..quadraticBezierTo(35, 122, 48, 114)
      ..quadraticBezierTo(80, s.hood.dy + 2, s.hood.dx, s.hood.dy)
      ..lineTo(s.windshieldTop.dx - 8, s.windshieldTop.dy + 6)
      ..quadraticBezierTo(
        s.windshieldTop.dx + 4,
        s.windshieldTop.dy - 6,
        s.windshieldTop.dx + 34,
        s.windshieldTop.dy - 8,
      )
      ..quadraticBezierTo(
        s.roofRear.dx - 20,
        s.roofRear.dy - 9,
        s.roofRear.dx + 6,
        s.roofRear.dy + 2,
      )
      ..quadraticBezierTo(
        s.tailTop.dx - 10,
        s.tailTop.dy - 18,
        s.tailTop.dx,
        s.tailTop.dy,
      )
      ..lineTo(s.tail.dx, s.tail.dy)
      ..quadraticBezierTo(368, 140, 361, 162)
      ..quadraticBezierTo(359, 168, 350, 168)
      ..lineTo(_rear.dx + arch, 168)
      ..arcToPoint(
        Offset(_rear.dx - arch, 168),
        radius: const Radius.circular(arch),
        clockwise: false,
      )
      ..lineTo(_front.dx + arch, 168)
      ..arcToPoint(
        Offset(_front.dx - arch, 168),
        radius: const Radius.circular(arch),
        clockwise: false,
      )
      ..close();
  }

  /// Bagaj kapağının kapladığı bölge (gövdeyle kesiştirilir).
  Path _hatchArea(_Shape s, Path body) {
    final cut = Path()
      ..moveTo(s.hatchHinge.dx, s.hatchHinge.dy - 14)
      ..lineTo(400, s.hatchHinge.dy - 14)
      ..lineTo(400, 134)
      ..lineTo(s.tail.dx - 14, 134)
      ..lineTo(s.tailTop.dx - 14, s.tailTop.dy + 2)
      ..close();
    return Path.combine(PathOperation.intersect, body, cut);
  }

  Paint _paintwork() {
    final hsl = HSLColor.fromColor(color);
    Color tone(double d) =>
        hsl.withLightness((hsl.lightness + d).clamp(0.0, 1.0)).toColor();
    return Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [tone(.13), color, tone(-.05), tone(-.14)],
        stops: const [0, .42, .7, 1],
      ).createShader(const Rect.fromLTRB(30, 48, 368, 170));
  }

  Paint get _edge => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1
    ..color = dark
        ? Colors.white.withValues(alpha: .22)
        : Colors.black.withValues(alpha: .20);

  Paint get _seam => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1
    ..color = color.computeLuminance() < .08
        ? Colors.white.withValues(alpha: .20)
        : Colors.black.withValues(alpha: .26);

  /// Açık kapı/bagajın ardında görünen iç mekân.
  void _cavity(Canvas canvas, _Shape s, Path body) {
    if (trunk <= 0 && doors <= 0) return;
    canvas.drawPath(body, Paint()..color = const Color(0xFF24262B));
  }

  void _shell(Canvas canvas, _Shape s, Path body) {
    var shell = body;
    if (trunk > 0) {
      shell = Path.combine(
        PathOperation.difference,
        shell,
        _hatchArea(s, body),
      );
    }
    if (doors > 0) {
      for (final d in _doorAreas(s, body)) {
        shell = Path.combine(PathOperation.difference, shell, d.$1);
      }
    }
    canvas.drawPath(shell, _paintwork());
    canvas.drawPath(shell, _edge);
    // Alt etek ve bel çizgisi.
    canvas.save();
    canvas.clipPath(shell);
    canvas.drawRect(
      const Rect.fromLTRB(30, 157, 370, 172),
      Paint()..color = const Color(0xFF1B1D21).withValues(alpha: .82),
    );
    canvas.drawLine(
      const Offset(60, 124),
      const Offset(352, 120),
      Paint()
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: .20),
    );
    canvas.restore();
  }

  void _hatch(Canvas canvas, _Shape s, Path body) {
    final area = _hatchArea(s, body);
    if (trunk <= 0) {
      canvas.save();
      canvas.clipPath(body);
      canvas.drawPath(area, _seam);
      canvas.restore();
      return;
    }
    canvas.save();
    canvas.translate(s.hatchHinge.dx, s.hatchHinge.dy);
    canvas.rotate(-s.hatchAngle * trunk);
    canvas.translate(-s.hatchHinge.dx, -s.hatchHinge.dy);
    canvas.drawPath(area, _paintwork());
    canvas.drawPath(area, _edge);
    canvas.restore();
  }

  // ---- camlar ve kapılar ---------------------------------------------------

  /// Cam bandı: ön camdan arka cama.
  Path _glass(_Shape s) => Path()
    ..moveTo(s.hood.dx + 14, s.hood.dy + 1)
    ..lineTo(s.windshieldTop.dx + 2, s.windshieldTop.dy + 6)
    ..quadraticBezierTo(
      s.windshieldTop.dx + 12,
      s.windshieldTop.dy,
      s.windshieldTop.dx + 38,
      s.windshieldTop.dy - 1,
    )
    ..lineTo(s.roofRear.dx - 14, s.roofRear.dy + 1)
    ..quadraticBezierTo(
      s.roofRear.dx + 8,
      s.roofRear.dy + 8,
      s.tailTop.dx - 24,
      s.tailTop.dy - 4,
    )
    ..lineTo(s.tailTop.dx - 30, s.tailTop.dy + 1)
    ..close();

  /// (alan, menteşe x) — ön ve arka kapı.
  List<(Path, double)> _doorAreas(_Shape s, Path body) => [
    for (final (l, r) in const [(138.0, 206.0), (206.0, 270.0)])
      (
        Path.combine(
          PathOperation.intersect,
          body,
          Path()
            ..moveTo(l, 156)
            ..lineTo(l, s.hood.dy)
            ..lineTo(
              math.max(l, s.windshieldTop.dx + 2),
              s.windshieldTop.dy - 3,
            )
            ..lineTo(r, s.windshieldTop.dy - 3)
            ..lineTo(r, 156)
            ..close(),
        ),
        l,
      ),
  ];

  void _cabin(Canvas canvas, _Shape s, Path body) {
    final glass = _glass(s);
    final pane = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF47505C), Color(0xFF1C2026)],
      ).createShader(const Rect.fromLTRB(130, 50, 330, 104));
    final areas = _doorAreas(s, body);

    var fixed = glass;
    if (trunk > 0) {
      fixed = Path.combine(
        PathOperation.difference,
        fixed,
        _hatchArea(s, body),
      );
    }
    if (doors > 0) {
      for (final d in areas) {
        fixed = Path.combine(PathOperation.difference, fixed, d.$1);
      }
    }
    canvas.drawPath(fixed, pane);

    for (final (area, hinge) in areas) {
      canvas.save();
      if (doors > 0) {
        // Kapı öne bakan menteşesinde dışa açılır: yandan daralarak görünür.
        canvas.translate(hinge, 0);
        canvas.transform(
          (Matrix4.identity()
                ..setEntry(0, 0, 1 - .56 * doors)
                ..setEntry(1, 0, .16 * doors))
              .storage,
        );
        canvas.translate(-hinge, 0);
        canvas.drawPath(area, _paintwork());
        canvas.drawPath(
          Path.combine(PathOperation.intersect, glass, area),
          pane,
        );
        canvas.drawPath(area, _edge);
      } else {
        canvas.drawPath(area, _seam);
      }
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(hinge + 46, 113, 15, 3),
          const Radius.circular(1.5),
        ),
        Paint()..color = Colors.black.withValues(alpha: .38),
      );
      canvas.restore();
    }
    // Ayna.
    canvas.drawOval(
      Rect.fromLTWH(s.hood.dx + 22, s.hood.dy - 6, 13, 9),
      _paintwork(),
    );
    canvas.drawOval(Rect.fromLTWH(s.hood.dx + 22, s.hood.dy - 6, 13, 9), _seam);
  }

  // ---- tekerlek, ışık, zemin -----------------------------------------------

  void _wheelAt(Canvas canvas, Offset c) {
    canvas.drawCircle(c, _wheel, Paint()..color = const Color(0xFF17181B));
    canvas.drawCircle(
      c,
      _wheel * .70,
      Paint()..color = const Color(0xFFB9BDC4),
    );
    canvas.drawCircle(
      c,
      _wheel * .62,
      Paint()..color = const Color(0xFF34373D),
    );
    final spoke = Paint()
      ..strokeWidth = 3.6
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFFC9CDD3);
    for (var i = 0; i < 6; i++) {
      final a = i * math.pi / 3 + math.pi / 6;
      canvas.drawLine(
        c,
        c + Offset(math.cos(a), math.sin(a)) * (_wheel * .60),
        spoke,
      );
    }
    canvas.drawCircle(c, 4.4, Paint()..color = const Color(0xFF8D929A));
  }

  void _ground(Canvas canvas) => canvas.drawOval(
    const Rect.fromLTRB(38, 178, 366, 194),
    Paint()
      ..color = Colors.black.withValues(alpha: dark ? .55 : .24)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
  );

  void _beam(Canvas canvas) => canvas.drawPath(
    Path()
      ..moveTo(42, 126)
      ..lineTo(-30, 150)
      ..lineTo(-30, 186)
      ..lineTo(40, 136)
      ..close(),
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerRight,
        end: Alignment.centerLeft,
        colors: [
          const Color(0xFFFFF1C4).withValues(alpha: .55 * beam),
          const Color(0x00FFF1C4),
        ],
      ).createShader(const Rect.fromLTRB(-30, 120, 44, 186)),
  );

  void _lamps(Canvas canvas, _Shape s) {
    final head = Path()
      ..moveTo(41, 121)
      ..lineTo(66, 116)
      ..quadraticBezierTo(62, 126, 39, 129)
      ..close();
    canvas.drawPath(
      head,
      Paint()
        ..color = Color.lerp(
          const Color(0xFFD5DAE1),
          const Color(0xFFFFFBEA),
          light,
        )!,
    );
    if (light > 0) {
      canvas.drawCircle(
        const Offset(48, 123),
        17,
        Paint()
          ..color = const Color(0xFFFFF3C9).withValues(alpha: .75 * light)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
    }
    canvas.drawRRect(
      RRect.fromLTRBR(352, 118, 364, 125, const Radius.circular(3)),
      Paint()
        ..color = Color.lerp(
          const Color(0xFF9E2027),
          const Color(0xFFFF4A4F),
          light,
        )!,
    );
  }

  // ---- şarj ----------------------------------------------------------------

  void _charging(Canvas canvas, _Shape s) {
    final p = s.port;
    canvas.drawCircle(
      p,
      13,
      Paint()
        ..color = accent.withValues(alpha: .5 * charge)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
    );
    canvas.drawCircle(p, 5.5, Paint()..color = const Color(0xFF1B1D21));
    final cable = Path()
      ..moveTo(p.dx, p.dy)
      ..cubicTo(p.dx + 34, p.dy + 8, 356, 190, 402, 188);
    final metric = cable.computeMetrics().first;
    Paint line(double w, Color c) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = w
      ..color = c;
    canvas.drawPath(
      metric.extractPath(metric.length * (1 - charge), metric.length),
      line(3.6, dark ? const Color(0xFF8A9099) : const Color(0xFF3A3E45)),
    );
    canvas.drawCircle(p, 3.4, Paint()..color = accent);
    final f = flow;
    if (f == null) return;
    for (var i = 0; i < 3; i++) {
      // Enerji prizden araca akar.
      final at = metric.length * (1 - (f + i / 3) % 1);
      canvas.drawPath(
        metric.extractPath(math.max(0, at - 9), at),
        line(3.6, accent),
      );
    }
  }

  @override
  bool shouldRepaint(CarPainter o) =>
      o.model != model ||
      o.color != color ||
      o.accent != accent ||
      o.doors != doors ||
      o.trunk != trunk ||
      o.charge != charge ||
      o.light != light ||
      o.beam != beam ||
      o.flow != flow ||
      o.dark != dark;
}
