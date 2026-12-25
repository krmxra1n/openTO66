/// Bulut modülü veri modelleri.
///
/// GÜVENLİK: Hiçbir modelde ham VIN SAKLANMAZ. Araç, `vehicleKey`
/// (sha256(vin) ilk 12 hex) ile anılır. Plaka/konum ham değerleri log'a yazılmaz;
/// gösterim gerekiyorsa `lib/src/core/mask.dart` kullanılır.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../core/api_profile.dart';
import 'unit_convert.dart';

export 'unit_convert.dart' show UnitValue, numberOrNull;

/// VIN'den kararlı, geri döndürülemez araç anahtarı: sha256(vin) ilk 12 hex.
String vehicleKeyFor(String vin) =>
    sha256.convert(utf8.encode(vin)).toString().substring(0, 12);

/// Plaka normalizasyonu (büyük harf, yalnızca A-Z0-9).
String normalizePlate(Object? value) =>
    (value ?? '').toString().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

// ---------------------------------------------------------------------------
// Yardımcılar (JSON güvenli gezinme)
// ---------------------------------------------------------------------------

/// İç içe `Map` yolunu güvenle gezer; yol kopuksa null.
Object? jsonAt(Object? root, List<String> path) {
  Object? cur = root;
  for (final key in path) {
    if (cur is Map) {
      cur = cur[key];
    } else {
      return null;
    }
  }
  return cur;
}

String? _str(Object? v) {
  if (v == null) return null;
  final s = v.toString();
  return s.isEmpty ? null : s;
}

/// Boşlukları tek boşluğa indirir, kırpar, en fazla [max] karaktere keser.
String cleanText(Object? value, [int max = 240]) {
  final text = (value ?? '').toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  return text.length > max ? text.substring(0, max) : text;
}

// ---------------------------------------------------------------------------
// VehicleSummary
// ---------------------------------------------------------------------------

/// Lastik köşesi.
enum TirePosition { frontLeft, frontRight, rearLeft, rearRight }

/// Tek lastik okuması (basınç + sıcaklık).
class TireReading {
  const TireReading({this.pressure, this.temperature});

  final UnitValue? pressure;
  final UnitValue? temperature;
}

/// Son yolculuk / şarj yolculuğu özeti (`lastTripInfo.lastChargeTrip`).
///
/// Mesafe API'de METRE olarak gelir; burada km'ye çevrilir. Ortalama tüketim
/// birimi DOĞRULANMADI (muhtemelen kWh/100 km) — ham sayı olarak taşınır.
class TripInfo {
  const TripInfo({
    this.distanceKm,
    this.duration,
    this.avgSpeedKmh,
    this.avgConsumptionRaw,
    this.updatedOn,
  });

  final double? distanceKm;
  final Duration? duration;
  final double? avgSpeedKmh;

  /// Birimi doğrulanmamış ham ortalama tüketim değeri.
  final double? avgConsumptionRaw;
  final String? updatedOn;

  /// Alanların hiçbiri yoksa null döner.
  static TripInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    final meters = numberOrNull(json['distance']);
    final hours = numberOrNull(jsonAt(json, ['duration', 'hours']));
    final minutes = numberOrNull(jsonAt(json, ['duration', 'minutes']));
    final seconds = numberOrNull(jsonAt(json, ['duration', 'seconds']));
    final hasDuration = hours != null || minutes != null || seconds != null;
    final info = TripInfo(
      distanceKm: meters == null ? null : meters / 1000,
      duration: hasDuration
          ? Duration(
              seconds:
                  ((hours ?? 0) * 3600 + (minutes ?? 0) * 60 + (seconds ?? 0))
                      .round(),
            )
          : null,
      avgSpeedKmh: numberOrNull(json['avgSpeed']),
      avgConsumptionRaw: numberOrNull(json['avgConsumptions']),
      updatedOn: _str(json['updatedOn']),
    );
    final empty =
        info.distanceKm == null &&
        info.duration == null &&
        info.avgSpeedKmh == null &&
        info.avgConsumptionRaw == null &&
        info.updatedOn == null;
    return empty ? null : info;
  }
}

/// Araç özeti (alanlar: docs/BULUT.md).
/// VIN içermez; yalnızca [vehicleKey] taşır.
class VehicleSummary {
  const VehicleSummary({
    required this.vehicleKey,
    required this.name,
    this.plate,
    this.brand,
    this.model,
    this.year,
    this.isActive = true,
    this.batteryCapacityKwh,
    this.batteryPercent,
    this.range,
    this.batteryEnergyKwh,
    this.batteryTemperature,
    this.lowVoltagePercent,
    this.outsideTemp,
    this.insideTemp,
    this.tires = const {},
    this.driveMode,
    this.chargeMode,
    this.isCharging = false,
    this.vehicleStatus,
    this.brakeWarning = false,
    this.engineWarning = false,
    this.locationAvailable = false,
    this.lastSyncAt,
    this.softwareVersion,
    this.fetchedAt,
    this.chargeModeRaw,
    this.lastChargeTrip,
    this.batteryEnergyKwhRaw,
    this.odometer,
  });

  final String vehicleKey;
  final String name;

  /// Ham plaka. Log'a yazılmaz; ekranda gerekirse `maskPlate` kullanılabilir.
  final String? plate;
  final String? brand;
  final String? model;
  final String? year;
  final bool isActive;
  final double? batteryCapacityKwh;

  /// Yüksek gerilim batarya doluluğu (%).
  final int? batteryPercent;

  /// Tahmini menzil (tercih edilen birimde).
  final UnitValue? range;
  final double? batteryEnergyKwh;

  /// Yuvarlanmamış batarya enerjisi (kWh); şarj gücü hesabı için. Gösterimde
  /// [batteryEnergyKwh] kullanılır.
  final double? batteryEnergyKwhRaw;

  /// Aracın toplam kilometresi (tercih edilen birimde).
  final UnitValue? odometer;
  final UnitValue? batteryTemperature;

  /// 12V batarya doluluğu (%).
  final int? lowVoltagePercent;
  final UnitValue? outsideTemp;
  final UnitValue? insideTemp;
  final Map<TirePosition, TireReading> tires;

  /// Türkçeleştirilmiş sürüş modu / şarj modu / araç durumu.
  final String? driveMode;
  final String? chargeMode;

  /// Ham OBC şarj modundan türetilir (CHRGMODE_CHARGE / PRECHARGE).
  final bool isCharging;
  final String? vehicleStatus;
  final bool brakeWarning;
  final bool engineWarning;

  /// Telemetride konum var mı (ham koordinat modelde tutulmaz).
  final bool locationAvailable;
  final String? lastSyncAt;
  final String? softwareVersion;
  final DateTime? fetchedAt;

  /// Ham OBC şarj modu (`CHRGMODE_*`); şarj takibi için. Hassas veri değildir.
  final String? chargeModeRaw;

  /// Son şarjdan bu yana yolculuk özeti (`lastTripInfo.lastChargeTrip`).
  final TripInfo? lastChargeTrip;

  /// API yanıtlarından özet üretir. [vin] yalnızca anahtar türetmek için
  /// kullanılır, saklanmaz.
  ///
  /// - [ownedVin]: `ownedVins[]` öğesi (name/plateNumber/manufacture/model/year)
  /// - [info]: `araç durumu` yanıtı
  /// - [nav]: `navigasyon araç listesi` içindeki eşleşen öğe
  /// - [vehicleConfig]: `birim ayarları` yanıtı (birim tercihleri)
  factory VehicleSummary.fromApi({
    required String vin,
    Map<String, dynamic>? ownedVin,
    Map<String, dynamic>? info,
    Map<String, dynamic>? nav,
    Map<String, dynamic>? vehicleConfig,
    DateTime? now,
  }) {
    final telemetry = jsonAt(info, ['telemetry']);
    final units = jsonAt(vehicleConfig, ['unit']);
    final pressurePref = _str(jsonAt(units, ['tirePressureUnit'])) ?? 'kPa';
    final tempPref = _str(jsonAt(units, ['temperatureUnit'])) ?? 'Celsius';
    final distPref = _str(jsonAt(units, ['distanceUnit'])) ?? 'Kilometers';

    final battery = jsonAt(telemetry, ['battery', 'content']);
    final soc = numberOrNull(
      jsonAt(battery, ['batteryStateOfCharge', 'batteryStateOfChargeValue']),
    );
    final energy = numberOrNull(
      jsonAt(battery, ['batteryTotalEnergy', 'batteryTotalEnergyValue']),
    );
    final lowV = numberOrNull(
      jsonAt(telemetry, [
        'batteryPowerStatus',
        'batteryPowerStatusContent',
        'lowVoltageStateOfChargeValue',
        'lowVoltageStateOfChargeValue',
      ]),
    );
    final odo = ['odometerStatus', 'odometerStatusContent'];
    final odometerM = numberOrNull(
      jsonAt(telemetry, [...odo, 'odometer', 'odometerValue']),
    );

    final pressure = jsonAt(telemetry, ['tirePressure', 'content']);
    final tireTemp = jsonAt(telemetry, [
      'tireTemperature',
      'tireTemperatureContent',
    ]);
    TireReading tire(String corner) {
      return TireReading(
        pressure: convertPressureFromKpa(
          jsonAt(pressure, [corner, '${corner}Value']),
          pressurePref,
        ),
        temperature: convertTemperatureFromCelsius(
          jsonAt(tireTemp, ['${corner}TireTemp', '${corner}TireTempValue']),
          tempPref,
        ),
      );
    }

    final tires = <TirePosition, TireReading>{
      TirePosition.frontLeft: tire('frontLeft'),
      TirePosition.frontRight: tire('frontRight'),
      TirePosition.rearLeft: tire('rearLeft'),
      TirePosition.rearRight: tire('rearRight'),
    };

    final lat = numberOrNull(
      jsonAt(telemetry, ['location', 'content', 'latitude', 'latitudeValue']),
    );
    final lon = numberOrNull(
      jsonAt(telemetry, ['location', 'content', 'longitude', 'longitudeValue']),
    );

    final navMap = nav ?? const <String, dynamic>{};
    final brand =
        _str(navMap['brand']) ??
        _str(info?['manufacture']) ??
        _str(ownedVin?['manufacture']);
    final model =
        _str(navMap['model']) ??
        _str(ownedVin?['model']) ??
        _str(info?['model']);
    final nameParts = [brand, model].whereType<String>().toList();
    final name =
        _str(navMap['name']) ??
        _str(ownedVin?['name']) ??
        (nameParts.isEmpty ? 'Araç' : nameParts.join(' '));

    final soc0 = soc == null ? null : roundTo(soc, 0).toInt();
    final lowV0 = lowV == null ? null : roundTo(lowV, 0).toInt();
    final energy1 = energy == null ? null : roundTo(energy, 1);

    return VehicleSummary(
      vehicleKey: vehicleKeyFor(vin),
      name: name,
      plate: _str(ownedVin?['plateNumber']) ?? _str(navMap['plateNumber']),
      brand: brand,
      model: model,
      year: _str(ownedVin?['year']) ?? _str(info?['year']),
      isActive: navMap['isActive'] is bool ? navMap['isActive'] as bool : true,
      batteryCapacityKwh: numberOrNull(navMap['batteryCapacity']),
      batteryPercent: soc0,
      range: convertDistanceFromKm(
        jsonAt(telemetry, ['vehicleRange', 'content', 'estRange', 'range']),
        distPref,
      ),
      batteryEnergyKwh: energy1,
      batteryEnergyKwhRaw: energy,
      batteryTemperature: convertTemperatureFromCelsius(
        jsonAt(battery, ['temperature']),
        tempPref,
      ),
      lowVoltagePercent: lowV0,
      outsideTemp: convertTemperatureFromCelsius(
        jsonAt(telemetry, [...odo, 'outsideTemp', 'outsideTempValue']),
        tempPref,
      ),
      // Araç metre bildirir (servis kaydındaki km ile karşılaştırıldı).
      odometer: odometerM == null || odometerM <= 0
          ? null
          : convertDistanceFromKm(odometerM / 1000, distPref),
      insideTemp: convertTemperatureFromCelsius(
        jsonAt(telemetry, [...odo, 'insideTemp', 'insideTempValue']),
        tempPref,
      ),
      tires: tires,
      driveMode: friendlyDriveMode(
        jsonAt(telemetry, [
          'driveMode',
          'content',
          'driveModeState',
          'driveMode',
        ]),
      ),
      chargeMode: friendlyChargeMode(
        jsonAt(telemetry, [
          'obcState',
          'content',
          'chargeMode',
          'chargeModeEnumValue',
        ]),
      ),
      isCharging: isChargingMode(
        jsonAt(telemetry, [
          'obcState',
          'content',
          'chargeMode',
          'chargeModeEnumValue',
        ]),
      ),
      vehicleStatus: friendlyVehicleStatus(
        jsonAt(telemetry, [
          'vehicleStatus',
          'content',
          'vehicleStat',
          'vehicleStatusValueEnum',
        ]),
      ),
      brakeWarning: _truthy(jsonAt(telemetry, ['breakWarning'])),
      engineWarning: _truthy(jsonAt(telemetry, ['engineWarning'])),
      locationAvailable: lat != null && lon != null,
      lastSyncAt:
          _str(jsonAt(telemetry, ['updatedOn'])) ?? _str(info?['timestamp']),
      softwareVersion: _str(jsonAt(info, ['versionInfo', 'version'])),
      fetchedAt: now ?? DateTime.now(),
      chargeModeRaw: _str(
        jsonAt(telemetry, [
          'obcState',
          'content',
          'chargeMode',
          'chargeModeEnumValue',
        ]),
      ),
      lastChargeTrip: TripInfo.fromJson(
        jsonAt(info, ['lastTripInfo', 'lastChargeTrip']) ??
            jsonAt(telemetry, ['lastTripInfo', 'lastChargeTrip']),
      ),
    );
  }

  /// Basit tanılama; ham plaka/VIN yazmaz.
  @override
  String toString() => 'VehicleSummary(key=$vehicleKey, soc=$batteryPercent)';
}

bool _truthy(Object? v) {
  if (v == null) return false;
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v.isNotEmpty && v.toLowerCase() != 'false';
  return true;
}

// ---------------------------------------------------------------------------
// OTA
// ---------------------------------------------------------------------------

/// Tek araç OTA özeti (VIN/plaka/renk atılmış).
class OtaVehicle {
  const OtaVehicle({
    required this.updateCount,
    required this.serviceRequired,
    required this.ecusNeedUpdate,
  });

  final int updateCount;
  final bool serviceRequired;

  /// Güncelleme bekleyen ECU kayıtları (kimlik alanları temizlenmiş).
  final List<Map<String, dynamic>> ecusNeedUpdate;
}

/// OTA özeti.
class OtaStatus {
  const OtaStatus({
    required this.ok,
    required this.vehicleCount,
    required this.totalUpdates,
    required this.vehicles,
  });

  /// Yanıt yok/boş.
  static const OtaStatus empty = OtaStatus(
    ok: false,
    vehicleCount: 0,
    totalUpdates: 0,
    vehicles: [],
  );

  final bool ok;
  final int vehicleCount;
  final int totalUpdates;
  final List<OtaVehicle> vehicles;

  factory OtaStatus.fromJson(Object? payload) {
    final rawVehicles = jsonAt(payload, ['vehicles']);
    final list = rawVehicles is List ? rawVehicles : const [];
    final vehicles = list.map((v) {
      final count = numberOrNull(jsonAt(v, ['updateCount']))?.toInt() ?? 0;
      final servis = jsonAt(v, ['servisMi']);
      final ecus = jsonAt(v, ['ecusNeedUpdate']);
      return OtaVehicle(
        updateCount: count,
        serviceRequired:
            servis == true ||
            (servis != null && servis.toString().toLowerCase() == 'yes'),
        ecusNeedUpdate: ecus is List
            ? ecus
                  .map(stripOtaIdentifiers)
                  .whereType<Map>()
                  .map((m) => Map<String, dynamic>.from(m))
                  .toList()
            : const [],
      );
    }).toList();
    final total = vehicles.fold<int>(0, (s, v) => s + v.updateCount);
    return OtaStatus(
      ok: list.isNotEmpty,
      vehicleCount:
          numberOrNull(jsonAt(payload, ['vehicleCount']))?.toInt() ??
          vehicles.length,
      totalUpdates: total,
      vehicles: vehicles,
    );
  }
}

final RegExp _otaIdentifierKey = RegExp(
  r'^(vin|vinNumber|plate|plateNumber|color)$',
  caseSensitive: false,
);

/// OTA yanıtından VIN/plaka/renk anahtarlarını (iç içe, derinlik ≤ 4) atar.
Object? stripOtaIdentifiers(Object? value, [int depth = 0]) {
  if (depth > 4) return null;
  if (value is List) {
    return value.map((e) => stripOtaIdentifiers(e, depth + 1)).toList();
  }
  if (value is Map) {
    final clean = <String, dynamic>{};
    value.forEach((k, v) {
      final key = k.toString();
      if (_otaIdentifierKey.hasMatch(key)) return;
      clean[key] = stripOtaIdentifiers(v, depth + 1);
    });
    return clean;
  }
  return value;
}

// ---------------------------------------------------------------------------
// İklim
// ---------------------------------------------------------------------------

/// İklim durumu (gRPC ClimateControlStatusResponse).
class ClimateStatus {
  const ClimateStatus({
    required this.available,
    this.activate,
    this.temperatureC,
    this.reason,
  });

  /// Yanıtta HvacInfo yoksa false.
  final bool available;
  final bool? activate;

  /// Hedef sıcaklık (°C).
  final double? temperatureC;
  final String? reason;

  @override
  String toString() =>
      'ClimateStatus(available=$available, activate=$activate, temp=$temperatureC)';
}

// ---------------------------------------------------------------------------
// Rota
// ---------------------------------------------------------------------------

/// Rota adresi.
class RouteAddress {
  const RouteAddress({
    this.countryCode = '',
    this.countryName = '',
    this.county = '',
    this.city = '',
    this.district = '',
    this.subDistrict = '',
    this.street = '',
    this.block = '',
    this.postalCode = '',
    this.houseNumber = '',
  });

  static const RouteAddress empty = RouteAddress();

  final String countryCode;
  final String countryName;
  final String county;
  final String city;
  final String district;
  final String subDistrict;
  final String street;
  final String block;
  final String postalCode;
  final String houseNumber;

  factory RouteAddress.fromJson(Object? json) {
    String s(String k) => (jsonAt(json, [k]) ?? '').toString();
    return RouteAddress(
      countryCode: s('countryCode'),
      countryName: s('countryName'),
      county: s('county'),
      city: s('city'),
      district: s('district'),
      subDistrict: s('subDistrict'),
      street: s('street'),
      block: s('block'),
      postalCode: s('postalCode'),
      houseNumber: s('houseNumber'),
    );
  }

  bool get isEmpty => toJson().isEmpty;

  /// Boş alanlar yazılmaz (resmi uygulama da bilinmeyenleri göndermez).
  Map<String, dynamic> toJson() => {
    for (final MapEntry(:key, :value) in {
      'countryCode': countryCode,
      'countryName': countryName,
      'county': county,
      'city': city,
      'district': district,
      'subDistrict': subDistrict,
      'street': street,
      'block': block,
      'postalCode': postalCode,
      'houseNumber': houseNumber,
    }.entries)
      if (value.isNotEmpty) key: value,
  };

  /// "Sokak, İlçe, Şehir" biçiminde kısa adres (boşlar atlanır).
  String get formatted => [
    street,
    district.isNotEmpty ? district : county,
    city,
  ].map(cleanText).where((e) => e.isNotEmpty).join(', ');
}

/// Rota noktası: placeName + geolocation + address.
class RoutePoint {
  const RoutePoint({
    required this.placeName,
    required this.latitude,
    required this.longitude,
    this.address = RouteAddress.empty,
  });

  final String placeName;
  final double latitude;
  final double longitude;
  final RouteAddress address;

  /// Koordinat geçerli aralıkta mı.
  static bool validCoordinates(double lat, double lng) =>
      lat.isFinite &&
      lng.isFinite &&
      lat >= -90 &&
      lat <= 90 &&
      lng >= -180 &&
      lng <= 180;

  /// Geçersiz/eksik koordinatta null döner.
  static RoutePoint? tryFromJson(Object? json) {
    final lat = numberOrNull(jsonAt(json, ['geolocation', 'latitude']));
    final lng = numberOrNull(jsonAt(json, ['geolocation', 'longitude']));
    if (lat == null || lng == null || !validCoordinates(lat, lng)) return null;
    return RoutePoint(
      placeName: cleanText(jsonAt(json, ['placeName'])),
      latitude: lat,
      longitude: lng,
      address: RouteAddress.fromJson(jsonAt(json, ['address'])),
    );
  }

  Map<String, dynamic> toJson() => {
    'placeName': placeName,
    'geolocation': {'latitude': latitude, 'longitude': longitude},
    if (!address.isEmpty) 'address': address.toJson(),
  };

  /// Konum ham değer içerir; log'a yazılmaz.
  @override
  String toString() => 'RoutePoint(${cleanText(placeName, 40)})';
}

/// Araca/hesaba bağlı mevcut rota (GET rota ucu).
class CompanionRoute {
  const CompanionRoute({
    this.ownerId,
    this.startingPoint,
    this.arrivalPoint,
    this.waypoints = const [],
    this.distance,
  });

  final String? ownerId;
  final RoutePoint? startingPoint;
  final RoutePoint? arrivalPoint;
  final List<RoutePoint> waypoints;

  /// Metre (sunucu birimi doğrulanmadı).
  final double? distance;

  bool get hasRoute => ownerId != null || arrivalPoint != null;

  String? get destinationName {
    final n = arrivalPoint?.placeName ?? '';
    if (n.isNotEmpty) return n;
    final a = arrivalPoint?.address.formatted ?? '';
    return a.isEmpty ? null : a;
  }

  String? get destinationAddress {
    final a = arrivalPoint?.address.formatted ?? '';
    return a.isEmpty ? null : a;
  }

  factory CompanionRoute.fromJson(Object? json) {
    final wps = jsonAt(json, ['waypoints']);
    final ownerField = ApiProfile.active?.routeOwnerField;
    return CompanionRoute(
      ownerId: ownerField == null ? null : _str(jsonAt(json, [ownerField])),
      startingPoint: RoutePoint.tryFromJson(jsonAt(json, ['startingPoint'])),
      arrivalPoint: RoutePoint.tryFromJson(jsonAt(json, ['arrivalPoint'])),
      waypoints: wps is List
          ? wps.map(RoutePoint.tryFromJson).whereType<RoutePoint>().toList()
          : const [],
      distance: numberOrNull(jsonAt(json, ['distance'])),
    );
  }
}
