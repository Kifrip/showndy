import Foundation

/// Copy synchronously; independent audio jobs can overlap the next recording.
@MainActor
final class ClipDelivery {
    typealias AudioExporter = (URL, Bool) async throws -> URL?
    private let copy: (String) -> Bool
    private let exportAudio: AudioExporter
    private var jobs: [UUID: Task<Void, Never>] = [:]
    private(set) var latestURL: URL?
    private(set) var latestClipboard: String?
    var pendingAudioCount: Int { jobs.count }
    var onChange: (() -> Void)?
    var onAudioWarning: ((URL, String) -> Void)?
    var onDrained: (() -> Void)?

    init(copy: @escaping (String) -> Bool,
         exportAudio: @escaping AudioExporter = ClipProcessor.extractAudio) {
        self.copy = copy
        self.exportAudio = exportAudio
    }

    @discardableResult
    func publish(video: URL, microphone: Bool) -> Bool {
        latestURL = video
        let text = ClipProcessor.clipboard(video: video)
        latestClipboard = text
        let copied = copy(text)
        if microphone {
            let id = UUID()
            let export = exportAudio
            jobs[id] = Task { [weak self] in
                let warning: String?
                do {
                    _ = try await export(video, true)
                    warning = nil
                } catch { warning = ClipProcessor.errorMessage(error) }
                guard let self, self.jobs.removeValue(forKey: id) != nil else { return }
                // Older jobs report only their own audio result; never overwrite newer clips.
                if let warning { self.onAudioWarning?(video, warning) }
                self.onChange?()
                if self.jobs.isEmpty { self.onDrained?() }
            }
        }
        onChange?()
        return copied
    }
}
