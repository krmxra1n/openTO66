import XCTest
@testable import OpenTo66WatchCore

final class ConcurrencyTests: XCTestCase {
    /// Dinleyici iptal edilirken yayın yapmak kilitlenmemeli: iptal, görevin kilidini
    /// tutarken `onTermination`'ı çağırır; yayın da kilit altında görevi uyandırır.
    func testCancellingWatcherWhilePublishingDoesNotDeadlock() async throws {
        let finished = expectation(description: "bitti")
        Task {
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<8 {
                    group.addTask {
                        for _ in 0..<300 {
                            let box = StateBox(0)
                            let watcher = Task { for await _ in box.stream() {} }
                            let publisher = Task { for i in 1...20 { box.set(i) } }
                            await Task.yield()
                            watcher.cancel()
                            await publisher.value
                            await watcher.value
                        }
                    }
                }
            }
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 15)
    }

    func testStreamStartsWithCurrentValueAndKeepsOrder() async throws {
        let box = StateBox(1)
        let stream = box.stream()
        box.set(2)
        box.set(2)
        box.update { $0 += 1 }
        var seen: [Int] = []
        for await value in stream {
            seen.append(value)
            if value == 3 { break }
        }
        XCTAssertEqual(seen, [1, 2, 3])
    }
}
