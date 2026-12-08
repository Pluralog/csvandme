import AppKit

// Headless-Konvertierung (Tests/Automatisierung) — Umgebungsvariablen statt
// Argumenten, weil NSApplication Argumente als Dokumente/Defaults deutet.
ConvertCLI.runIfRequested()

_ = DocumentController()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
