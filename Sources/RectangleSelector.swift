import AppKit

@MainActor
final class RectangleSelector {
    private var window: SelectionWindow?
    private var continuation: CheckedContinuation<CGRect?, Never>?

    /// Returns a rectangle in screen-local, top-left-origin points for sourceRect.
    func select(on screen: NSScreen) async -> CGRect? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let window = SelectionWindow(contentRect: screen.frame, styleMask: .borderless,
                                         backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isReleasedWhenClosed = false
            let view = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.onFinish = { [weak self] rect in self?.finish(rect) }
            window.contentView = view
            self.window = window
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
        }
    }

    func cancel() { finish(nil) }

    private func finish(_ rectangle: CGRect?) {
        guard let continuation else { return }
        self.continuation = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
        continuation.resume(returning: rectangle)
    }
}

private final class SelectionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private final class SelectionView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var onFinish: ((CGRect?) -> Void)?
    private var origin: CGPoint?
    private var rectangle = CGRect.zero

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.45).setFill()
        bounds.fill()
        if !rectangle.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .clear
            rectangle.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor.systemYellow.setStroke()
            let border = NSBezierPath(rect: rectangle)
            border.lineWidth = 2
            border.stroke()
        }
        let text = "Drag to select an area · Esc or ⌥V to cancel"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 17, weight: .semibold),
            .foregroundColor: NSColor.white,
            .backgroundColor: NSColor.black.withAlphaComponent(0.75)
        ]
        (text as NSString).draw(at: CGPoint(x: 24, y: 28), withAttributes: attributes)
    }

    override func mouseDown(with event: NSEvent) {
        origin = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        let point = convert(event.locationInWindow, from: nil)
        rectangle = CGRect(x: min(origin.x, point.x), y: min(origin.y, point.y),
                           width: abs(point.x - origin.x), height: abs(point.y - origin.y)).intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        guard rectangle.width >= 16, rectangle.height >= 16 else { NSSound.beep(); return }
        onFinish?(rectangle)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish?(nil) } else { super.keyDown(with: event) }
    }
}
