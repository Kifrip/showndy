import AppKit

@MainActor
final class RecordingHUD {
    private let panel: HUDPanel
    private let dot = NSView()
    private let title = NSTextField(labelWithString: "")
    private let elapsed = NSTextField(labelWithString: "")
    private let shortcut = NSTextField(labelWithString: "")
    private var model = RecordingHUDModel()
    private var expiry: Task<Void, Never>?
    private var clock: Timer?
    private var displayID: CGDirectDisplayID?

    init() {
        panel = HUDPanel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 54),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        let surface = NSView(frame: panel.contentView!.bounds)
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 18
        surface.layer?.backgroundColor = NSColor(srgbRed: 0.045, green: 0.065, blue: 0.105, alpha: 0.98).cgColor
        surface.layer?.borderWidth = 1
        surface.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        panel.contentView = surface
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 6
        dot.frame = NSRect(x: 18, y: 21, width: 12, height: 12)
        surface.addSubview(dot)
        for field in [title, elapsed, shortcut] {
            field.textColor = .white
            field.maximumNumberOfLines = 1
            field.lineBreakMode = .byTruncatingTail
            surface.addSubview(field)
        }
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        elapsed.alignment = .right
        elapsed.font = .monospacedDigitSystemFont(ofSize: 15, weight: .bold)
        shortcut.font = .systemFont(ofSize: 12, weight: .medium)
        shortcut.textColor = NSColor.white.withAlphaComponent(0.8)
        NotificationCenter.default.addObserver(self, selector: #selector(reposition),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
                                                           name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    func move(to screen: NSScreen) {
        displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        reposition()
    }

    func show(_ state: RecordingHUDState) {
        guard model.receive(state, at: Date()) else { return }
        expiry?.cancel()
        expiry = nil
        clock?.invalidate()
        clock = nil
        guard state.isVisible else { panel.orderOut(nil); return }
        reposition()
        panel.orderFrontRegardless()
        if state.isRecording {
            let tick = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.render() }
            }
            clock = tick
            RunLoop.main.add(tick, forMode: .common)
        }
        if model.deadline != nil {
            let revision = model.revision
            expiry = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 2_500_000_000) } catch { return }
                guard let self, self.model.expire(revision: revision, at: Date()) else { return }
                self.panel.orderOut(nil)
                self.expiry = nil
            }
        }
    }

    private func render() {
        let state = model.state
        title.stringValue = state.title
        elapsed.stringValue = state.elapsed(at: Date())
        shortcut.stringValue = state.isRecording ? "⌥V stop" : (state == .ready ? "⌥V start" : "")
        let color: NSColor
        switch state {
        case .recording, .error: color = NSColor(srgbRed: 1, green: 0.19, blue: 0.25, alpha: 1)
        case .copied: color = .systemGreen
        case .warning, .stopping: color = .systemOrange
        case .cancelled: color = .lightGray
        default: color = .white
        }
        dot.layer?.backgroundColor = color.cgColor
        title.textColor = state == .copied ? .systemGreen : .white
        let width = panel.frame.width
        let trailing: CGFloat = state.isRecording ? 220 : (state == .ready ? 132 : 56)
        title.frame = NSRect(x: 40, y: 17, width: max(0, width - trailing), height: 21)
        elapsed.frame = NSRect(x: width - 168, y: 17, width: 72, height: 21)
        shortcut.frame = NSRect(x: width - 87, y: 19, width: 77, height: 18)
        panel.setAccessibilityLabel("Showndy. \(state.title) \(elapsed.stringValue) \(shortcut.stringValue)")
    }

    @objc private func reposition() {
        guard let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == displayID
        }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.frame
        let top = min(screen.visibleFrame.maxY, frame.maxY - max(screen.safeAreaInsets.top, NSStatusBar.system.thickness))
        let textWidth = (model.state.title as NSString).size(withAttributes: [.font: title.font!]).width
        let preferredWidth = max(334, ceil(textWidth) + (model.state.isRecording ? 220 : (model.state == .ready ? 132 : 56)))
        let width = min(preferredWidth, frame.width - 24)
        panel.setFrame(NSRect(x: frame.midX - width / 2, y: top - 64, width: width, height: 54), display: true)
        render()
    }

    @objc private func spaceChanged() {
        // Reorder only a currently visible panel; an expired message stays expired.
        guard model.isPresented else { return }
        reposition()
        panel.orderFrontRegardless()
    }

    func close() {
        expiry?.cancel()
        clock?.invalidate()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        panel.orderOut(nil)
    }
}

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
