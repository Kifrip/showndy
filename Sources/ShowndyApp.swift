import AppKit

@MainActor
final class ShowndyAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let capture = CaptureController()
    private let hotkey = GlobalHotKey()
    private let hud = RecordingHUD()
    private var lastProblem: CaptureProblem?
    private var problemItem: NSMenuItem!
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var statusLine: NSMenuItem!
    private var audioStatusLine: NSMenuItem!
    private var toggleItem: NSMenuItem!
    private var microphoneItem: NSMenuItem!
    private var copyItem: NSMenuItem!
    private var modeItems: [NSMenuItem] = []
    private var timer: Timer?
    private var pendingQuit = false
    private var hotkeyError: OSStatus = noErr

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.autoenablesItems = false
        menu.delegate = self
        statusLine = item("", symbol: "info.circle", action: nil)
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        audioStatusLine = item("", symbol: "waveform", action: nil)
        audioStatusLine.isEnabled = false
        menu.addItem(audioStatusLine)
        toggleItem = item("Start recording", symbol: "record.circle", action: #selector(toggle))
        menu.addItem(toggleItem)
        menu.addItem(.separator())
        for mode in CaptureMode.allCases {
            let entry = item(mode.title, symbol: mode.symbol, action: #selector(changeMode(_:)))
            entry.tag = mode.rawValue
            menu.addItem(entry)
            modeItems.append(entry)
        }
        microphoneItem = item("Microphone", symbol: "mic.fill", action: #selector(toggleMicrophone))
        menu.addItem(microphoneItem)
        menu.addItem(.separator())
        copyItem = item("Copy last result", symbol: "doc.on.clipboard", action: #selector(copyLatest))
        menu.addItem(copyItem)
        menu.addItem(item("Open recordings folder", symbol: "folder", action: #selector(openFolder)))
        let help = item("Help and permissions…", symbol: "questionmark.circle", action: #selector(showHelp))
        menu.addItem(help)
        problemItem = item("Last warning or error…", symbol: "exclamationmark.triangle", action: #selector(showLastProblem))
        problemItem.isEnabled = false
        menu.addItem(problemItem)
        menu.addItem(.separator())
        let credit = NSMenuItem()
        credit.view = ShowndyBrandFooter(frame: NSRect(x: 0, y: 0, width: 360, height: 132))
        menu.addItem(credit)
        menu.addItem(.separator())
        menu.addItem(item("Quit Showndy", symbol: "power", action: #selector(quit)))
        statusItem.menu = menu
        capture.onChange = { [weak self] in self?.refresh() }
        capture.onHUD = { [weak self] in self?.hud.show($0) }
        capture.onHUDScreen = { [weak self] in self?.hud.move(to: $0) }
        capture.onProblem = { [weak self] problem in self?.showProblem(problem) }
        capture.onAudioProblem = { [weak self] problem in self?.showProblem(problem, showHUD: false) }
        capture.onSettled = { [weak self] in
            guard let self, self.pendingQuit, self.capture.isSettled else { return }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        hotkey.onPress = { [weak self] in
            guard let self, !self.pendingQuit else { return }
            self.capture.toggle()
        }
        hotkeyError = hotkey.register()
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main { hud.move(to: screen) }
        if hotkeyError == noErr { hud.show(.ready) }
        else { showProblem(CaptureProblem(message: "⌥V is unavailable (code \(hotkeyError)). Use the Showndy menu.", isWarning: true)) }
        refresh()
    }

    private func item(_ title: String, symbol: String, action: Selector?) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return entry
    }

    func menuWillOpen(_ menu: NSMenu) { refresh() }

    private func refresh() {
        let idle = capture.phase == .idle
        let recording = capture.phase == .recording
        if recording && timer == nil {
            let tick = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            timer = tick
            RunLoop.main.add(tick, forMode: .common)
        } else if !recording {
            timer?.invalidate()
            timer = nil
        }
        statusLine.title = hotkeyError == noErr ? capture.message : "⌥V unavailable (code \(hotkeyError)) · use the menu"
        if pendingQuit { statusLine.title = "Quitting · saving files…" }
        audioStatusLine.title = capture.pendingAudioCount > 0 ? "Saving M4A in the background: \(capture.pendingAudioCount)" : (capture.microphone ? "Voice in MP4 and a separate M4A" : "MP4 without audio")
        toggleItem.title = recording ? "Stop recording    ⌥V" : (idle ? "Start recording    ⌥V" : "\(capture.message)")
        toggleItem.isEnabled = !pendingQuit && (idle || recording || capture.phase == .preparing || capture.phase == .selecting || capture.phase == .starting)
        toggleItem.image = NSImage(systemSymbolName: recording ? "stop.circle.fill" : "record.circle", accessibilityDescription: toggleItem.title)
        microphoneItem.state = capture.microphone ? .on : .off
        microphoneItem.isEnabled = idle && !pendingQuit
        for entry in modeItems {
            entry.state = entry.tag == capture.mode.rawValue ? .on : .off
            entry.isEnabled = idle && !pendingQuit
        }
        copyItem.isEnabled = capture.latestClipboard != nil
        guard let button = statusItem.button else { return }
        let symbol: String
        switch capture.phase {
        case .recording: symbol = "stop.circle.fill"
        case .stopping: symbol = "hourglass"
        case .preparing, .selecting, .starting: symbol = "record.circle"
        case .idle:
            if capture.message.hasPrefix("Could not") {
                symbol = "exclamationmark.triangle.fill"
            } else if capture.message.contains("warning") {
                symbol = "exclamationmark.circle"
            } else {
                symbol = capture.message.hasPrefix("Done") ? "checkmark.circle" : "record.circle"
            }
        }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Showndy")
        button.contentTintColor = recording ? .systemRed : nil
        button.title = recording ? " \(capture.elapsed)" : (idle ? "" : " …")
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.toolTip = "Showndy · \(capture.message)"
        button.setAccessibilityLabel("Showndy. \(capture.message)\(recording ? ". \(capture.elapsed)" : "")")
    }

    @objc private func toggle() { if !pendingQuit { capture.toggle() } }
    @objc private func toggleMicrophone() { capture.microphone.toggle(); refresh() }
    @objc private func changeMode(_ sender: NSMenuItem) {
        if let mode = CaptureMode(rawValue: sender.tag) { capture.mode = mode; refresh() }
    }

    @objc private func copyLatest() {
        guard let text = capture.latestClipboard else { return }
        NSPasteboard.general.clearContents()
        if !NSPasteboard.general.setString(text, forType: .string) {
            showProblem(CaptureProblem(message: "Could not copy the result. Try again or open the recordings folder."))
        } else if !capture.isBusy { hud.show(.copied) }
    }

    @objc private func openFolder() {
        do {
            try CaptureController.ensureFolder()
            if !NSWorkspace.shared.open(CaptureController.recordingsFolder) {
                throw CaptureProblem(message: "Could not open Finder. Recordings folder: \(CaptureController.recordingsFolder.path)")
            }
        } catch { showProblem((error as? CaptureProblem) ?? CaptureProblem(message: ClipProcessor.errorMessage(error))) }
    }

    @objc private func showHelp() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        alert.messageText = "Showndy \(version)"
        alert.informativeText = """
        Show it. Say it. Share it.

        Press ⌥V to start. Wait for the red timer, then speak and show the problem. Press ⌥V again to stop. When the green confirmation appears, press ⌘V in your chat to paste the MP4 path.

        Choose a display, the front window or an area in the menu. Press Esc to cancel area selection. With the microphone on, your voice is saved in both the video and a separate M4A. System audio is excluded.

        Files stay in ~/Movies/Showndy. Attach the MP4 if your chat cannot access local files. Showndy never uploads or transcribes your recordings.

        \(hotkeyError == noErr ? "Option + V works on any keyboard layout." : "Shortcut unavailable (code \(hotkeyError)). Use the menu or close the other app using ⌥V and restart Showndy.")
        """
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Screen Recording Settings")
        alert.addButton(withTitle: "Microphone Settings")
        switch alert.runModal() {
        case .alertSecondButtonReturn: openPrivacy("Privacy_ScreenCapture")
        case .alertThirdButtonReturn: openPrivacy("Privacy_Microphone")
        default: break
        }
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func showProblem(_ problem: CaptureProblem, showHUD: Bool = true) {
        lastProblem = problem
        problemItem.isEnabled = true
        problemItem.title = "Warning or error · details…"
        statusLine.toolTip = problem.message
        guard showHUD, !pendingQuit, !capture.isBusy else { return }
        hud.show(problem.isWarning ? .warning : .error)
    }

    @objc private func showLastProblem() {
        guard let problem = lastProblem else { return }
        // Detailed alerts and Settings are opened only by an explicit menu action.
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Showndy"
        alert.informativeText = problem.message
        alert.alertStyle = .warning
        if problem.settings != nil { alert.addButton(withTitle: "Open Settings") }
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn, let settings = problem.settings { openPrivacy(settings) }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !capture.isSettled else { return .terminateNow }
        guard !pendingQuit else { return .terminateCancel }
        if capture.isBusy {
            let alert = NSAlert()
            alert.messageText = "Quit Showndy after saving?"
            alert.informativeText = "Recording will stop. Showndy will wait for the video and all separate audio files to finish saving before quitting."
            alert.addButton(withTitle: "Save and quit")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        // Completion may occur while the modal alert was open. Audio-only waits are silent.
        guard !capture.isSettled else { return .terminateNow }
        pendingQuit = true
        refresh()
        DispatchQueue.main.async { [weak self] in self?.capture.requestFinish() }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { timer?.invalidate(); hud.close() }
}
