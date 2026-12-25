/// VIN listesi servisi: fetchVinLists → ownedVins / friendVins.
library;

import '../core/app_config.dart';
import '../core/mask.dart';
import 'api_client.dart';
import 'models.dart';

/// Hesaba bağlı tek araç kaydı.
///
/// UYARI: [vin] yalnızca servis çağrıları (`vehicleInfo`, gRPC) için tutulur;
/// ekrana/loga yazılmaz — [toString] maskeler.
class VinEntry {
  VinEntry({
    required this.vin,
    this.plate,
    this.name,
    this.brand,
    this.model,
    this.year,
  }) : vehicleKey = vehicleKeyFor(vin);

  /// Ham VIN (dışarı verilmez, loglanmaz).
  final String vin;

  /// sha256(vin) ilk 12 hex — UI/state'te araç kimliği olarak bunu kullan.
  final String vehicleKey;
  final String? plate;
  final String? name;
  final String? brand;
  final String? model;
  final String? year;

  /// API öğesinden üretir; `vinNumber` yoksa null.
  static VinEntry? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final vin = json['vinNumber']?.toString().trim() ?? '';
    if (vin.isEmpty) return null;
    String? s(String k) {
      final v = json[k]?.toString();
      return (v == null || v.isEmpty) ? null : v;
    }

    return VinEntry(
      vin: vin,
      plate: s('plateNumber'),
      name: s('name'),
      brand: s('manufacture'),
      model: s('model'),
      year: s('year'),
    );
  }

  @override
  String toString() => 'VinEntry(${maskVin(vin)}, key=$vehicleKey)';
}

/// fetchVinLists sonucu.
class VinLists {
  const VinLists({required this.ownedVins, required this.friendVins});

  static const VinLists empty = VinLists(ownedVins: [], friendVins: []);

  final List<VinEntry> ownedVins;

  /// Hesapta paylaşılan (friend) araç yoksa BOŞ liste — UI bunu açıkça belirtir.
  final List<VinEntry> friendVins;

  bool get hasFriendVins => friendVins.isNotEmpty;

  List<VinEntry> get all => [...ownedVins, ...friendVins];

  /// vehicleKey ile araç bulur (owned önce).
  VinEntry? byKey(String vehicleKey) {
    for (final e in all) {
      if (e.vehicleKey == vehicleKey) return e;
    }
    return null;
  }

  factory VinLists.fromJson(Object? payload) {
    List<VinEntry> parse(Object? list) => list is List
        ? list.map(VinEntry.tryFromJson).whereType<VinEntry>().toList()
        : <VinEntry>[];
    return VinLists(
      ownedVins: parse(jsonAt(payload, ['ownedVins'])),
      friendVins: parse(jsonAt(payload, ['friendVins'])),
    );
  }
}

class VinService {
  VinService(this._api);

  final ApiClient _api;

  /// GET araç listesi
  Future<VinLists> fetchVinLists() async {
    final payload = await _api.getJson(ApiHosts.vehicle, ApiPaths.vehicleList);
    return VinLists.fromJson(payload);
  }
}
