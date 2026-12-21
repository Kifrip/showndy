import AppKit

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let appDelegate = ShowndyAppDelegate()
    application.setActivationPolicy(.accessory)
    application.delegate = appDelegate
    withExtendedLifetime(appDelegate) { application.run() }
}
