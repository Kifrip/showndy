import AVFoundation
import Foundation

/// Audio work never edits the finalized video or touches the clipboard.
enum ClipProcessor {
    static func clipboard(video: URL) -> String {
        "Please take a look at this video:\n\(video.standardizedFileURL.path)"
    }

    enum AudioError: LocalizedError {
        case missingAAC, unavailable, invalidOutput
        var errorDescription: String? {
            switch self {
            case .missingAAC: return "The video has no AAC audio track."
            case .unavailable: return "macOS cannot save this track as M4A without re-encoding."
            case .invalidOutput: return "macOS did not create a complete audio file."
            }
        }
    }

    /// System error descriptions can use any macOS language; domain and code stay stable.
    static func errorMessage(_ error: Error) -> String {
        if let audio = error as? AudioError { return audio.errorDescription! }
        let issue = error as NSError
        return "System error: \(issue.domain) (code \(issue.code))"
    }

    static func extractAudio(video: URL, microphone: Bool) async throws -> URL? {
        guard microphone else { return nil }
        let destination = video.deletingPathExtension().appendingPathExtension("m4a")
        let files = FileManager.default
        guard !files.fileExists(atPath: destination.path) else {
            throw CocoaError(.fileWriteFileExists)
        }
        let asset = AVURLAsset(url: video)
        var firstAAC: AVAssetTrack?
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let formats = try await track.load(.formatDescriptions)
            if formats.contains(where: { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC }) {
                firstAAC = track
                break
            }
        }
        guard let source = firstAAC else { throw AudioError.missingAAC }
        let composition = AVMutableComposition()
        guard let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw AudioError.unavailable
        }
        try audio.insertTimeRange(try await source.load(.timeRange), of: source, at: .zero)
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough),
              exporter.supportedFileTypes.contains(.m4a) else { throw AudioError.unavailable }

        // A private sibling directory keeps unfinished output out of the recordings list.
        let staging = video.deletingLastPathComponent().appendingPathComponent(".Showndy-audio-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: staging) }
        let partial = staging.appendingPathComponent("audio.m4a")
        try await exporter.export(to: partial, as: .m4a)
        try Task.checkCancellation()
        let output = AVURLAsset(url: partial)
        let tracks = try await output.loadTracks(withMediaType: .audio)
        let videoTracks = try await output.loadTracks(withMediaType: .video)
        let size = try partial.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, tracks.count == 1, videoTracks.isEmpty,
              try await output.load(.duration).seconds > 0 else { throw AudioError.invalidOutput }
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: partial.path)
        try Task.checkCancellation()
        // link(2) publishes a complete file atomically and refuses an existing destination,
        // including a file created during export. Removing staging leaves the final link.
        try files.linkItem(at: partial, to: destination)
        return destination
    }
}
