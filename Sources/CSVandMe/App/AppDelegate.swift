import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settingsWindow: NSWindow?

    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [
            "gridFontSize": 12.0,
            "fallbackEncoding": "windows1252",
            "statsCharacters": true,
            "statsWords": true,
            "statsSum": true,
            "statsMean": true,
            "statsMedian": true,
        ])
        NSApp.mainMenu = MainMenu.build()
        DispatchQueue.global(qos: .utility).async { ExternalApp.removeOldExports() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ExternalApp.removeOldExports()
    }

    /// Show the open panel instead of an empty document (viewer app).
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        NSDocumentController.shared.openDocument(nil)
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = String(localized: "Settings")
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showAbout(_ sender: Any?) {
        let credits = NSAttributedString(
            string: String(localized: "Fast CSV viewer and editor.\nCSV, TSV, XLSX, ODS, XML and JSON.")
                + (AppVariant.hasWikidata ? String(localized: "\nWith Wikidata reconciliation and QuickStatements.") : ""),
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: AppVariant.name,
            .credits: credits,
        ])
    }

    @objc func csvShowHelp(_ sender: Any?) { AppHelpWindow.show() }
    @objc func csvShowGRELHelp(_ sender: Any?) { AppHelpWindow.show(.grelBasics) }
}
