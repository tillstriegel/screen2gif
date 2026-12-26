import Foundation
import Testing
@testable import Media

struct VideoReadTests {
    @Test func timeoutDoesNotCloseTheReaderMidFrame() async {
        let gate = DispatchSemaphore(value: 0)
        let returned = DispatchSemaphore(value: 0)
        let reads = FrameReadQueue(limit: .milliseconds(50))
        await #expect(throws: FrameReadTimeout.self) {
            try await reads.read {
                #expect(gate.wait(timeout: .now() + 3) == .success)
                returned.signal()
            }
        }
        await withCheckedContinuation { done in
            reads.finish {
                #expect(returned.wait(timeout: .now()) == .success)
                done.resume()
            }
            gate.signal()
        }
    }

    @Test func slowEncodingBetweenReadsDoesNotInterruptTheReader() async throws {
        let reads = FrameReadQueue(limit: .milliseconds(50))
        let first = try await reads.read { 1 }
        try await Task.sleep(for: .milliseconds(150))
        let next = try await reads.read { 2 }
        #expect(first == 1 && next == 2)
    }

    @Test func cancellationStopsWaitingAndDefersCleanup() async {
        let gate = DispatchSemaphore(value: 0)
        let returned = DispatchSemaphore(value: 0)
        let reads = FrameReadQueue()
        let started = AsyncStream<Void>.makeStream()
        let task = Task.detached {
            try await reads.read {
                started.continuation.yield()
                started.continuation.finish()
                #expect(gate.wait(timeout: .now() + 3) == .success)
                returned.signal()
            }
        }
        for await _ in started.stream { task.cancel() }
        await #expect(throws: CancellationError.self) { try await task.value }
        await withCheckedContinuation { done in
            reads.finish {
                #expect(returned.wait(timeout: .now()) == .success)
                done.resume()
            }
            gate.signal()
        }
    }

    @Test func endOfStreamAndFailureAreDistinct() async throws {
        struct BadFrame: Error {}
        let reads = FrameReadQueue()
        let end: Int? = try await reads.read { nil }
        #expect(end == nil)
        await #expect(throws: BadFrame.self) { try await reads.read { throw BadFrame() } }
    }
}
