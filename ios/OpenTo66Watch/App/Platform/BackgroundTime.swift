import Foundation

/// Uygulama arka plana geçerken kısa bir işin bitmesi için sistemden süre ister.
enum BackgroundTime {
    static func hold(_ reason: String, until work: @escaping @Sendable () async -> Void) {
        let finished = DispatchSemaphore(value: 0)
        Task {
            await work()
            finished.signal()
        }
        ProcessInfo.processInfo.performExpiringActivity(withReason: reason) { isExpired in
            // Süre dolarsa ikinci kez `true` ile çağrılır ve bekleyen ilk çağrıyı bırakır.
            if isExpired { finished.signal() } else { finished.wait() }
        }
    }
}
