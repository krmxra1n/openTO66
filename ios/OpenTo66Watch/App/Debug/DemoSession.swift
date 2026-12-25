#if DEBUG
import Foundation
import OpenTo66WatchCore

/// Yalnızca DEBUG: `OPENTO66_DEMO` ile açılınca örnek oturumu gerçek depoya yazar;
/// uygulama onu saatteki gibi Keychain'den okuyup ekranları kurar.
enum DemoSession {
    static let isOn = ProcessInfo.processInfo.environment["OPENTO66_DEMO"] != nil
    /// Kadran kısayoluna dokunulmuş gibi açılış.
    static let openedURL = ProcessInfo.processInfo.environment["OPENTO66_URL"].flatMap(URL.init(string:))

    static func seed(_ blobs: KeychainBlobStore, _ keys: SecureEnclaveKeyStore) async {
        func quantity(_ value: Double, _ unit: String) -> [String: Any] { ["value": value, "unit": unit] }
        let tire: [String: Any] = ["pressure": quantity(2.4, "bar"), "temperature": quantity(21, "°C")]
        let vehicle = WatchVehicleData.fromWire(WireValue(native: [
            "batteryPercent": 58, "range": quantity(170, "km"), "batteryEnergyKwh": 51.2, "isCharging": false,
            "driveMode": "Konfor", "lowVoltagePercent": 87, "insideTemp": quantity(18, "°C"),
            "outsideTemp": quantity(12, "°C"), "odometer": quantity(24_518, "km"),
            "fetchedAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(-180)),
            "climate": ["on": false, "target": 21] as [String: Any],
            "tires": ["frontLeft": tire, "frontRight": tire, "rearLeft": tire, "rearRight": tire],
        ] as [String: Any]))
        // `docs/api-ornek.json` içindeki uydurma kimlikler.
        let bluetooth = CarBluetooth(
            namePrefix: "Example Car",
            service: "00000000-0000-4000-8000-000000000001",
            command: "00000000-0000-4000-8000-000000000002",
            status: "00000000-0000-4000-8000-000000000003"
        )
        var state = PersistedWatchState(accountId: "demo", vehicle: vehicle, bluetooth: bluetooth)
        if let key = try? await keys.ensureKey().publicKeyHex, let bytes = Hex.decode(key) {
            // Yalnızca biçimi doğru, imzasız sertifika: gerçek araç bunu kabul etmez.
            var certificate = Bytes(repeating: 0, count: 247)
            certificate.replaceSubrange(54..<119, with: bytes)
            state.certificateBase64 = Data(certificate).base64EncodedString()
            state.certificatePublicKeyHex = key
        }
        try? await WatchStateStore(blobs: blobs).save(state)
        UserDefaults.standard.set(true, forKey: "installed.v1")
    }
}
#endif
