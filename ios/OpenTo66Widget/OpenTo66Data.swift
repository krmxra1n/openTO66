// openTO66 widget'larının ortak verisi, zaman çizelgesi ve dokunma hedefleri.
//
// Widget'lar yalnızca GÖSTERİR ve dokununca uygulamayı açar; araca komut göndermez.
// Veri: ortak alandaki (App Group) UserDefaults. Anahtarlar Flutter tarafındaki
// `lib/src/home_widget/widget_snapshot.dart` (WidgetKeys) ile aynıdır.
// Sözleşme: docs/WIDGETLAR.md. Dağıtım hedefi: iOS 15.0.

import SwiftUI
import WidgetKit

private let staleAfter: TimeInterval = 2 * 60 * 60  // 2 saat

// MARK: - Veri

struct OpenTo66Data {
    var soc: Int?
    var rangeKm: Int?
    var energy: String?
    var charging: Bool
    var power: String?
    var eta: String?
    var remaining: String?
    var inside: Int?
    var outside: Int?
    var tireFrontLeft: String?
    var tireFrontRight: String?
    var tireRearLeft: String?
    var tireRearRight: String?
    var tireUnit: String?
    var updatedAt: Date?
    var updatedText: String?

    /// Hiç veri yazılmadı (ilk kurulum / çıkış sonrası).
    var hasSnapshot: Bool { updatedAt != nil }

    /// Batarya odaklı görünümler için: yüzde de biliniyor olmalı.
    var hasData: Bool { soc != nil && updatedAt != nil }

    /// 2 saatten eski veri soluk gösterilir; "canlı" iddiası yoktur.
    func isStale(at date: Date) -> Bool {
        guard let updatedAt = updatedAt else { return true }
        return date.timeIntervalSince(updatedAt) > staleAfter
    }

    /// Eski veride şarj iddiası yapılmaz.
    func showsCharging(at date: Date) -> Bool {
        hasData && charging && !isStale(at: date)
    }

    /// Dört lastiğin en düşüğü. Biri bile bilinmiyorsa sonuç da bilinmez.
    var lowestTire: String? {
        let texts = [tireFrontLeft, tireFrontRight, tireRearLeft, tireRearRight].compactMap { $0 }
        guard texts.count == 4 else { return nil }
        let values: [(text: String, value: Double)] = texts.compactMap { text in
            guard let value = Double(text.replacingOccurrences(of: ",", with: ".")) else { return nil }
            return (text: text, value: value)
        }
        guard values.count == 4 else { return nil }
        return values.min { $0.value < $1.value }?.text
    }

    static let placeholder = OpenTo66Data(
        soc: 54, rangeKm: 131, energy: "46 kWh", charging: true, power: "8,3 kW",
        eta: "~15:05", remaining: "%100'e 3 sa 10 dk", inside: 21, outside: 8,
        tireFrontLeft: "2,6", tireFrontRight: "2,6", tireRearLeft: "2,5", tireRearRight: "2,4",
        tireUnit: "bar", updatedAt: Date(), updatedText: "11:46")

    static let empty = OpenTo66Data(
        soc: nil, rangeKm: nil, energy: nil, charging: false, power: nil,
        eta: nil, remaining: nil, inside: nil, outside: nil,
        tireFrontLeft: nil, tireFrontRight: nil, tireRearLeft: nil, tireRearRight: nil,
        tireUnit: nil, updatedAt: nil, updatedText: nil)

    static func load() -> OpenTo66Data {
        guard let d = UserDefaults(suiteName: SharedGroup.identifier) else { return .empty }
        func int(_ key: String) -> Int? { (d.object(forKey: key) as? NSNumber)?.intValue }
        func str(_ key: String) -> String? {
            guard let s = d.string(forKey: key), !s.isEmpty else { return nil }
            return s
        }
        var updated: Date? = nil
        if let ms = (d.object(forKey: "tw_updated_ms") as? NSNumber)?.int64Value {
            updated = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        }
        return OpenTo66Data(
            soc: int("tw_soc"),
            rangeKm: int("tw_range"),
            energy: str("tw_energy"),
            charging: d.bool(forKey: "tw_charging"),
            power: str("tw_power"),
            eta: str("tw_eta"),
            remaining: str("tw_remain"),
            inside: int("tw_inside"),
            outside: int("tw_outside"),
            tireFrontLeft: str("tw_tire_fl"),
            tireFrontRight: str("tw_tire_fr"),
            tireRearLeft: str("tw_tire_rl"),
            tireRearRight: str("tw_tire_rr"),
            tireUnit: str("tw_tire_unit"),
            updatedAt: updated,
            updatedText: str("tw_updated_text"))
    }

    /// Flutter'ın ortak alana yazdığı küçük PNG (`home_widget/tw_car.png`).
    /// Ağdan indirme yok.
    static func carImage() -> UIImage? {
        guard
            let base = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: SharedGroup.identifier)
        else { return nil }
        let path = base.appendingPathComponent("home_widget/tw_car.png").path
        return UIImage(contentsOfFile: path)
    }
}

// MARK: - Zaman çizelgesi

struct OpenTo66Entry: TimelineEntry {
    let date: Date
    let data: OpenTo66Data
    let car: UIImage?
}

/// Bütün widget'ların paylaştığı sağlayıcı.
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> OpenTo66Entry {
        OpenTo66Entry(date: Date(), data: .placeholder, car: OpenTo66Data.carImage())
    }

    func getSnapshot(in context: Context, completion: @escaping (OpenTo66Entry) -> Void) {
        let data: OpenTo66Data = context.isPreview ? .placeholder : OpenTo66Data.load()
        completion(OpenTo66Entry(date: Date(), data: data, car: OpenTo66Data.carImage()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<OpenTo66Entry>) -> Void) {
        let now = Date()
        let data = OpenTo66Data.load()
        let car = OpenTo66Data.carImage()
        var entries = [OpenTo66Entry(date: now, data: data, car: car)]
        // Veri 2 saati aşınca soluk görünüme geçmek için ikinci bir giriş.
        if let updated = data.updatedAt {
            let staleAt = updated.addingTimeInterval(staleAfter + 60)
            if staleAt > now {
                entries.append(OpenTo66Entry(date: staleAt, data: data, car: car))
            }
        }
        // Veri uygulamadan gelir (reloadTimelines); bu yalnızca emniyet yenilemesidir.
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(6 * 60 * 60))))
    }
}

// MARK: - Dokunma hedefleri

enum OpenTo66Target: String {
    case vehicle, charging, climate, key, route

    /// `homeWidget` sorgusu `home_widget` eklentisinin adresi yakalaması için gereklidir.
    var url: URL {
        URL(string: "opento66://open?homeWidget&target=\(rawValue)")!
    }
}

extension OpenTo66Entry {
    /// Araç ve batarya widget'larının hedefi: şarjdaysa Şarj ekranı.
    var vehicleTarget: OpenTo66Target {
        data.showsCharging(at: date) ? .charging : .vehicle
    }

    /// Kayıtlı ama 2 saatten eski veri.
    var isOld: Bool { data.hasSnapshot && data.isStale(at: date) }

    /// Eski veri soluk çizilir.
    var dimming: Double { isOld ? 0.5 : 1 }

    var lastDataText: String { "Son veri \(data.updatedText ?? "—")" }
}
