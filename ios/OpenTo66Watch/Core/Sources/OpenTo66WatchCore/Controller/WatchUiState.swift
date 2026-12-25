public enum WatchLinkStatus: Sendable, Equatable { case starting, connected, disconnected }

public enum WatchCertificateStatus: Sendable, Equatable { case none, requesting, available, failed }

/// UI'ın Türkçe metne çevireceği sabit bildirim kodları. Ham hata metni yoktur.
public enum WatchNotice: Sendable, Equatable, CaseIterable {
    case sessionUpdated
    case signedOut
    case dataDeleted
    case certificateAvailable
    case certificateRejected
    case unsupportedMessage
    case sendFailed
    case keyUnavailable
    case storageFailed
    /// Telefon isteği aldı sayıldı ama süresinde yanıt gelmedi.
    case phoneNotResponding
}

/// Saat UI'ının telefon tarafı için gözlemlediği tek durum. Token, sertifika
/// baytı, public key veya ham hata bu yapıda YOKTUR.
public struct WatchUiState: Sendable, Equatable {
    public var link: WatchLinkStatus = .starting
    public var keyReady = false
    public var hasSession = false
    public var certificateStatus: WatchCertificateStatus = .none
    public var certificateExpiresAtMs: Int64?
    /// Telefon, aracı bulmak için gereken Bluetooth kimliklerini yolladı mı?
    public var hasCarBluetooth = false
    public var vehicle: WatchVehicleData?
    public var lastUpdatedAtMs: Int64?
    public var refreshing = false
    public var climate: WatchClimate?
    /// Son klima isteği telefona ulaşmadı veya telefon gönderemedi.
    public var climateFailed = false
    public var notice: WatchNotice?
    public var noticeId = 0

    public init() {}
}
