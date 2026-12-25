/// `flutter_reactive_ble` tabanlı [BleTransport] implementasyonu.
///
/// UYARI: Gerçek cihaz/araç olmadan çalışmaz; CI'da KULLANILMAZ (testler
/// `BleTransport` sahtesini kullanır). Bu dosya yalnızca derlenebilir olmalıdır.
///
/// Platform notları (telefonda gerçek araçla DOĞRULANMADI):
///  * Android: MTU 247 `requestMtu` ile istenir. 0x21'in ilk bloğu 247 baytlık
///    GATT değeridir (8 başlık + 239) ve ATT MTU-3 = 244'ü aşar; resmi uygulama
///    bunu Prepare/Execute Write ile yazdı. `writeCharacteristicWithResponse`
///    uzun yazmayı platforma (Android stack / CoreBluetooth) bırakır; davranış
///    telefonda doğrulanmadı. Saatte CoreBluetooth aynı yazmayı gerçek araçta
///    tamamladı.
///  * iOS: MTU pazarlığı yoktur; CoreBluetooth kendi değerini kullanır.
///    `requestMtu` platform değerini döndürür. Bonding/PHY (`isBondedDevice`,
///    `setPreferredPhySettings`) bu taşımanın işi değildir (secure_key modülü).
///  * OS bonding/pairing davranışı HCI kaydında incelenmedi.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';

import '../core/app_config.dart';
import 'ble_errors.dart';
import 'ble_transport.dart';

class ReactiveBleTransport implements BleTransport {
  ReactiveBleTransport({this._injected});

  final FlutterReactiveBle? _injected;

  /// İlk kullanımda başlar: ana ekranın açılması Bluetooth'u (ve iOS izin
  /// penceresini) tetiklemez.
  late final FlutterReactiveBle _ble = _injected ?? FlutterReactiveBle();

  static Uuid get _serviceUuid => Uuid.parse(BleGatt.serviceUuid);

  static bool get _isIos => defaultTargetPlatform == TargetPlatform.iOS;

  /// iOS'un `peerRemovedPairingInformation` hatası. Metni telefonun diline göre
  /// değişir; alan adı ve kod değişmez.
  static final RegExp _peerRemovedPairing = RegExp(r'CBErrorDomain Code=14\b');

  final StreamController<BleLinkState> _link =
      StreamController<BleLinkState>.broadcast();

  StreamSubscription<ConnectionStateUpdate>? _connection;
  String? _deviceId;

  @override
  Stream<BleLinkState> get linkState => _link.stream;

  @override
  Stream<BleScanResult> scan({String? devicePrefix}) {
    // Servis filtresi KULLANILMAZ: reklam paketinde servis UUID'sinin yer
    // aldığı doğrulanmadı; eşleşme cihaz adı önekiyle yapılır.
    final wanted = (devicePrefix ?? BleGatt.devicePrefix).trimRight();
    return _ble
        .scanForDevices(
          withServices: const <Uuid>[],
          scanMode: ScanMode.lowLatency,
        )
        .where((d) => d.name.trimRight().startsWith(wanted))
        .map((d) => BleScanResult(deviceId: d.id, name: d.name, rssi: d.rssi));
  }

  @override
  Future<void> connect(
    String deviceId, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    await _closeConnection();
    final connected = Completer<void>();
    _deviceId = deviceId;
    _link.add(BleLinkState.connecting);

    _connection = _ble
        .connectToDevice(
          id: deviceId,
          connectionTimeout: timeout,
          // Verilmezse iOS'ta aracın bütün servisleri taranır.
          servicesWithCharacteristicsToDiscover: _isIos
              ? {
                  _serviceUuid: [
                    for (final c in SmartAccessChar.values) Uuid.parse(c.uuid),
                  ],
                }
              : null,
        )
        .listen(
          (update) {
            switch (update.connectionState) {
              case DeviceConnectionState.connecting:
                _link.add(BleLinkState.connecting);
              case DeviceConnectionState.connected:
                _link.add(BleLinkState.connected);
                if (!connected.isCompleted) connected.complete();
              case DeviceConnectionState.disconnecting:
                break;
              case DeviceConnectionState.disconnected:
                final lost = _peerRemovedPairing.hasMatch(
                  update.failure?.message ?? '',
                );
                if (lost) _link.addError(const BlePairingLostException());
                _link.add(BleLinkState.disconnected);
                if (!connected.isCompleted) {
                  connected.completeError(
                    lost
                        ? const BlePairingLostException()
                        : const BleTransportException('Bağlantı kurulamadı.'),
                  );
                }
            }
          },
          onError: (Object _) {
            _link.add(BleLinkState.disconnected);
            if (!connected.isCompleted) {
              connected.completeError(
                const BleTransportException('Bağlantı hatası.'),
              );
            }
          },
        );

    try {
      await connected.future.timeout(
        timeout + const Duration(seconds: 2),
        onTimeout: () =>
            throw const BleTransportException('Bağlantı zaman aşımı.'),
      );
    } catch (_) {
      await _closeConnection();
      rethrow;
    }
    // Resmî HCI kaydında bağlantı sırasında kısa bağlantı aralığı istendiği
    // görüldü. Yüksek öncelik, 247 B'lik 0x21 yazımı ve kısa el sıkışma
    // pencerelerinde GATT gecikmesini azaltır. Desteklenmezse bağlantıyı
    // düşürmeyiz; yalnız bu iyileştirme atlanır.
    try {
      await _ble.requestConnectionPriority(
        deviceId: deviceId,
        priority: ConnectionPriority.highPerformance,
      );
    } catch (_) {
      // İsteğe bağlı BLE iyileştirmesi; hata bağlantıyı geçersiz kılmaz.
    }
  }

  @override
  Future<void> discoverServices() async {
    final id = _requireDevice();
    try {
      // iOS'ta gereken servis bağlanırken bulundu; burada yalnızca okunur.
      if (!_isIos) await _ble.discoverAllServices(id);
      final services = await _ble.getDiscoveredServices(id);
      final service = services.where((s) => s.id == _serviceUuid);
      if (service.isEmpty) {
        throw const BleTransportException(
          'Smart Access servisi bulunamadı (Characteristic checks failed).',
        );
      }
      final ids = service.first.characteristics.map((c) => c.id).toSet();
      for (final c in SmartAccessChar.values) {
        if (!ids.contains(Uuid.parse(c.uuid))) {
          throw const BleTransportException(
            'Gerekli karakteristik bulunamadı (Characteristic checks failed).',
          );
        }
      }
    } on BleTransportException {
      rethrow;
    } catch (_) {
      throw const BleTransportException('Servis keşfi başarısız.');
    }
  }

  @override
  Future<int> requestMtu(int mtu) async {
    final id = _requireDevice();
    try {
      return await _ble.requestMtu(deviceId: id, mtu: mtu);
    } catch (_) {
      throw const BleTransportException('MTU negotiation failed');
    }
  }

  @override
  Stream<Uint8List> subscribe(SmartAccessChar characteristic) {
    final id = _requireDevice();
    return _ble
        .subscribeToCharacteristic(_qualified(id, characteristic))
        .map((v) => Uint8List.fromList(v));
  }

  @override
  Future<void> writeRequest(
    SmartAccessChar characteristic,
    Uint8List bytes,
  ) async {
    final id = _requireDevice();
    try {
      await _ble.writeCharacteristicWithResponse(
        _qualified(id, characteristic),
        value: bytes,
      );
    } catch (_) {
      // Hata ayrıntısı payload içerebileceğinden açılmaz. Yeniden deneme YOK.
      throw const BleTransportException('Failed to send packet');
    }
  }

  @override
  Future<void> disconnect() => _closeConnection();

  // -- yardımcılar -----------------------------------------------------------

  QualifiedCharacteristic _qualified(String id, SmartAccessChar c) =>
      QualifiedCharacteristic(
        characteristicId: Uuid.parse(c.uuid),
        serviceId: _serviceUuid,
        deviceId: id,
      );

  String _requireDevice() {
    final id = _deviceId;
    if (id == null) {
      throw const BleTransportException('Not Connected');
    }
    return id;
  }

  Future<void> _closeConnection() async {
    final sub = _connection;
    _connection = null;
    _deviceId = null;
    if (sub != null) {
      // flutter_reactive_ble: bağlantı akışının iptali bağlantıyı keser.
      await sub.cancel();
      _link.add(BleLinkState.disconnected);
    }
  }
}
