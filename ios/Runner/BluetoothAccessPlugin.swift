import CoreBluetooth
import Flutter
import UIKit

/// `dev.opento66/bluetooth`: iOS Bluetooth iznini ister ve radyo durumunu bildirir.
///
/// `request` yanıtları: `granted`, `denied`, `off`, `unsupported`. İzin daha önce
/// sorulmadıysa sistem penceresi açılır ve kullanıcı seçene kadar beklenir.
final class BluetoothAccessPlugin: NSObject, CBCentralManagerDelegate {
  private static let shared = BluetoothAccessPlugin()

  private var central: CBCentralManager?
  private var pending: [FlutterResult] = []
  private var activeObserver: NSObjectProtocol?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "dev.opento66/bluetooth", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "request" else {
        result(FlutterMethodNotImplemented)
        return
      }
      shared.request(result)
    }
  }

  private func request(_ result: @escaping FlutterResult) {
    pending.append(result)
    guard central == nil else { return }
    // Yöneticiyi oluşturmak, izin henüz sorulmadıysa sistem penceresini açar.
    central = CBCentralManager(
      delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    // Reddetme durumunda yeni bir durum bildirimi gelmeyebilir; pencere
    // kapanınca uygulama yeniden etkinleşir ve karar o anda okunur.
    activeObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.resolve() }
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) { resolve() }

  private func resolve() {
    guard let central else { return }
    switch CBManager.authorization {
    case .notDetermined:
      return
    case .denied, .restricted:
      finish("denied")
    case .allowedAlways:
      switch central.state {
      case .poweredOn: finish("granted")
      case .poweredOff: finish("off")
      case .unsupported: finish("unsupported")
      case .unknown, .resetting, .unauthorized: return
      @unknown default: return
      }
    @unknown default:
      finish("denied")
    }
  }

  private func finish(_ answer: String) {
    central?.delegate = nil
    central = nil
    if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    activeObserver = nil
    let waiting = pending
    pending = []
    waiting.forEach { $0(answer) }
  }
}
