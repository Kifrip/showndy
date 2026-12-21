import Foundation

@main
struct RecordingHUDTests {
    static func main() {
        let now = Date(timeIntervalSince1970: 10_000)
        var model = RecordingHUDModel()
        precondition(!model.isPresented)
        model.receive(.ready, at: now)
        let readyRevision = model.revision
        precondition(model.deadline == now.addingTimeInterval(2.5))
        precondition(!model.receive(.ready, at: now.addingTimeInterval(1)))
        precondition(model.deadline == now.addingTimeInterval(2.5), "Duplicate refresh must not extend lifetime")
        precondition(!model.expire(revision: readyRevision, at: now.addingTimeInterval(2.49)))
        precondition(model.expire(revision: readyRevision, at: now.addingTimeInterval(2.5)))
        precondition(!model.isPresented)
        precondition(!model.receive(.ready, at: now.addingTimeInterval(5)))
        precondition(!model.isPresented, "Consumed ready state must not resurrect")

        for state: RecordingHUDState in [.preparing, .selecting, .starting, .recording(now), .stopping] {
            model.receive(state, at: now)
            precondition(model.state == state)
            precondition(model.isPresented == (state != .selecting))
            precondition(model.deadline == nil, "Active states must persist")
            precondition(!model.expire(revision: readyRevision, at: now.addingTimeInterval(100)))
        }
        precondition(RecordingHUDState.recording(now).elapsed(at: now.addingTimeInterval(65)) == "01:05")
        precondition(RecordingHUDState.recording(now).elapsed(at: now.addingTimeInterval(-1)) == "00:00")

        for terminal: RecordingHUDState in [.copied, .cancelled, .warning, .error] {
            model.receive(.preparing, at: now)
            model.receive(terminal, at: now)
            let revision = model.revision
            precondition(model.isPresented)
            precondition(!model.receive(terminal, at: now.addingTimeInterval(2)))
            precondition(model.expire(revision: revision, at: now.addingTimeInterval(2.5)))
            precondition(!model.isPresented)
            precondition(!model.receive(terminal, at: now.addingTimeInterval(10)))
            precondition(!model.isPresented)
            model.receive(.recording(now), at: now)
            precondition(!model.expire(revision: revision, at: now.addingTimeInterval(100)))
            precondition(model.isPresented, "Stale terminal timeout must not hide a new recording")
        }
        model.receive(.selecting, at: now)
        precondition(!model.isPresented && model.deadline == nil)
        model.receive(.hidden, at: now)
        precondition(!model.isPresented)
        print("PASS: HUD transitions, selection hiding, elapsed, 2.5-second expiry, duplicate events, stale timeouts")
    }
}
