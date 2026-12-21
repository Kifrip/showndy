import Foundation

/// Capture events only: menu redraws never enter this state machine.
enum RecordingHUDState: Equatable {
    case hidden, ready, preparing, selecting, starting, recording(Date)
    case stopping, copied, cancelled, warning, error

    var title: String {
        switch self {
        case .hidden, .selecting: return ""
        case .ready: return "Showndy is ready"
        case .preparing: return "Preparing recording…"
        case .starting: return "Starting recording…"
        case .recording: return "Recording"
        case .stopping: return "Stopping…"
        case .copied: return "Copied · ⌘V to paste"
        case .cancelled: return "Start cancelled"
        case .warning: return "Warning · open Showndy menu"
        case .error: return "Error · open Showndy menu"
        }
    }

    var isVisible: Bool { self != .hidden && self != .selecting }
    var isRecording: Bool { if case .recording = self { return true }; return false }
    var isTransient: Bool {
        switch self {
        case .ready, .copied, .cancelled, .warning, .error: return true
        default: return false
        }
    }

    func elapsed(at date: Date) -> String {
        guard case let .recording(start) = self else { return "" }
        let seconds = max(0, Int(date.timeIntervalSince(start)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

/// Pure, clock-injected lifetime policy. A stale timeout cannot dismiss a newer state.
struct RecordingHUDModel {
    private(set) var state: RecordingHUDState = .hidden
    private(set) var revision: UInt64 = 0
    private(set) var deadline: Date?
    private(set) var isPresented = false

    @discardableResult
    mutating func receive(_ state: RecordingHUDState, at now: Date) -> Bool {
        guard state != self.state else { return false }
        self.state = state
        isPresented = state.isVisible
        revision &+= 1
        deadline = state.isTransient ? now.addingTimeInterval(2.5) : nil
        return true
    }

    @discardableResult
    mutating func expire(revision: UInt64, at now: Date) -> Bool {
        guard revision == self.revision, let deadline, now >= deadline else { return false }
        self.deadline = nil
        isPresented = false
        // Keep the consumed state so repeated notifications cannot resurrect it.
        return true
    }
}
