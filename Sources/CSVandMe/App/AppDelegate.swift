import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settingsWindow: NSWindow?

    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: Theme.defaults)
        UserDefaults.standard.register(defaults: [
            "fallbackEncoding": "windows1252",
            "statsCharacters": true,
            "statsWords": true,
            "statsSum": true,
            "statsMean": true,
            "statsMedian": true,
            "launchAction": LaunchAction.welcome.rawValue,
        ])
        Theme.reload()
        // One observer for all windows: reload once, then let every grid redraw.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            if Theme.reload() { NotificationCenter.default.post(name: Theme.didChange, object: nil) }
        }
        NSApp.mainMenu = MainMenu.build()
        // Services menu: “Open as Table in CSVandMe”
        NSApp.servicesProvider = NSDocumentController.shared
        NSUpdateDynamicServices()
        DispatchQueue.global(qos: .utility).async { LegacyExports.remove() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLanguage.relaunchIfRequested()
    }

    /// What happens at launch (and on a Dock click without windows) — setting “At launch”.
    enum LaunchAction: String, CaseIterable {
        case welcome, openPanel = "open", newDocument = "new", nothing = "none"

        static var current: LaunchAction {
            UserDefaults.standard.string(forKey: "launchAction").flatMap(LaunchAction.init(rawValue:)) ?? .welcome
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        LaunchAction.current != .nothing
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        switch LaunchAction.current {
        case .welcome:
            WelcomeWindow.show()
        case .openPanel:
            NSDocumentController.shared.openDocument(nil)
        case .newDocument:
            NSDocumentController.shared.newDocument(nil)
        case .nothing:
            return false
        }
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
        let credits = NSMutableAttributedString(
            string: AppVariant.tagline + "\n",
            attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor])
        credits.append(NSAttributedString(
            string: String(localized: "Fast CSV viewer and editor.\nCSV, TSV, XLSX, ODS, XML and JSON.")
                + (AppVariant.hasWikidata ? String(localized: "\nWith Wikidata reconciliation and QuickStatements.") : ""),
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: AppVariant.name,
            .credits: credits,
        ])
    }

    @objc func csvShowHelp(_ sender: Any?) { AppHelpWindow.show() }
    @objc func csvShowWelcome(_ sender: Any?) { WelcomeWindow.show() }
    @MainActor @objc func csvApplyRecipeToFolder(_ sender: Any?) { BatchWindow.show(recipe: nil) }
    @objc func csvShowGRELHelp(_ sender: Any?) { AppHelpWindow.show(.grelBasics) }
}
