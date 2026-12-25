/// Ana ekran widget'larına yazılan sade veri (sözleşme: docs/WIDGETLAR.md).
///
/// GÜVENLİK: VIN, plaka, konum, token, kullanıcı/araç adı YOKTUR. Yalnızca model
/// kimliği (SUV/Sedan), renk kimliği, batarya %, menzil, şarj durumu, sıcaklık,
/// lastik basıncı ve önceden biçimlenmiş kısa metinler taşınır. Widget yalnızca
/// gösterir ve uygulamayı açar; araca komut göndermez.
library;

import '../charging/charge_format.dart';
import '../cloud/models.dart';
import '../ui/appearance/car_catalog.dart';

/// Bu süreden eski veri "soluk" gösterilir ve "Son veri …" yazılır.
const Duration kWidgetStaleAfter = Duration(hours: 2);

/// Native taraflarla (Kotlin/Swift) paylaşılan anahtarlar. Değiştirilirse
/// `OpenTo66WidgetData.kt` ve `OpenTo66Data.swift` de güncellenmelidir.
abstract final class WidgetKeys {
  static const prefix = 'tw_';

  static const schema = 'tw_schema';
  static const model = 'tw_model';
  static const colorId = 'tw_color';
  static const soc = 'tw_soc';
  static const rangeKm = 'tw_range';
  static const charging = 'tw_charging';
  static const power = 'tw_power';
  static const eta = 'tw_eta';
  static const remaining = 'tw_remain';
  static const energy = 'tw_energy';
  static const inside = 'tw_inside';
  static const outside = 'tw_outside';
  static const tireFrontLeft = 'tw_tire_fl';
  static const tireFrontRight = 'tw_tire_fr';
  static const tireRearLeft = 'tw_tire_rl';
  static const tireRearRight = 'tw_tire_rr';
  static const tireUnit = 'tw_tire_unit';
  static const updatedMs = 'tw_updated_ms';
  static const updatedText = 'tw_updated_text';

  /// Araç görseli: `home_widget` bu anahtar altında dosya yolunu saklar
  /// (`<kapsayıcı>/home_widget/tw_car.png`).
  static const carFile = 'tw_car';
  static const carId = 'tw_car_id';

  /// Hepsi (görsel dosyası hariç): temizleme / tarama testi için.
  static const data = <String>[
    schema,
    model,
    colorId,
    soc,
    rangeKm,
    charging,
    power,
    eta,
    remaining,
    energy,
    inside,
    outside,
    tireFrontLeft,
    tireFrontRight,
    tireRearLeft,
    tireRearRight,
    tireUnit,
    updatedMs,
    updatedText,
    carId,
  ];
}

/// Sürüm: native taraf bilinmeyen sürümde yer tutucu gösterir.
const int kWidgetSchemaVersion = 1;

/// Batarya dışındaki değerler: kalan enerji, sıcaklıklar ve lastikler.
/// Uygulamada seçili birimle yazılır; bilinmeyen `null` kalır.
class WidgetExtras {
  const WidgetExtras({
    this.energyKwh,
    this.inside,
    this.outside,
    this.tires = const {},
    this.tireUnit,
  });

  factory WidgetExtras.of(VehicleSummary s) => WidgetExtras(
    energyKwh: s.batteryEnergyKwh,
    inside: s.insideTemp?.value.round(),
    outside: s.outsideTemp?.value.round(),
    tires: {
      for (final MapEntry(key: position, value: tire) in s.tires.entries)
        if (tire.pressure case final p?)
          // "bar" küçük bir sayıdır, ondalığı önemlidir; kPa ve psi tam yazılır.
          position: fmtDecimal(p.value, digits: p.unit == 'bar' ? 1 : 0),
    },
    tireUnit: s.tires.values
        .map((t) => t.pressure?.unit)
        .whereType<String>()
        .firstOrNull,
  );

  final double? energyKwh;
  final int? inside;
  final int? outside;
  final Map<TirePosition, String> tires;
  final String? tireUnit;
}

class WidgetSnapshot {
  const WidgetSnapshot({
    required this.model,
    required this.colorId,
    required this.updatedAt,
    this.extras = const WidgetExtras(),
    this.soc,
    this.rangeKm,
    this.charging = false,
    this.powerKw,
    this.etaText,
    this.remainingText,
  });

  /// "SUV" / "Sedan".
  final CarModel model;
  final String colorId;

  /// Batarya % (0–100) ya da bilinmiyor.
  final int? soc;
  final int? rangeKm;
  final bool charging;
  final double? powerKw;

  /// "~15:05" (yalnızca şarjdayken).
  final String? etaText;

  /// "%100'e 3 sa 10 dk" (yalnızca şarjdayken).
  final String? remainingText;

  final WidgetExtras extras;

  /// Verinin zamanı (aracın son senkronu; yoksa alındığı an).
  final DateTime updatedAt;

  /// `assets/cars` içindeki görsel kimliği: "suv_gri".
  String get carId => '${model.id}_$colorId';

  bool isStale(DateTime now) => now.difference(updatedAt) > kWidgetStaleAfter;

  /// Native tarafın okuduğu düz değerler. `null` = anahtar silinir.
  Map<String, Object?> toStorage({required DateTime now}) => <String, Object?>{
    WidgetKeys.schema: kWidgetSchemaVersion,
    WidgetKeys.model: model.displayName,
    WidgetKeys.colorId: colorId,
    WidgetKeys.soc: soc,
    WidgetKeys.rangeKm: rangeKm,
    WidgetKeys.charging: charging,
    WidgetKeys.power: charging && powerKw != null ? fmtKw(powerKw!) : null,
    WidgetKeys.eta: charging ? etaText : null,
    WidgetKeys.remaining: charging ? remainingText : null,
    WidgetKeys.energy: extras.energyKwh == null
        ? null
        : '${extras.energyKwh!.round()} kWh',
    WidgetKeys.inside: extras.inside,
    WidgetKeys.outside: extras.outside,
    WidgetKeys.tireFrontLeft: extras.tires[TirePosition.frontLeft],
    WidgetKeys.tireFrontRight: extras.tires[TirePosition.frontRight],
    WidgetKeys.tireRearLeft: extras.tires[TirePosition.rearLeft],
    WidgetKeys.tireRearRight: extras.tires[TirePosition.rearRight],
    WidgetKeys.tireUnit: extras.tireUnit,
    WidgetKeys.updatedMs: updatedAt.millisecondsSinceEpoch,
    WidgetKeys.updatedText: fmtUpdatedText(updatedAt, now: now),
  };

  /// Verilerden anlık görüntü kurar. Arka plan turu ve ön plan yenilemesi aynı
  /// yolu kullanır.
  factory WidgetSnapshot.build({
    required CarModel model,
    required CarColorSpec color,
    required DateTime now,
    int? soc,
    double? rangeKm,
    bool charging = false,
    double? powerKw,
    DateTime? finishAt,
    int? targetPercent,
    DateTime? dataAt,
    WidgetExtras extras = const WidgetExtras(),
  }) {
    String? eta;
    String? remaining;
    if (charging && finishAt != null) {
      eta = '~${fmtClock(finishAt)}';
      final left = finishAt.difference(now);
      if (!left.isNegative && left.inSeconds > 0) {
        final dur = fmtDuration(left);
        remaining = targetPercent == null
            ? dur
            : '%$targetPercent\'${_dative(targetPercent)} $dur';
      }
    }
    return WidgetSnapshot(
      model: model,
      colorId: color.id,
      soc: soc?.clamp(0, 100),
      rangeKm: rangeKm == null || rangeKm.isNaN || rangeKm < 0
          ? null
          : rangeKm.round(),
      charging: charging,
      powerKw: powerKw,
      etaText: eta,
      remainingText: remaining,
      extras: extras,
      updatedAt: dataAt ?? now,
    );
  }
}

/// "11:46" (bugün), "dün 18:40", "14 Ara 18:40" — widget'ta "Son veri …".
String fmtUpdatedText(DateTime at, {required DateTime now}) {
  final l = at.toLocal();
  final n = now.toLocal();
  if (l.year == n.year && l.month == n.month && l.day == n.day) {
    return fmtClock(l);
  }
  return fmtDayTime(l, now: n);
}

/// Türkçe yönelme eki (hedef %'ler için): 80 → "e", 90 → "a", 100 → "e".
String _dative(int n) {
  if (n == 100) return 'e';
  const tens = {
    10: 'a', 20: 'ye', 30: 'a', 40: 'a', 50: 'ye',
    60: 'a', 70: 'e', 80: 'e', 90: 'a', //
  };
  final t = tens[n];
  if (t != null) return t;
  const ones = {
    1: 'e', 2: 'ye', 3: 'e', 4: 'e', 5: 'e',
    6: 'ya', 7: 'ye', 8: 'e', 9: 'a', //
  };
  return ones[n % 10] ?? 'e';
}
