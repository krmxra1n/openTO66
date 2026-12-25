import Foundation

extension NSLock {
    @discardableResult
    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

/// Son değeri tutan, abone olana önce onu veren yayıncı (Kotlin `StateFlow` karşılığı).
/// Eşit değer yeniden yayınlanmaz.
///
/// `lock` tutulurken aboneler uyandırılır; bu, görevin kendi kilidini bekleyebilir.
/// Görev iptali ise o kilidi tutarken `onTermination`'ı çağırır. İkisi birbirini
/// beklemesin diye ayrılan aboneler ayrı ve kısa bir kilitle not edilir.
public final class StateBox<Value: Sendable & Equatable>: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Value
    private var nextId = 0
    private var subscribers: [Int: AsyncStream<Value>.Continuation] = [:]
    private let endedLock = NSLock()
    private var ended: [Int] = []

    public init(_ initial: Value) {
        current = initial
    }

    public var value: Value { lock.locked { current } }

    public func set(_ newValue: Value) { update { $0 = newValue } }

    /// Okuyup değiştirmeyi tek adımda yapar.
    public func update(_ change: (inout Value) -> Void) {
        lock.locked {
            var next = current
            change(&next)
            guard next != current else { return }
            current = next
            removeEnded()
            // Sıra bozulmasın diye kilit altında yayınlanır; yield abone kodu çalıştırmaz.
            for subscriber in subscribers.values { subscriber.yield(next) }
        }
    }

    public func stream() -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self)
        let id: Int = lock.locked {
            removeEnded()
            let id = nextId
            nextId += 1
            subscribers[id] = continuation
            continuation.yield(current)
            return id
        }
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            self.endedLock.locked { self.ended.append(id) }
        }
        return stream
    }

    /// `lock` altında çağrılır.
    private func removeEnded() {
        let ids = endedLock.locked {
            defer { ended.removeAll() }
            return ended
        }
        for id in ids { subscribers.removeValue(forKey: id) }
    }
}

/// Bir kez tamamlanan, iptale duyarlı bekleme noktası (`CompletableDeferred` karşılığı).
public final class Deferred<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, Error>?
    private var nextId = 0
    private var waiters: [Int: CheckedContinuation<Value, Error>] = [:]
    private var cancelled: Set<Int> = []

    public init() {}

    public var isCompleted: Bool { lock.locked { result != nil } }

    @discardableResult
    public func succeed(_ value: Value) -> Bool { finish(.success(value)) }

    @discardableResult
    public func fail(_ error: Error) -> Bool { finish(.failure(error)) }

    private func finish(_ outcome: Result<Value, Error>) -> Bool {
        let pending: [CheckedContinuation<Value, Error>]? = lock.locked {
            guard result == nil else { return nil }
            result = outcome
            defer { waiters.removeAll() }
            return Array(waiters.values)
        }
        guard let pending else { return false }
        for waiter in pending { waiter.resume(with: outcome) }
        return true
    }

    public func value() async throws -> Value {
        let id: Int = lock.locked {
            nextId += 1
            return nextId
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let immediate: Result<Value, Error>? = lock.locked {
                    if let result { return result }
                    if cancelled.remove(id) != nil { return .failure(CancellationError()) }
                    waiters[id] = continuation
                    return nil
                }
                if let immediate { continuation.resume(with: immediate) }
            }
        } onCancel: {
            let waiter: CheckedContinuation<Value, Error>? = lock.locked {
                if let waiter = waiters.removeValue(forKey: id) { return waiter }
                cancelled.insert(id)
                return nil
            }
            waiter?.resume(throwing: CancellationError())
        }
    }
}

/// Sıralı (FIFO) asenkron kilit. Actor'ler `await` noktalarında yeniden
/// girilebilir olduğundan çok adımlı işlemler bununla sıraya sokulur.
final class AsyncMutex: @unchecked Sendable {
    private let lock = NSLock()
    private var isLocked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let free: Bool = lock.locked {
                if isLocked {
                    waiters.append(continuation)
                    return false
                }
                isLocked = true
                return true
            }
            if free { continuation.resume() }
        }
    }

    func release() {
        let next: CheckedContinuation<Void, Never>? = lock.locked {
            if waiters.isEmpty {
                isLocked = false
                return nil
            }
            return waiters.removeFirst()
        }
        next?.resume()
    }
}

public struct OperationTimeout: Error, Equatable {}

/// `operation` süre içinde bitmezse iptal edilir ve [OperationTimeout] fırlatılır.
public func withTimeout<T: Sendable>(
    milliseconds: Int,
    _ operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(max(0, milliseconds)) * 1_000_000)
            throw OperationTimeout()
        }
        defer { group.cancelAll() }
        guard let first = try await group.next() else { throw CancellationError() }
        return first
    }
}

public typealias MillisClock = @Sendable () -> Int64

public let systemMillis: MillisClock = { Int64(Date().timeIntervalSince1970 * 1000) }
