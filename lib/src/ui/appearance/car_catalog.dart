/// Araç görünümü kataloğu: model + renk.
///
/// Görseller: `assets/cars/{model}_{renk}.png` (kodla çizilmiş, markasız;
/// bkz. `tool/render_cars_test.dart`). Burada VIN/plaka/token gibi
/// hassas hiçbir veri bulunmaz.
library;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart';

import '../../core/app_config.dart';

/// Desteklenen araç modelleri.
enum CarModel {
  suv('SUV', 'suv'),
  sedan('Sedan', 'sedan');

  const CarModel(this.displayName, this.id);

  /// Ekranda görünen ad (SUV / Sedan).
  final String displayName;

  /// Dosya adı ve tercih değeri.
  final String id;

  static CarModel? fromId(String? id) {
    for (final m in values) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// Renk kataloğu.
  List<CarColorSpec> get colors => switch (this) {
    CarModel.suv => _suvColors,
    CarModel.sedan => _sedanColors,
  };

  /// Varsayılan renk.
  CarColorSpec get defaultColor => colors.first;

  /// Verilen renk bu modelde yoksa varsayılana düşer.
  CarColorSpec resolveColor(String? colorId) {
    for (final c in colors) {
      if (c.id == colorId) return c;
    }
    return defaultColor;
  }
}

/// Tek renk seçeneği.
@immutable
class CarColorSpec {
  const CarColorSpec(this.id, this.name, this.swatch);

  /// Dosya adı parçası ve tercih değeri (`gri`, `siyah`…).
  final String id;

  /// Görünen ad (Gri, Siyah…).
  final String name;

  /// Renk dairesi rengi.
  final Color swatch;
}

const List<CarColorSpec> _suvColors = [
  CarColorSpec('gri', 'Gri', Color(0xFF83858A)),
  CarColorSpec('siyah', 'Siyah', Color(0xFF16171A)),
  CarColorSpec('beyaz', 'Beyaz', Color(0xFFE4E6E8)),
  CarColorSpec('lacivert', 'Lacivert', Color(0xFF1D3653)),
  CarColorSpec('kirmizi', 'Kırmızı', Color(0xFF7E1B20)),
  CarColorSpec('yesil', 'Yeşil', Color(0xFF1E4A40)),
  CarColorSpec('bej', 'Bej', Color(0xFF9E8877)),
];

const List<CarColorSpec> _sedanColors = [
  CarColorSpec('gri', 'Gri', Color(0xFF76787C)),
  CarColorSpec('siyah', 'Siyah', Color(0xFF131417)),
  CarColorSpec('beyaz', 'Beyaz', Color(0xFFE5E6E8)),
  CarColorSpec('lacivert', 'Lacivert', Color(0xFF1B2D4B)),
  CarColorSpec('mavi', 'Mavi', Color(0xFF2E4FA6)),
  CarColorSpec('yesil', 'Yeşil', Color(0xFF1F4A40)),
  CarColorSpec('adacayi', 'Adaçayı', Color(0xFF6F968B)),
];

/// `assets/cars/{model}_{renk}.png`
String carAssetPath(CarModel model, CarColorSpec color) =>
    'assets/cars/${model.id}_${color.id}.png';

/// Serbest metinden (model/ad alanı) model tahmini: sedan kodu geçiyorsa
/// Sedan, aksi hâlde SUV.
CarModel guessCarModel(Iterable<String?> candidates) {
  final sedan = VehicleModelCodes.sedan;
  if (sedan == null) return CarModel.suv;
  for (final c in candidates) {
    if (c != null && c.toUpperCase().contains(sedan)) return CarModel.sedan;
  }
  return CarModel.suv;
}
