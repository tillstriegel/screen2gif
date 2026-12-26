import Foundation
import Testing
@testable import Media

struct VideoReadTests {
    @Test func interruptionAndCleanupStopTheReaderOnlyOnce() {
        let stopped = DispatchSemaphore(value: 0)
        let watchdog = FrameReadWatchdog { stopped.signal() }
        watchdog.interrupt()
        #expect(stopped.wait(timeout: .now() + 2) == .success)
        DispatchQueue.concurrentPerform(iterations: 16) { _ in watchdog.finish() }
        #expect(stopped.wait(timeout: .now()) == .timedOut)
    }

    @Test func aBlockedReadIsInterrupted() async throws {
        let gate = DispatchSemaphore(value: 0)
        let watchdog = FrameReadWatchdog(limit: .milliseconds(50)) { gate.signal() }
        let result = try await Task.detached {
            try watchdog.read { gate.wait(timeout: .now() + 3) }
        }.value
        #expect(result == .success)
    }

    @Test func slowEncodingBetweenReadsDoesNotInterruptTheReader() async throws {
        let gate = DispatchSemaphore(value: 0)
        let watchdog = FrameReadWatchdog(limit: .milliseconds(50)) { gate.signal() }
        try watchdog.read {}
        try await Task.sleep(for: .milliseconds(150))
        let next = try watchdog.read { gate.wait(timeout: .now()) }
        #expect(next == .timedOut)
    }

    @Test func cancellationUnblocksAnActiveRead() async {
        let gate = DispatchSemaphore(value: 0)
        let watchdog = FrameReadWatchdog { gate.signal() }
        let started = AsyncStream<Void>.makeStream()
        let task = Task.detached {
            try await withTaskCancellationHandler {
                try watchdog.read {
                    started.continuation.yield()
                    started.continuation.finish()
                    #expect(gate.wait(timeout: .now() + 3) == .success)
                }
            } onCancel: {
                watchdog.interrupt()
            }
        }
        for await _ in started.stream { task.cancel() }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
