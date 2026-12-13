import AppKit
import CMCore

/// UI language of the app (Settings → General → Language). Default: the system's language order.
/// A choice is stored as `AppleLanguages` in the app's own defaults domain — the same key that
/// System Settings → Language & Region → Applications writes — so AppKit, SwiftUI, the String
/// Catalog and `UILanguage` all follow it. It takes effect at the next launch.
enum AppLanguage {
    static let key = "AppleLanguages"
    /// Localizations the app ships (`CFBundleLocalizations`).
    static let available = UILanguage.Language.allCases.map(\.rawValue)

    /// "" = follow the system, otherwise a code from `available`.
    static var choice: String {
        get {
            let domain = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
            guard let first = (domain[key] as? [String])?.first else { return "" }
            return available.first { first.hasPrefix($0) } ?? ""
        }
        set {
            if newValue.isEmpty {
                UserDefaults.standard.removeObject(forKey: key)
            } else {
                UserDefaults.standard.set([newValue], forKey: key)
            }
        }
    }

    /// Language the running app was launched in.
    static let launched = UILanguage.code

    /// Language a choice resolves to (for "" the one the system would pick).
    static func resolved(_ choice: String) -> String {
        if !choice.isEmpty { return choice }
        return Bundle.preferredLocalizations(from: available, forPreferences: systemLanguages).first ?? "en"
    }

    /// The system's language order. Not `Locale.preferredLanguages`: in this process that already
    /// starts with the app's own choice.
    private static var systemLanguages: [String] {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? [String]
            ?? Locale.preferredLanguages
    }

    /// Name of a language in that language (“English”, “Deutsch”) — how language pickers list them.
    static func autonym(_ code: String) -> String {
        Locale(identifier: code).localizedString(forLanguageCode: code)?.capitalized(with: Locale(identifier: code)) ?? code
    }

    // MARK: Restart

    private static var relaunchOnQuit = false

    /// Quits (documents get the usual save prompts) and starts the app again once this process has
    /// exited. `terminate` returns when NSDocument asks asynchronously; if the user cancels there,
    /// the flag stays — the next quit then restarts, which still applies the chosen language.
    static func restart() {
        relaunchOnQuit = true
        NSApp.terminate(nil)
    }

    /// From `applicationWillTerminate`.
    static func relaunchIfRequested() {
        guard relaunchOnQuit else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Wait until this process is gone, otherwise LaunchServices just activates it again.
        p.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.1; done; /usr/bin/open \"$0\"",
                       Bundle.main.bundlePath]
        try? p.run()
    }
}
