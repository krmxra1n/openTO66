// Araç görsellerini çizimden üretir: telefon (`assets/cars`, ana ekran
// widget'ı hazır görsel okur), Apple Watch ve Wear OS.
//
//   flutter test tool/render_cars_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ui/appearance/car_catalog.dart';
import 'package:opento66/src/widgets/car_painter.dart';

/// Çizimin araçla dolu kısmı; saatlerin küçük ekranında boşluk bırakılmaz.
const _carArea = Rect.fromLTRB(26, 48, 378, 208);

Future<void> _write(
  String path,
  CarModel model,
  CarColorSpec color, {
  required double width,
  Rect area = const Rect.fromLTWH(0, 0, 400, 212),
}) async {
  final scale = width / area.width;
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec)
    ..scale(scale)
    ..translate(-area.left, -area.top);
  CarPainter(
    model: model,
    color: color.swatch,
    accent: Colors.green,
  ).paint(canvas, CarPainter.design);
  final img = await rec.endRecording().toImage(
    width.round(),
    (area.height * scale).round(),
  );
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(png!.buffer.asUint8List());
  img.dispose();
}

void main() {
  test('araç görsellerini üret', () async {
    const apple = 'ios/OpenTo66Watch/App/Assets.xcassets/Cars';
    const wear = 'wear/app/src/main/res/drawable-nodpi';
    for (final m in CarModel.values) {
      for (final c in m.colors) {
        final id = '${m.id}_${c.id}';
        await _write(carAssetPath(m, c), m, c, width: 800);
        await _write(
          '$apple/$id.imageset/$id.png',
          m,
          c,
          width: 264,
          area: _carArea,
        );
        await _write('$wear/car_$id.png', m, c, width: 420, area: _carArea);
      }
    }
  });
}
