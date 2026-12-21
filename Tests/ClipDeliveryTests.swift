import Foundation

@MainActor
final class ExportGate {
    var pending: [URL: CheckedContinuation<URL?, Error>] = [:]
    func export(_ url: URL, microphone: Bool) async throws -> URL? {
        precondition(microphone)
        return try await withCheckedThrowingContinuation { pending[url] = $0 }
    }
    func finish(_ url: URL, failure: Bool = false) {
        let continuation = pending.removeValue(forKey: url)!
        if failure { continuation.resume(throwing: CocoaError(.fileWriteNoPermission)) }
        else { continuation.resume(returning: url.deletingPathExtension().appendingPathExtension("m4a")) }
    }
}

@main
struct ClipDeliveryTests {
    @MainActor
    static func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<2000 {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        preconditionFailure("Background event did not finish")
    }

    @MainActor
    static func main() async throws {
        let gate = ExportGate()
        var clipboardWrites: [String] = []
        var warnings: [URL] = []
        var drained = 0
        let delivery = ClipDelivery(copy: { clipboardWrites.append($0); return true }, exportAudio: gate.export)
        delivery.onAudioWarning = { url, _ in warnings.append(url) }
        delivery.onDrained = { drained += 1 }
        let first = URL(fileURLWithPath: "/synthetic/first.mp4")
        let second = URL(fileURLWithPath: "/synthetic/second.mp4")
        let third = URL(fileURLWithPath: "/synthetic/third.mp4")
        precondition(delivery.publish(video: first, microphone: true))
        precondition(clipboardWrites == [ClipProcessor.clipboard(video: first)], "Copy finishes before any audio export can finish")
        precondition(delivery.pendingAudioCount == 1 && drained == 0, "Quit must wait for pending audio")
        precondition(gate.pending.isEmpty, "Publication returns synchronously without waiting for audio")
        precondition(delivery.publish(video: second, microphone: true), "Next recording can publish while old audio waits")
        precondition(delivery.pendingAudioCount == 2 && clipboardWrites.count == 2)
        try await waitUntil { gate.pending.count == 2 }
        gate.finish(second)
        try await waitUntil { delivery.pendingAudioCount == 1 }
        precondition(drained == 0, "Newest job finishing cannot let quit truncate an older export")
        precondition(delivery.publish(video: third, microphone: false))
        precondition(delivery.pendingAudioCount == 1, "Mic-off does not enqueue a job")
        gate.finish(first, failure: true)
        try await waitUntil { delivery.pendingAudioCount == 0 }
        precondition(drained == 1 && warnings == [first], "Old failure reports its own video and drains safely")
        precondition(clipboardWrites.count == 3 && delivery.latestURL == third)
        precondition(delivery.latestClipboard == ClipProcessor.clipboard(video: third), "Stale completions never replace latest clip or clipboard")
        let failedCopy = ClipDelivery(copy: { _ in false }, exportAudio: gate.export)
        precondition(!failedCopy.publish(video: first, microphone: false))
        precondition(failedCopy.latestClipboard == ClipProcessor.clipboard(video: first), "Failed clipboard copy remains available for menu retry")
        print("PASS: immediate copy, overlapping recordings, mic-off, out-of-order jobs, menu warning identity, safe-quit drain, stale completion protection, clipboard retry")
    }
}
