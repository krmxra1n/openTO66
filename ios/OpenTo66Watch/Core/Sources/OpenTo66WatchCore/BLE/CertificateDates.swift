import Foundation

/// Araç sertifikasının (0x21) geçerlilik tarihleri.
///
/// Kısa sertifikanın gövdesi: sürüm (1), kullanıcı (16), VIN (17), veriliş (6),
/// bitiş (6), bayraklar (8), açık anahtar (65). Tarih: dakika, saat, gün, ay, yıl
/// (2 bayt, küçük uç önce), UTC. Telefondaki eşi:
/// `lib/src/digitalkey/certificate_dates.dart`.
struct CertificateDates: Equatable {
    let issuedAt: Date
    let expiresAt: Date

    /// Beklenen biçimde değilse `nil`; o zaman tarihe dayalı karar verilmez.
    init?(_ certificate: Bytes) {
        guard let issued = Self.date(in: certificate, at: 34),
              let expires = Self.date(in: certificate, at: 40),
              expires > issued
        else { return nil }
        issuedAt = issued
        expiresAt = expires
    }

    /// Süresinin dörtte biri geçen sertifika yenilenir: bir yıllıkta yaklaşık üç
    /// ay. O gün olmazsa kalan dokuz ay boyunca yeniden denenir.
    func needsRenewal(at now: Date) -> Bool {
        now >= issuedAt.addingTimeInterval(expiresAt.timeIntervalSince(issuedAt) / 4)
    }

    func isExpired(at now: Date) -> Bool { now >= expiresAt }

    private static func date(in bytes: Bytes, at offset: Int) -> Date? {
        guard bytes.count >= offset + 6 else { return nil }
        let year = Int(bytes[offset + 4]) | Int(bytes[offset + 5]) << 8
        guard (2020...2100).contains(year) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = DateComponents(
            calendar: calendar, timeZone: calendar.timeZone, year: year,
            month: Int(bytes[offset + 3]), day: Int(bytes[offset + 2]),
            hour: Int(bytes[offset + 1]), minute: Int(bytes[offset])
        )
        return parts.isValidDate ? parts.date : nil
    }
}
