/// Taşıma katmanı hataları yalnızca sabit, içeriksiz kod taşır.
public struct WatchLinkError: Error, Equatable, Sendable {
    public let code: String
    public init(_ code: String) { self.code = code }
}

/// Telefonla konuşan taşıma sınırı.
///
/// `messages`: anlık mesaj kanalı; tek tüketicisi `WatchController`'dır.
/// `applicationContext`: telefonun son yazdığı bağlam; son değeri yeniden verir.
public protocol WatchLink: Sendable {
    var messages: AsyncStream<WireMessage> { get }
    var applicationContext: StateBox<WireMessage?> { get }
    var connection: StateBox<WatchLinkStatus> { get }

    func start() async throws
    func stop() async
    func refreshConnection() async throws
    func send(_ message: WireMessage) async throws
}
