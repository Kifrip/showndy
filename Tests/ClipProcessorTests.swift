import AVFoundation
import Foundation

@main
struct ClipProcessorTests {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
    }

    static func packets(_ url: URL, audioIndex: Int = 0) async throws -> Data {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: tracks[audioIndex], outputSettings: nil)
        reader.add(output)
        guard reader.startReading() else { throw reader.error! }
        var result = Data()
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var bytes = Data(count: CMBlockBufferGetDataLength(block))
            let status = bytes.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            check(status == kCMBlockBufferNoErr, "Read AAC packets")
            result.append(bytes)
        }
        check(reader.status == .completed, "Read complete audio track")
        return result
    }

    static func expectFailure(_ video: URL) async {
        do {
            _ = try await ClipProcessor.extractAudio(video: video, microphone: true)
            preconditionFailure("Expected audio export to fail: \(video.lastPathComponent)")
        } catch { }
        check(!FileManager.default.fileExists(atPath: video.deletingPathExtension().appendingPathExtension("m4a").path), "No partial final M4A after failure")
    }

    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let voice = root.appendingPathComponent("voice fixture Ω.mp4")
        let silent = root.appendingPathComponent("silent.mp4")
        let original = try Data(contentsOf: voice)
        let source = AVURLAsset(url: voice)
        let sourceAudio = try await source.loadTracks(withMediaType: .audio)
        check(sourceAudio.count == 2, "Fixture has two different AAC tracks")
        let sourcePackets = try await packets(voice)
        let secondPackets = try await packets(voice, audioIndex: 1)
        check(!sourcePackets.isEmpty && sourcePackets != secondPackets, "Distinct nonempty AAC fixtures")

        let clipboard = ClipProcessor.clipboard(video: voice)
        check(clipboard == "Please take a look at this video:\n\(voice.path)", "Exact short request and absolute MP4 path")
        let skipped = try await ClipProcessor.extractAudio(video: silent, microphone: false)
        check(skipped == nil, "Microphone-off skips extraction")
        let missingSkipped = try await ClipProcessor.extractAudio(video: root.appendingPathComponent("missing.mp4"), microphone: false)
        check(missingSkipped == nil, "Microphone-off does not even load an asset")
        await expectFailure(silent)
        await expectFailure(root.appendingPathComponent("missing.mp4"))

        let destination = try await ClipProcessor.extractAudio(video: voice, microphone: true)!
        check(destination == voice.deletingPathExtension().appendingPathExtension("m4a"), "Sibling same-name M4A")
        let output = AVURLAsset(url: destination)
        let audioTracks = try await output.loadTracks(withMediaType: .audio)
        let videoTracks = try await output.loadTracks(withMediaType: .video)
        check(audioTracks.count == 1 && videoTracks.isEmpty, "Audio-only single-track output")
        let formats = try await audioTracks[0].load(.formatDescriptions)
        check(formats.allSatisfy { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC }, "Output stays AAC")
        let exportedPackets = try await packets(destination)
        check(exportedPackets == sourcePackets, "Lossless passthrough preserves every compressed byte of the first AAC track")
        let sourceDuration = try await sourceAudio[0].load(.timeRange).duration.seconds
        let outputDuration = try await output.load(.duration).seconds
        check(abs(sourceDuration - outputDuration) < 0.08, "Full track duration preserved")
        let permissions = try FileManager.default.attributesOfItem(atPath: destination.path)[.posixPermissions] as! NSNumber
        check(permissions.intValue == 0o600, "Private final audio file")
        let savedAudio = try Data(contentsOf: destination)
        do {
            _ = try await ClipProcessor.extractAudio(video: voice, microphone: true)
            preconditionFailure("Existing M4A must never be replaced")
        } catch { }
        let unchanged = try Data(contentsOf: destination)
        check(unchanged == savedAudio, "Existing output remains byte-for-byte unchanged")

        let broken = root.appendingPathComponent("broken.mp4")
        try Data("invalid fixture".utf8).write(to: broken)
        await expectFailure(broken)

        let concurrent = root.appendingPathComponent("concurrent.mp4")
        try original.write(to: concurrent)
        let successes = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    do { return try await ClipProcessor.extractAudio(video: concurrent, microphone: true) != nil }
                    catch { return false }
                }
            }
            var count = 0
            for await success in group { if success { count += 1 } }
            return count
        }
        check(successes == 1, "Concurrent exports publish once without overwriting")
        let concurrentPackets = try await packets(concurrent.deletingPathExtension().appendingPathExtension("m4a"))
        check(concurrentPackets == sourcePackets, "Concurrent publication produces complete AAC")

        let cancelled = root.appendingPathComponent("cancelled.mp4")
        try original.write(to: cancelled)
        let task = Task { try await ClipProcessor.extractAudio(video: cancelled, microphone: true) }
        task.cancel()
        do { _ = try await task.value; preconditionFailure("Cancelled export must fail") }
        catch { }
        check(!FileManager.default.fileExists(atPath: cancelled.deletingPathExtension().appendingPathExtension("m4a").path), "Cancellation leaves no final output")
        let preserved = try Data(contentsOf: voice)
        check(preserved == original, "Original MP4 including voice is unchanged")
        let remaining = try FileManager.default.contentsOfDirectory(atPath: root.path)
        check(!remaining.contains { $0.hasPrefix(".Showndy-audio-") }, "No staging files after success, failure, race, or cancellation")
        print("PASS: native AAC passthrough, first-track selection, mic-off, silent/missing/corrupt input, no overwrite, concurrent publication, cancellation, cleanup, original MP4")
    }
}
