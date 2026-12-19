import AppKit

// Entry point for KeyKey.app InputMethodKit server process
autoreleasepool {
    let app = NSApplication.shared
    let delegate = KeyKeyAppDelegate()
    app.delegate = delegate
    app.run()
}
