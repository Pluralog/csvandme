import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// „Durch IDs ersetzen“: Spalten wählen, Titel der ID-Spalte, optional eine
/// bestehende Schlüsseldatei fortführen. Rechnen und Sichern macht der Controller.
@MainActor
final class PseudonymModel: ObservableObject {
    struct Column: Identifiable {
        let id: Int // Quellspalte
        let viewCol: Int
        let title: String
        var selected: Bool
    }

    struct Request {
        /// Quellspalten in Ansichtsreihenfolge (bzw. Reihenfolge der Schlüsseldatei)
        let columns: [Int]
        let titles: [String]
        let idTitle: String
        let existing: PseudonymKey?
        let existingURL: URL?
    }

    @Published var columns: [Column]
    @Published var idTitle = "ID"
    @Published private(set) var existing: PseudonymKey?
    @Published private(set) var existingURL: URL?
    @Published private(set) var message: String?

    var onApply: ((Request) -> Void)?
    var onClose: (() -> Void)?

    init(columns: [Column]) {
        self.columns = columns
    }

    var selectedCount: Int { columns.filter(\.selected).count }

    var canApply: Bool {
        selectedCount > 0 && selectedCount < columns.count && !idTitle.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func chooseExisting(window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.commaSeparatedText, .tabSeparatedText, .plainText]
        panel.message = "Schlüsseldatei wählen, deren IDs weiterverwendet werden"
        panel.prompt = "Fortführen"
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            self?.loadExisting(url)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handle) } else { handle(panel.runModal()) }
    }

    private func loadExisting(_ url: URL) {
        message = "Lade „\(url.lastPathComponent)“ …"
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = Result { try PseudonymKey.read(Converter.load(url).0) }
            DispatchQueue.main.async { [weak self] in self?.adopt(loaded, url: url) }
        }
    }

    private func adopt(_ loaded: Result<PseudonymKey, Error>, url: URL) {
        do {
            let key = try loaded.get()
            // Spalten über ihre Titel zuordnen
            var missing: [String] = []
            var picked = Set<Int>()
            for t in key.titles {
                if let i = columns.firstIndex(where: { $0.title == t && !picked.contains($0.id) }) {
                    picked.insert(columns[i].id)
                } else {
                    missing.append(t)
                }
            }
            guard missing.isEmpty else {
                message = "Spalten der Schlüsseldatei fehlen in dieser Tabelle: \(missing.joined(separator: ", "))"
                return
            }
            for i in columns.indices { columns[i].selected = picked.contains(columns[i].id) }
            existing = key
            existingURL = url
            idTitle = key.idTitle
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    func clearExisting() {
        existing = nil
        existingURL = nil
    }

    func apply() {
        let req: Request
        if let existing {
            // Reihenfolge der Schlüsseldatei
            var picked = Set<Int>()
            let cols = existing.titles.compactMap { t -> Column? in
                guard let c = columns.first(where: { $0.title == t && $0.selected && !picked.contains($0.id) }) else { return nil }
                picked.insert(c.id)
                return c
            }
            guard cols.count == existing.titles.count, cols.count == selectedCount else {
                message = "Die gewählten Spalten passen nicht zur Schlüsseldatei (\(existing.titles.joined(separator: ", ")))."
                return
            }
            req = Request(columns: cols.map(\.id), titles: existing.titles, idTitle: idTitle.trimmingCharacters(in: .whitespaces),
                          existing: existing, existingURL: existingURL)
        } else {
            let cols = columns.filter(\.selected)
            req = Request(columns: cols.map(\.id), titles: cols.map(\.title), idTitle: idTitle.trimmingCharacters(in: .whitespaces),
                          existing: nil, existingURL: nil)
        }
        onApply?(req)
    }

    func close() { onClose?() }
}

struct PseudonymView: View {
    @ObservedObject var model: PseudonymModel
    @State private var window: NSWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "person.badge.key")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Durch IDs ersetzen").font(.headline)
                    Text("Die gewählten Spalten werden durch eine ID-Spalte ersetzt. Gleiche Wertekombinationen bekommen dieselbe ID. Die Zuordnung wird als Schlüsseldatei gesichert und mit „IDs auflösen …“ wieder eingesetzt.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Zu ersetzende Spalten").font(.subheadline.bold())
                        Spacer()
                        Button("Keine") { for i in model.columns.indices { model.columns[i].selected = false } }
                            .disabled(model.existing != nil)
                    }
                    .controlSize(.small)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach($model.columns) { $c in
                                Toggle(c.title, isOn: $c.selected)
                                    .toggleStyle(.checkbox)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }
                    .frame(height: 200)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                    .disabled(model.existing != nil)
                }
                .frame(width: 240)

                VStack(alignment: .leading, spacing: 8) {
                    Text("ID-Spalte").font(.subheadline.bold())
                    TextField("Titel", text: $model.idTitle)
                        .frame(width: 200)
                        .disabled(model.existing != nil)
                    Text("IDs sehen so aus: \(Pseudonyms.idPrefix)7K3QX9AB")
                        .font(.caption).foregroundStyle(.secondary)

                    Text("Schlüsseldatei").font(.subheadline.bold()).padding(.top, 6)
                    if let url = model.existingURL, let key = model.existing {
                        Text("Fortführen: „\(url.lastPathComponent)“ (\(key.count.formatted()) IDs)")
                            .font(.callout)
                            .lineLimit(2)
                        Button("Neue Schlüsseldatei anlegen") { model.clearExisting() }
                            .controlSize(.small)
                    } else {
                        Text("Wird im nächsten Schritt neu angelegt.").font(.callout).foregroundStyle(.secondary)
                        Button("Bestehende fortführen …") { model.chooseExisting(window: window) }
                            .controlSize(.small)
                            .help("Bei wiederholter Weitergabe derselben Daten: gleiche Personen behalten ihre ID")
                    }
                }
                .frame(width: 260, alignment: .leading)
            }

            Label("Das ist eine Pseudonymisierung: Mit der Schlüsseldatei lassen sich die Daten wieder zuordnen – sie darf nicht mitgegeben werden. Prüfe auch die übrigen Spalten (z. B. PLZ, Geburtsdatum), ob sie Personen erkennbar machen.",
                  systemImage: "exclamationmark.shield")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let m = model.message {
                Text(m).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Abbrechen") { model.close() }
                    .keyboardShortcut(.cancelAction)
                Button("Ersetzen und Schlüssel sichern …") { model.apply() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canApply)
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(WindowReader(window: $window))
    }
}

/// Liefert das Fenster der SwiftUI-Ansicht (für Panels als Sheet).
private struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { window = v.window }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
