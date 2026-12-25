/// İklim servisi: proto + gRPC katmanlarını sarar.
library;

import 'climate_grpc.dart';
import 'models.dart';

class ClimateService {
  ClimateService(this._grpc);

  final ClimateGrpcClient _grpc;

  /// Mevcut iklim durumu (salt okunur).
  Future<ClimateStatus> fetchStatus(String vin) => _grpc.getStatus(vin);

  /// İklim aç/kapat + hedef sıcaklık. YAZMA: `climateCommand` bayrağı kapalıysa
  /// [StateError]; 16–30 °C dışı reddedilir. UI her çağrı öncesi kullanıcı
  /// onayı almalıdır; otomatik retry yoktur.
  Future<void> sendCommand(String vin, bool activate, double tempC) =>
      _grpc.sendCommand(vin: vin, activate: activate, temperatureC: tempC);
}
