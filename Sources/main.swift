import AppKit
import Darwin

MainActor.assumeIsolated {
    // Restrict newly created files while ScreenCaptureKit writes the recording.
    umask(0o077)
    let application = NSApplication.shared
    let appDelegate = ShowndyAppDelegate()
    application.setActivationPolicy(.accessory)
    application.delegate = appDelegate
    withExtendedLifetime(appDelegate) { application.run() }
}
