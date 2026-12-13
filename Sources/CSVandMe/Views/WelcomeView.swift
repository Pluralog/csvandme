import AppKit
import CMCore
import SwiftUI

/// Welcome window (setting “At launch”, Window → Welcome to …): the usual ways to start, recent
/// files and a sample table. One window for the whole app; it closes when a document opens from it.
enum WelcomeWindow {
    private static var controller: NSWindowController?

    static func show() {
        if let c = controller, let w = c.window {
            w.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: WelcomeView(close: close))
        let w = NSWindow(contentViewController: host)
        w.title = String(localized: "Welcome to \(AppVariant.name)")
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.center()
        let c = NSWindowController(window: w)
        controller = c
        c.showWindow(nil)
    }

    static func close() {
        controller?.close()
        controller = nil
    }

    /// The bundled sample table in the UI language (English and German differ in separator and
    /// number format, so each shows the detection of its own conventions).
    static var sampleURL: URL? {
        Bundle.main.url(forResource: UILanguage.isGerman ? "Sample-de" : "Sample-en", withExtension: "csv")
    }

    static func openSample() {
        guard let url = sampleURL,
              let dc = NSDocumentController.shared as? DocumentController else { return }
        // untitled and unedited: the bundle file itself is never written
        dc.openNewTable(textFile: url, name: String(localized: "Sample"), edited: false)
    }
}

struct WelcomeView: View {
    let close: () -> Void
    @AppStorage("launchAction") private var launchAction = AppDelegate.LaunchAction.welcome.rawValue
    @State private var recent: [URL] = NSDocumentController.shared.recentDocumentURLs

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        HStack(spacing: 0) {
            start
                .frame(width: 330)
                .padding(28)
            Divider()
            recentList
                .frame(width: 290)
        }
        .frame(height: 440)
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppVariant.name).font(.title.weight(.semibold))
                    Text(AppVariant.tagline).font(.callout).foregroundStyle(.secondary)
                    if !version.isEmpty {
                        Text("Version \(version)").font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.bottom, 16)

            Text(AppVariant.hasWikidata
                ? String(localized: "Opens even very large tables in seconds. Sort, filter, clean up and check them — every step can be undone.")
                : String(localized: "Opens even very large tables in seconds. Sort, filter, clean up and check them — every step can be undone, and nothing leaves your Mac."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 18)

            VStack(alignment: .leading, spacing: 6) {
                action("Open…", "folder", "⌘O") {
                    close()
                    NSDocumentController.shared.openDocument(nil)
                }
                action("New Table", "plus.square", "⌘N") {
                    close()
                    NSDocumentController.shared.newDocument(nil)
                }
                action("New from Clipboard", "doc.on.clipboard", "⌥⌘N") {
                    if DocumentController.clipboardTable() == nil {
                        NSSound.beep()
                        return
                    }
                    close()
                    (NSDocumentController.shared as? DocumentController)?.csvNewFromClipboard(nil)
                }
                if WelcomeWindow.sampleURL != nil {
                    action("Open Sample Table", "tablecells", nil) {
                        close()
                        WelcomeWindow.openSample()
                    }
                }
                action("Help", "questionmark.circle", "⌘?") {
                    AppHelpWindow.show()
                }
            }

            Spacer(minLength: 12)
            Toggle("Show this window at launch", isOn: Binding(
                get: { launchAction == AppDelegate.LaunchAction.welcome.rawValue },
                set: { launchAction = ($0 ? AppDelegate.LaunchAction.welcome : .openPanel).rawValue }))
                .toggleStyle(.checkbox)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, _ shortcut: String?,
                        _ run: @escaping () -> Void) -> some View {
        WelcomeRow(action: run) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.accentSwiftUI)
                    .frame(width: 22)
                Text(title)
                Spacer()
                if let shortcut {
                    Text(verbatim: shortcut).font(.callout).foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title))
    }

    private var recentList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent Files")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 28)
                .padding(.bottom, 8)
            if recent.isEmpty {
                Spacer()
                Text("Files you open appear here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(recent, id: \.self) { url in
                            WelcomeRow(action: {
                                close()
                                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                                    if let error { NSApp.presentError(error) }
                                }
                            }) {
                                HStack(spacing: 10) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                        .resizable()
                                        .frame(width: 28, height: 28)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                        Text(url.deletingLastPathComponent().path(percentEncoded: false)
                                            .replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.head)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 5)
                                .padding(.horizontal, 8)
                                .contentShape(Rectangle())
                            }
                            .accessibilityLabel(Text(verbatim: url.lastPathComponent))
                            .help(url.path(percentEncoded: false))
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
            }
        }
        .background(.background.secondary)
    }
}

/// Plain row button with a hover background. A `.plain` button with the hover state in this view —
/// a custom `ButtonStyle` wrapping the label in another view lost the button's accessibility label.
private struct WelcomeRow<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(hovering ? 0.06 : 0)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
