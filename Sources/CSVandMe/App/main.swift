import AppKit

// Headless conversion (tests/automation) — environment variables instead of arguments because
// NSApplication interprets arguments as documents/defaults.
ConvertCLI.runIfRequested()

_ = DocumentController()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
