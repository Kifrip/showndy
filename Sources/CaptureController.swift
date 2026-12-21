import AppKit
import AVFoundation
import ScreenCaptureKit

enum CaptureMode: Int, CaseIterable {
    case display, frontWindow, rectangle
    var title: String {
        switch self {
        case .display: return "Screen under pointer"
        case .frontWindow: return "Front window"
        case .rectangle: return "Selected area"
        }
    }
    var symbol: String {
        switch self {
        case .display: return "display"
        case .frontWindow: return "macwindow"
        case .rectangle: return "rectangle.dashed"
        }
    }
}

struct CaptureProblem: LocalizedError {
    let message: String
    var settings: String? = nil
    var isWarning = false
    var errorDescription: String? { message }
}

@MainActor
final class CaptureController: NSObject {
    enum Phase { case idle, preparing, selecting, starting, recording, stopping }
    private(set) var phase: Phase = .idle { didSet { onChange?() } }
    private(set) var message = "Ready to record · ⌥V"
    private(set) var startedAt: Date?
    var latestClipboard: String? { delivery.latestClipboard }
    var latestURL: URL? { delivery.latestURL }
    var pendingAudioCount: Int { delivery.pendingAudioCount }
    private var pendingStops = 0
    var isSettled: Bool { !isBusy && pendingAudioCount == 0 && pendingStops == 0 }
    private let delivery = ClipDelivery(copy: { text in
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    })
    var microphone = (UserDefaults.standard.object(forKey: "microphone") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(microphone, forKey: "microphone") }
    }
    var mode = CaptureMode(rawValue: UserDefaults.standard.integer(forKey: "captureMode")) ?? .display {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "captureMode") }
    }
    var onChange: (() -> Void)?
    var onHUD: ((RecordingHUDState) -> Void)?
    var onHUDScreen: ((NSScreen) -> Void)?
    var onProblem: ((CaptureProblem) -> Void)?
    var onSettled: (() -> Void)?
    var onAudioProblem: ((CaptureProblem) -> Void)?
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var outputURL: URL?
    private var recordingMicrophone = false
    private var cancelRequested = false
    private var streamStarted = false
    private var finishing = false
    private var streamWarning: String?
    private var finalizationWatchdog: Task<Void, Never>?
    private let selector = RectangleSelector()

    override init() {
        super.init()
        delivery.onChange = { [weak self] in self?.onChange?() }
        delivery.onDrained = { [weak self] in self?.notifySettled() }
        delivery.onAudioWarning = { [weak self] video, reason in
            self?.onAudioProblem?(CaptureProblem(message: "Could not save separate audio: \(reason)\nVideo saved: \(video.path)", isWarning: true))
        }
    }

    private func notifySettled() {
        if isSettled { onSettled?() }
    }

    nonisolated static var recordingsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Showndy", isDirectory: true)
    }

    var isBusy: Bool { phase != .idle }
    var elapsed: String {
        let seconds = max(0, Int(Date().timeIntervalSince(startedAt ?? Date())))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    func toggle() {
        switch phase {
        case .idle:
            // Snapshot only on this explicit action, before our selection UI activates.
            let pointer = NSEvent.mouseLocation
            let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let chosenMode = mode
            let mic = microphone
            cancelRequested = false
            finishing = false
            streamWarning = nil
            message = "Preparing recording… · ⌥V to cancel"
            phase = .preparing
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main {
                onHUDScreen?(screen)
            }
            onHUD?(.preparing)
            Task { await prepare(pointer: pointer, frontPID: frontPID, mode: chosenMode, microphone: mic) }
        case .preparing, .selecting, .starting:
            cancelRequested = true
            selector.cancel()
            message = "Cancelling start…"
            onChange?()
            if streamStarted { stop() }
        case .recording:
            stop()
        case .stopping:
            break
        }
    }

    func requestFinish() {
        switch phase {
        case .recording: stop()
        case .preparing, .selecting, .starting: toggle()
        default: break
        }
    }

    private func prepare(pointer: CGPoint, frontPID: pid_t?, mode: CaptureMode, microphone: Bool) async {
        do {
            guard !cancelRequested else { resetCancelled(); return }
            guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
                throw CaptureProblem(message: "Allow Showndy to record your screen in System Settings → Privacy & Security → Screen & System Audio Recording. Restart Showndy if macOS asks, then try again.", settings: "Privacy_ScreenCapture")
            }
            guard !cancelRequested else { resetCancelled(); return }
            if microphone {
                let granted: Bool
                switch AVCaptureDevice.authorizationStatus(for: .audio) {
                case .authorized: granted = true
                case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .audio)
                default: granted = false
                }
                guard !cancelRequested else { resetCancelled(); return }
                guard granted else {
                    throw CaptureProblem(message: "Microphone access is unavailable. Allow Showndy access in System Settings → Privacy & Security → Microphone, or turn off Microphone in the Showndy menu and try recording again.", settings: "Privacy_Microphone")
                }
                guard AVCaptureDevice.default(for: .audio) != nil else {
                    throw CaptureProblem(message: "No microphone was found. Connect a microphone or turn off Microphone in the Showndy menu.")
                }
            }
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard !cancelRequested else { resetCancelled(); return }
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main,
                  let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else {
                throw CaptureProblem(message: "The screen is unavailable. Connect a display and try recording again.")
            }

            let filter: SCContentFilter
            var sourceRect: CGRect?
            var size: CGSize
            var scale = screen.backingScaleFactor
            if mode == .frontWindow {
                let orderedIDs = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
                    .filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == frontPID && ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 }
                    .compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
                guard let window = orderedIDs.compactMap({ id in content.windows.first(where: { $0.windowID == id && $0.frame.width > 1 && $0.frame.height > 1 }) }).first,
                      window.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier else {
                    throw CaptureProblem(message: "The front window is unavailable. Switch to the app you want to record and press ⌥V, or choose another mode in the Showndy menu.")
                }
                filter = SCContentFilter(desktopIndependentWindow: window)
                // ScreenCaptureKit window frames use global top-left coordinates.
                let top = NSScreen.screens.first?.frame.maxY ?? 0
                let center = CGPoint(x: window.frame.midX, y: top - window.frame.midY)
                if let target = NSScreen.screens.first(where: { $0.frame.contains(center) }) { onHUDScreen?(target) }
                size = filter.contentRect.size
                scale = CGFloat(filter.pointPixelScale)
            } else {
                // The preparation panel is visible now, before region selection hides it.
                let pid = ProcessInfo.processInfo.processIdentifier
                var ownApp = content.applications.first { $0.processID == pid }
                if ownApp == nil {
                    let all = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
                    guard !cancelRequested else { resetCancelled(); return }
                    ownApp = all.applications.first { $0.processID == pid }
                }
                if let ownApp {
                    filter = SCContentFilter(display: display, excludingApplications: [ownApp], exceptingWindows: [])
                } else {
                    filter = SCContentFilter(display: display, excludingWindows: content.windows.filter {
                        $0.owningApplication?.processID == pid
                    })
                }
                size = CGSize(width: screen.frame.width, height: screen.frame.height)
                if mode == .rectangle {
                    message = "Select an area · Esc to cancel"
                    phase = .selecting
                    onHUD?(.selecting)
                    guard let rectangle = await selector.select(on: screen), !cancelRequested else { resetCancelled(); return }
                    sourceRect = rectangle
                    size = rectangle.size
                }
            }

            guard !cancelRequested else { resetCancelled(); return }
            try Self.ensureFolder()
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            let url = Self.recordingsFolder.appendingPathComponent("\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(8)).mp4")
            let config = SCStreamConfiguration()
            let pixels = CGSize(width: size.width * scale, height: size.height * scale)
            let ratio = min(1, min(3840 / max(1, pixels.width), 2160 / max(1, pixels.height)))
            config.width = max(2, Int(pixels.width * ratio) / 2 * 2)
            config.height = max(2, Int(pixels.height * ratio) / 2 * 2)
            config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            config.queueDepth = 5
            config.showsCursor = true
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.showMouseClicks = true
            config.capturesAudio = false
            config.captureMicrophone = microphone
            if microphone { config.microphoneCaptureDeviceID = AVCaptureDevice.default(for: .audio)?.uniqueID }
            if let sourceRect { config.sourceRect = sourceRect }
            let recordingConfig = SCRecordingOutputConfiguration()
            recordingConfig.outputURL = url
            recordingConfig.videoCodecType = .h264
            recordingConfig.outputFileType = .mp4
            let recordingOutput = SCRecordingOutput(configuration: recordingConfig, delegate: self)
            let captureStream = SCStream(filter: filter, configuration: config, delegate: self)
            try captureStream.addRecordingOutput(recordingOutput)
            self.stream = captureStream
            self.output = recordingOutput
            self.outputURL = url
            self.recordingMicrophone = microphone
            message = "Starting recording…"
            phase = .starting
            onHUD?(.starting)
            do {
                try await captureStream.startCapture()
            } catch {
                // A delegate may already have finalized this stream or started another session.
                guard self.stream === captureStream else { return }
                throw error
            }
            guard self.stream === captureStream else { return }
            streamStarted = true
            if cancelRequested { stop() }
            // The recording-output callback is the authoritative recording start.
        } catch {
            // A failed start must never leave a background stream or publish an incomplete file.
            let failedStream = stream
            let failedURL = outputURL
            clearCapture()
            if let failedStream { try? await failedStream.stopCapture() }
            if cancelRequested { resetCancelled(discarding: failedURL) } else { report(error) }
        }
    }

    static func ensureFolder(at folder: URL = recordingsFolder) throws {
        let files = FileManager.default
        if !files.fileExists(atPath: folder.path) {
            try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
        }
        let attributes = try files.attributesOfItem(atPath: folder.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
              (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700 else {
            throw CaptureProblem(message: "Showndy needs a private folder that you own. In Finder, check Sharing & Permissions for \(folder.path). Use a folder with access limited to your account, not a symbolic link.")
        }
    }

    private func stop() {
        guard let stream, phase == .recording || phase == .starting else { return }
        message = cancelRequested ? "Cancelling start…" : "Stopping recording…"
        phase = .stopping
        onHUD?(.stopping)
        watchFinalization(of: stream)
        pendingStops += 1
        Task {
            defer { pendingStops -= 1; notifySettled() }
            do { try await stream.stopCapture() }
            catch {
                guard self.stream === stream else { return }
                self.captureFailed(error)
            }
        }
    }

    private func clearCapture() {
        finalizationWatchdog?.cancel()
        finalizationWatchdog = nil
        stream = nil
        streamStarted = false
        output = nil
        outputURL = nil
        startedAt = nil
    }

    private func watchFinalization(of watchedStream: SCStream) {
        guard finalizationWatchdog == nil else { return }
        finalizationWatchdog = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { return }
            guard let self, self.stream === watchedStream, self.phase == .stopping else { return }
            // A slow writer can still deliver a valid file. Keep its delegate attached.
            self.message = "macOS is still saving the recording…"
            self.onChange?()
            // Recover from a lost delegate callback without declaring the file complete.
            do { try await Task.sleep(nanoseconds: 100_000_000_000) } catch { return }
            guard self.stream === watchedStream, self.phase == .stopping else { return }
            self.captureFailed(CaptureProblem(message: "macOS did not confirm that the video was saved within two minutes."))
        }
    }

    private func resetCancelled(discarding url: URL? = nil) {
        clearCapture()
        if let url, FileManager.default.fileExists(atPath: url.path) {
            do { try FileManager.default.removeItem(at: url) }
            catch {
                report(CaptureProblem(message: "Start cancelled. Could not delete the temporary clip: \(url.path)"))
                return
            }
        }
        message = "Start cancelled · ⌥V to record again"
        phase = .idle
        onHUD?(.cancelled)
        notifySettled()
    }

    private func report(_ error: Error) {
        message = "Could not record · open the menu"
        phase = .idle
        onProblem?((error as? CaptureProblem) ?? CaptureProblem(message: "Could not record video: \(ClipProcessor.errorMessage(error))\nCheck screen recording access, available disk space, and the selected source, then try recording again."))
        notifySettled()
    }

    private func captureFailed(_ error: Error) {
        let oldStream = stream
        let url = outputURL
        clearCapture()
        phase = .stopping
        Task {
            if let oldStream { try? await oldStream.stopCapture() }
            if cancelRequested { resetCancelled(discarding: url); return }
            report(CaptureProblem(message: "Recording was interrupted. \((error as? CaptureProblem)?.message ?? ClipProcessor.errorMessage(error))\n\(url.map { "Check the file in Finder: \($0.path). The unfinished video was not copied." } ?? "Try recording again.")"))
        }
    }

    private func finishRecording(_ recordingOutput: SCRecordingOutput) {
        guard output === recordingOutput, !finishing, let url = outputURL else { return }
        finishing = true
        let mic = recordingMicrophone
        // A system-initiated stop can finalize output before the stream delegate arrives.
        let oldStream = stream
        let unexpected = phase != .stopping
        clearCapture()
        message = cancelRequested ? "Cancelling start…" : "Saving video…"
        phase = .stopping
        if unexpected, let oldStream {
            // Stop the orphaned stream without delaying delivery of its finalized MP4.
            pendingStops += 1
            Task {
                try? await oldStream.stopCapture()
                pendingStops -= 1
                notifySettled()
            }
        }
        guard !cancelRequested else { resetCancelled(discarding: url); return }
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber, size.intValue > 0 else {
            report(CaptureProblem(message: "The video was not saved. Check available disk space in \(Self.recordingsFolder.path) and try recording again."))
            return
        }
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            report(CaptureProblem(message: "Could not restrict access to the saved video. Check its permissions in Finder before sharing.\n\(url.path)"))
            return
        }
        let copied = delivery.publish(video: url, microphone: mic)
        let warnings = [streamWarning, unexpected ? "The system stopped recording. The video was saved." : nil,
                        copied ? nil : "Could not update the clipboard. Choose Copy last result in the menu."].compactMap { $0 }
        message = warnings.isEmpty ? "Done · path copied" : "Video ready · warning"
        phase = .idle
        if !warnings.isEmpty { onProblem?(CaptureProblem(message: warnings.joined(separator: "\n\n"), isWarning: copied)) }
        if copied { onHUD?(.copied) }
        notifySettled()
    }
}

extension CaptureController: SCStreamDelegate, SCRecordingOutputDelegate {
    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in
            guard self.output === recordingOutput, self.phase == .starting else { return }
            self.startedAt = Date()
            self.message = "Recording · ⌥V to stop"
            self.phase = .recording
            if self.cancelRequested { self.stop() }
            else { self.onHUD?(.recording(self.startedAt!)) }
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.output === recordingOutput else { return }
            self.captureFailed(error)
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.finishRecording(recordingOutput) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream, self.output != nil else { return }
            self.streamWarning = "Capture stopped: \(ClipProcessor.errorMessage(error))"
            self.message = "Capture interrupted · saving…"
            self.phase = .stopping
            self.onHUD?(.stopping)
            self.watchFinalization(of: stream)
            // RecordingOutput's finish/failure callback decides whether the MP4 is usable.
        }
    }
}
