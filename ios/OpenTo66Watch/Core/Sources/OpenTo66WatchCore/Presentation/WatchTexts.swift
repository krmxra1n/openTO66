import Foundation

/// Ekranın kısa Türkçe metinleri; davranışı test edilebilsin diye çekirdektedir.
public enum WatchTexts {
    /// Aracın tek satırlık durumu.
    public struct Headline: Equatable, Sendable {
        public enum Tone: Sendable { case locked, unlocked, charging, plain, connecting, unavailable }
        public let text: String
        public let tone: Tone

        public init(_ text: String, _ tone: Tone) {
            self.text = text
            self.tone = tone
        }
    }

    /// Halkanın içi: bağlıyken kilit, değilken şarj ya da araç adı.
    public static func headline(
        _ phase: CarLinkPhase, status: CarStatus?, isCharging: Bool, model: String
    ) -> Headline {
        switch phase {
        case .ready: return lock(status)
        case .connecting: return Headline("Bağlanıyor", .connecting)
        case .off, .away, .blocked, .unpaired:
            return isCharging ? Headline("Şarj oluyor", .charging) : Headline(model, .plain)
        }
    }

    /// Anahtar ekranı: kilit, varsa açık kalan kapı veya cam.
    public static func keyHeadline(_ phase: CarLinkPhase, status: CarStatus?) -> Headline {
        switch phase {
        case .ready:
            let base = lock(status)
            guard let status else { return base }
            if status.hasOpenDoor { return Headline("\(base.text) · Kapı açık", base.tone) }
            if status.hasOpenWindow { return Headline("\(base.text) · Cam açık", base.tone) }
            return base
        case .connecting: return Headline("Bağlanıyor", .connecting)
        case .off, .away: return Headline("Araç yakında değil", .unavailable)
        case .blocked: return Headline("Bağlanılamadı", .unavailable)
        case .unpaired: return Headline("Eşleşme silinmiş", .unavailable)
        }
    }

    private static func lock(_ status: CarStatus?) -> Headline {
        switch status?.isLocked {
        case true?: return Headline("Kilitli", .locked)
        case false?: return Headline("Kilit açık", .unlocked)
        case nil: return Headline("Bağlı", .plain)
        }
    }

    /// Dijital anahtar neden kullanılamıyor? Hazırsa `nil`.
    public static func keyObstacle(_ s: WatchUiState) -> String? {
        if !s.keyReady {
            return s.notice == .keyUnavailable ? "Saat anahtarı oluşturulamadı" : "Hazırlanıyor"
        }
        if !s.hasSession { return "iPhone’da openTO66’yı aç" }
        if !s.hasCarBluetooth { return "iPhone’da API dosyasını güncelle" }
        switch s.certificateStatus {
        case .available: return nil
        case .none, .requesting: return "Anahtar iPhone’dan geliyor"
        case .failed:
            switch s.notice {
            case .certificateRejected: return "Gelen anahtar bu saate ait değil"
            case .phoneNotResponding: return "iPhone yanıt vermedi"
            case .sendFailed: return "iPhone’a ulaşılamadı"
            default: return "Anahtar alınamadı"
            }
        }
    }

    public static func commandFailure(_ error: Error) -> String {
        guard case .commandRejected(let reason) = (error as? BleProtocolError)?.kind else {
            return "Araç onaylamadı"
        }
        switch reason {
        case .engineNotStartable: return "Şu an çalıştırılamıyor"
        case .busy: return "Önceki işlem sürüyor"
        default: return "Araca bağlanılamadı"
        }
    }

    public static func commandResult(_ outcome: CommandOutcome, _ command: CarCommand) -> String? {
        guard outcome == .accepted else { return nil }
        return command == .carStart ? "Çalıştırma isteği iletildi" : "Araç onaylamadı"
    }

    public static func climate(_ climate: WatchClimate?, failed: Bool) -> String {
        if failed { return "Gönderilemedi" }
        guard let isOn = climate?.isOn else { return "Klima" }
        if climate?.isPending == true { return isOn ? "Açılıyor" : "Kapanıyor" }
        return isOn ? "Açık" : "Kapalı"
    }

    // MARK: - Sayı ve zaman

    /// Türkçe gösterim: 21,5 · 412 · 24.518
    public static func number(_ value: Double?) -> String? {
        guard let value, value.isFinite, abs(value) < 1e15 else { return nil }
        let rounded = (value * 10).rounded() / 10 + 0 // "-0" yazılmasın.
        let text = String(format: rounded == rounded.rounded() ? "%.0f" : "%.1f", rounded)
        let parts = text.split(separator: ".")
        var grouped = ""
        for (offset, digit) in parts[0].reversed().enumerated() {
            if offset > 0, offset % 3 == 0, digit != "-" { grouped.append(".") }
            grouped.append(digit)
        }
        return ([String(grouped.reversed())] + parts.dropFirst().map(String.init)).joined(separator: ",")
    }

    public static func quantity(_ q: WatchQuantity?) -> String? {
        guard let q, let number = number(q.value) else { return nil }
        return [number, q.unit].compactMap { $0 }.joined(separator: " ")
    }

    /// Araç verisinin zamanı. Telefonun veriyi çektiği an esastır; bağlam uygulama
    /// açılışında yeniden okunduğundan saatin alma zamanı veriyi taze gösterebilir.
    public static func dataTimeMs(_ s: WatchUiState) -> Int64? {
        s.vehicle?.fetchedAt.flatMap(epochMs(iso8601:)) ?? s.lastUpdatedAtMs
    }

    /// Dart `toIso8601String` 3 veya 6 kesir basamağı yazar; kesir atılır.
    static func epochMs(iso8601 text: String) -> Int64? {
        let plain = text.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: plain).map { Int64($0.timeIntervalSince1970 * 1000) }
    }

    private static let months = [
        "Oca", "Şub", "Mar", "Nis", "May", "Haz", "Tem", "Ağu", "Eyl", "Eki", "Kas", "Ara",
    ]

    /// "1 Ara 2027"
    public static func day(_ ms: Int64?, in zone: TimeZone = .current) -> String? {
        guard let ms else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let date = Date(timeIntervalSince1970: Double(ms) / 1_000)
        let parts = calendar.dateComponents([.day, .month, .year], from: date)
        guard let day = parts.day, let month = parts.month, let year = parts.year else { return nil }
        return "\(day) \(months[month - 1]) \(year)"
    }

    public static func updatedAgo(_ updatedAtMs: Int64?, nowMs: Int64) -> String? {
        guard let updatedAtMs else { return nil }
        let minutes = max(0, nowMs - updatedAtMs) / 60_000
        if minutes < 1 { return "az önce" }
        if minutes < 60 { return "\(minutes) dk önce" }
        let hours = minutes / 60
        return hours < 24 ? "\(hours) sa önce" : "\(hours / 24) gün önce"
    }
}
