import Foundation
import OpenTo66WatchCore
import WatchConnectivity

/// Telefondaki `watch_connectivity` eklentisinin iOS tarafıyla konuşur.
///
/// Eklenti yanıtsız `sendMessage` ve `updateApplicationContext` kullanır;
/// gövde native sözlüktür (Android'deki Java serileştirmesi burada yoktur).
final class WatchConnectivityLink: NSObject, WatchLink, WCSessionDelegate, @unchecked Sendable {
    let messages: AsyncStream<WireMessage>
    let applicationContext = StateBox<WireMessage?>(nil)
    let connection = StateBox(WatchLinkStatus.starting)

    private let sink: AsyncStream<WireMessage>.Continuation
    private let session = WCSession.default
    private let activation = Deferred<Void>()
    private let inBackground = StateBox(false)

    override init() {
        (messages, sink) = AsyncStream.makeStream(of: WireMessage.self)
        super.init()
    }

    func start() async throws {
        session.delegate = self
        session.activate()
        do {
            try await withTimeout(milliseconds: 10_000) { [activation] in try await activation.value() }
        } catch {
            throw WatchLinkError("wc_activation_failed")
        }
    }

    func stop() async {
        connection.set(.disconnected)
        sink.finish()
    }

    func refreshConnection() async throws {
        if session.activationState == .activated {
            // Bağlam, saat arka plandayken değişmiş olabilir; yalnız activation
            // anında okumakla yetinme. Aynı değer StateBox'ta yeniden yayılmaz.
            receiveContext(session.receivedApplicationContext)
            publishConnection()
        } else {
            session.activate()
        }
    }

    /// Ön plana dönüşte WCSession'ın sakladığı son application context'i oku.
    /// Telefon sertifikayı kuyruklu context'e yazdıysa saat uygulaması arka
    /// planda kalmış olsa bile burada yakalanır.
    func refreshLatestApplicationContext() {
        guard session.activationState == .activated else { return }
        receiveContext(session.receivedApplicationContext)
    }

    /// Arka planda uyandırılınca telefonun yolladığı her şey teslim edilene kadar
    /// bekler. Sistem kısa süre verir; gelmeyen veri sonraki uyanışa kalır.
    func finishReceiving() async {
        for _ in 0..<50 where session.activationState != .activated || session.hasContentPending {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        refreshLatestApplicationContext()
    }

    /// Uygulama askıya alınırken telefon `sendMessage` ile ulaşamaz ve bekleyen
    /// sertifika yanıtı kaybolur. Bağlantı bu sürede "kopuk" sayılır; öne
    /// dönünce controller yarım kalan isteği kendi kuralıyla yineler.
    func setInBackground(_ value: Bool) {
        inBackground.set(value)
        if !value { refreshLatestApplicationContext() }
        if session.activationState == .activated { publishConnection() }
    }

    func send(_ message: WireMessage) async throws {
        guard session.activationState == .activated, session.isReachable else {
            if session.activationState == .activated { publishConnection() }
            throw WatchLinkError("wc_unreachable")
        }
        let outcome = Deferred<Void>()
        session.sendMessage(message.toWireDictionary(), replyHandler: nil) { [connection] _ in
            // Kabul edildi sayıldıktan sonra gelen hata: bekleyen istek düşsün.
            // Kendiliğinden yeniden bağlanılmaz; döngüye girilmez.
            if !outcome.fail(WatchLinkError("wc_send_failed")) { connection.set(.disconnected) }
        }
        // Yanıtsız mesajda başarı bildirimi yoktur; hata için kısa süre beklenir.
        do {
            try await withTimeout(milliseconds: 1_500) { try await outcome.value() }
        } catch is OperationTimeout {
            if !outcome.succeed(()) { throw WatchLinkError("wc_send_failed") }
        }
    }

    private func publishConnection() {
        connection.set(session.isReachable && !inBackground.value ? .connected : .disconnected)
    }

    private func receiveContext(_ context: [String: Any]) {
        if let message = WireMessage.tryParse(context) { applicationContext.set(message) }
    }

    // MARK: - WCSessionDelegate

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard activationState == .activated else {
            activation.fail(WatchLinkError("wc_activation_failed"))
            return
        }
        // Uygulama kapalıyken yazılan son bağlam delege ile tekrar gelmez.
        receiveContext(session.receivedApplicationContext)
        publishConnection()
        activation.succeed(())
    }

    func sessionReachabilityDidChange(_ session: WCSession) { publishConnection() }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let parsed = WireMessage.tryParse(message) { sink.yield(parsed) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receiveContext(applicationContext)
    }
}
