import CoreLocation
import Flutter
import UIKit
import UserNotifications
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Yerel bildirimler (flutter_local_notifications README: iOS setup).
    // İzin burada İSTENMEZ; yalnızca Ayarlar > Bildirimler butonuyla istenir.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate

    // Arka plan izleme (workmanager_apple): BGAppRefreshTask kimliği Info.plist'teki
    // BGTaskSchedulerPermittedIdentifiers ile AYNI olmalı. Kayıt, didFinishLaunching
    // dönmeden ÖNCE yapılmalıdır (UIScene kullanıldığı için registerLaunchHandlers da çağrılır).
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
      WatchInbox.shared.reclaim()
    }
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "dev.opento66.refresh",
      earliestBeginInSeconds: NSNumber(value: 900)
    )
    WorkmanagerPlugin.registerLaunchHandlers()

    // Saatten gelen istek uygulamayı arka planda açmış olabilir.
    WatchInbox.shared.start()

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    #if DEBUG
      if WatchInbox.forcesOwnEngine { return }
    #endif
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Güvenli anahtar (Secure Enclave, ECDSA P-256) köprüsü: 'smart_access_ble_package'.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SmartAccessKeyPlugin") {
      SmartAccessKeyPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "BluetoothAccessPlugin") {
      BluetoothAccessPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LegacyLoginPlugin") {
      LegacyLoginPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PlaceFinder") {
      PlaceFinder.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "WatchInbox") {
      WatchInbox.shared.attach(to: registrar.messenger())
    }
  }
}

/// `dev.opento66/places`: yer adını CLGeocoder ile konuma çevirir.
/// Aranan metin ve sonuç loglanmaz.
enum PlaceFinder {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "dev.opento66/places", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "find",
        let args = call.arguments as? [String: Any],
        let query = args["query"] as? String, !query.isEmpty
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      var region: CLRegion?
      if let lat = args["lat"] as? Double, let lng = args["lng"] as? Double {
        region = CLCircularRegion(
          center: CLLocationCoordinate2D(latitude: lat, longitude: lng),
          radius: 15_000, identifier: "hint")
      }
      let geocoder = CLGeocoder()
      geocoder.geocodeAddressString(
        query, in: region, preferredLocale: Locale(identifier: "tr_TR")
      ) { places, _ in
        _ = geocoder  // sonuç gelene kadar yaşasın
        result(
          (places ?? []).compactMap { p -> [String: Any]? in
            guard let c = p.location?.coordinate else { return nil }
            return [
              "lat": c.latitude,
              "lng": c.longitude,
              "countryName": p.country ?? "",
              "city": p.administrativeArea ?? "",
              "district": p.subAdministrativeArea ?? p.locality ?? "",
              "street": p.thoroughfare ?? "",
              "houseNumber": p.subThoroughfare ?? "",
              "postalCode": p.postalCode ?? "",
            ]
          })
      }
    }
  }
}
