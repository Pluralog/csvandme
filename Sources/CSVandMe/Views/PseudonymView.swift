import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// “Replace with IDs”: choose columns, title of the ID column, optionally continue an existing key
/// file. The controller does the computing and saving.
@MainActor
final class PseudonymModel: ObservableObject {
    struct Column: Identifiable {
        let id: Int // Quellspalte
        let viewCol: Int
        let title: String
        var selected: Bool
    }

    struct Request {
        /// source columns in view order (or the order of the key file)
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
        panel.message = String(localized: "Choose the key file whose IDs should be reused")
        panel.prompt = String(localized: "Reuse")
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            self?.loadExisting(url)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handle) } else { handle(panel.runModal()) }
    }

    private func loadExisting(_ url: URL) {
        message = String(localized: "Loading “\(url.lastPathComponent)”…")
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = Result { try PseudonymKey.read(Converter.load(url).0) }
            DispatchQueue.main.async { [weak self] in self?.adopt(loaded, url: url) }
        }
    }

    private func adopt(_ loaded: Result<PseudonymKey, Error>, url: URL) {
        do {
            let key = try loaded.get()
            // match columns by their titles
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
                message = String(localized: "Columns of the key file are missing in this table: \(missing.joined(separator: ", "))")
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
            // order of the key file
            var picked = Set<Int>()
            let cols = existing.titles.compactMap { t -> Column? in
                guard let c = columns.first(where: { $0.title == t && $0.selected && !picked.contains($0.id) }) else { return nil }
                picked.insert(c.id)
                return c
            }
            guard cols.count == existing.titles.count, cols.count == selectedCount else {
                message = String(localized: "The chosen columns don't match the key file (\(existing.titles.joined(separator: ", "))).")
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
                    Text("Replace with IDs").font(.headline)
                    Text("The chosen columns are replaced by an ID column. Equal value combinations get the same ID. The mapping is saved as a key file and restored with “Resolve IDs…”.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Columns to replace").font(.subheadline.bold())
                        Spacer()
                        Button("None") { for i in model.columns.indices { model.columns[i].selected = false } }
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
                    Text("ID column").font(.subheadline.bold())
                    TextField("Title", text: $model.idTitle)
                        .frame(width: 200)
                        .disabled(model.existing != nil)
                    Text("IDs look like this: \(Pseudonyms.idPrefix)7K3QX9AB")
                        .font(.caption).foregroundStyle(.secondary)

                    Text("Key file").font(.subheadline.bold()).padding(.top, 6)
                    if let url = model.existingURL, let key = model.existing {
                        Text("Continue: “\(url.lastPathComponent)” (\(key.count.formatted()) IDs)")
                            .font(.callout)
                            .lineLimit(2)
                        Button("Create New Key File") { model.clearExisting() }
                            .controlSize(.small)
                    } else {
                        Text("Will be created in the next step.").font(.callout).foregroundStyle(.secondary)
                        Button("Continue Existing…") { model.chooseExisting(window: window) }
                            .controlSize(.small)
                            .help("When passing on the same data repeatedly: the same persons keep their ID")
                    }
                }
                .frame(width: 260, alignment: .leading)
            }

            Label("This is pseudonymization: with the key file the data can be re-identified – it must not be passed on. Also check the other columns (e.g. postal code, date of birth) whether they make persons identifiable.",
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
                Button("Cancel") { model.close() }
                    .keyboardShortcut(.cancelAction)
                Button("Replace and Save Key…") { model.apply() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canApply)
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(WindowReader(window: $window))
    }
}

/// Returns the window of the SwiftUI view (for panels as a sheet).
private struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { window = v.window }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
