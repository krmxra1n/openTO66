/// Telefonun gönderdiği araç özetinin sayfalara bölünmüş hâli. Değeri olmayan
/// alan gösterilmez; konum ve kimlik bilgisi yoktur.
public struct VehicleDetails: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public let title: String
        public let value: String
        public var id: String { title }
    }

    public struct Tire: Equatable, Sendable {
        public let pressure: String?
        public let temperature: String?
    }

    public let rows: [Row]
    /// Ön sol, ön sağ, arka sol, arka sağ.
    public let tires: [Tire]
    public let pressureUnit: String?
    /// Tam derece; klima kadranının altına sığar.
    public let inside: String?
    public let outside: String?

    public var hasTires: Bool { tires.contains { $0.pressure != nil || $0.temperature != nil } }

    public init(_ v: WatchVehicleData) {
        func row(_ title: String, _ value: String?) -> Row? { value.map { Row(title: title, value: $0) } }
        rows = [
            row("Kilometre", WatchTexts.quantity(v.odometer)),
            row("Batarya", WatchTexts.quantity(WatchQuantity(value: v.batteryEnergyKwh, unit: "kWh"))),
            row("Şarj", v.isCharging == true ? v.chargeMode : nil),
            row("Sürüş", v.driveMode),
            row("12 V akü", v.lowVoltagePercent.map { "%\($0)" }),
        ].compactMap { $0 }

        tires = ["frontLeft", "frontRight", "rearLeft", "rearRight"].map { key in
            Tire(
                pressure: WatchTexts.number(v.tires[key]?.pressure?.value),
                temperature: WatchTexts.number(v.tires[key]?.temperature?.value).map { "\($0)°" }
            )
        }
        pressureUnit = v.tires.values.lazy.compactMap(\.pressure?.unit).first
        inside = WatchTexts.number(v.insideTemp?.value?.rounded()).map { "\($0)°" }
        outside = WatchTexts.number(v.outsideTemp?.value?.rounded()).map { "\($0)°" }
    }
}
