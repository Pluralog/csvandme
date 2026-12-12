import AppKit
import CMCore
import CMWikidata
import SwiftUI

/// Wikidata-Einstellungen (⌘, → Wikidata).
enum WikidataPrefs {
    static let languageKey = "wikidataLanguage"
    static let endpointKey = "wikidataEndpoint"
    static let parallelKey = "wikidataParallel"

    static var language: String {
        let l = UserDefaults.standard.string(forKey: languageKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return l.isEmpty ? systemLanguage : l.lowercased()
    }

    /// Used while the setting is empty: the user's preferred language.
    static var systemLanguage: String { UILanguage.preferredContentLanguage }

    static var endpoint: String {
        let e = UserDefaults.standard.string(forKey: endpointKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return e.isEmpty ? WikidataConfig.defaultReconEndpoint : e
    }

    static var parallel: Int {
        let p = UserDefaults.standard.integer(forKey: parallelKey)
        return p == 0 ? 4 : min(8, max(1, p))
    }

    static var languages: [String] { WikidataConfig.languages(language) }

    static var service: ReconService { ReconciLinkService(endpoint: endpoint, language: language) }

    static var serviceHost: String { URL(string: endpoint)?.host ?? endpoint }

    static func url(for id: String) -> URL? {
        if WDIDs.isPropertyID(id) { return URL(string: "https://www.wikidata.org/wiki/Property:\(id)") }
        return URL(string: "https://www.wikidata.org/wiki/\(id)")
    }

    static func open(_ id: String) {
        if let u = url(for: id) { NSWorkspace.shared.open(u) }
    }
}

extension WDEntityRef {
    var display: String { name == id ? id : "\(name) (\(id))" }
}

// MARK: Search field with suggestions

@MainActor
final class EntitySearchModel: ObservableObject {
    let kind: SuggestKind
    @Published var text = "" { didSet { if text != oldValue { schedule() } } }
    @Published private(set) var results: [WDEntityRef] = []
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    private var task: Task<Void, Never>?

    init(kind: SuggestKind, text: String = "") {
        self.kind = kind
        self.text = text
        if !text.isEmpty { schedule() }
    }

    func clear() {
        task?.cancel()
        text = ""
        results = []
        error = nil
    }

    /// Hides the result list but keeps the typed text (free-text fields: clearing would report "").
    func dismiss() {
        task?.cancel()
        results = []
        error = nil
        loading = false
    }

    private func schedule() {
        task?.cancel()
        let q = text.trimmingCharacters(in: .whitespaces)
        error = nil
        guard !q.isEmpty else { results = []; loading = false; return }
        // Direkt eingegebene ID gleich anbieten
        let upper = q.uppercased()
        let direct: WDEntityRef? = (kind == .property ? WDIDs.isPropertyID(upper) : WDIDs.isItemID(upper))
            ? WDEntityRef(id: upper, name: upper) : nil
        results = direct.map { [$0] } ?? []
        loading = true
        let kind = self.kind
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            do {
                let r = try await WikidataPrefs.service.suggest(kind, prefix: q)
                if Task.isCancelled { return }
                var list = Array(r.prefix(8))
                if let direct, !list.contains(where: { $0.id == direct.id }) { list.insert(direct, at: 0) }
                self?.results = list
                self?.loading = false
            } catch {
                if Task.isCancelled { return }
                self?.error = error.localizedDescription
                self?.loading = false
            }
        }
    }
}

/// Text field with a result list (type, property or item). Only what is typed is searched.
struct EntitySearchField: View {
    @StateObject private var model: EntitySearchModel
    let placeholder: String
    /// Called with every edit of the typed text (for fields that also accept free text).
    var onTextChange: ((String) -> Void)?
    let onPick: (WDEntityRef) -> Void

    init(kind: SuggestKind, placeholder: String, initialText: String = "", onTextChange: ((String) -> Void)? = nil,
         onPick: @escaping (WDEntityRef) -> Void) {
        _model = StateObject(wrappedValue: EntitySearchModel(kind: kind, text: initialText))
        self.placeholder = placeholder
        self.onTextChange = onTextChange
        self.onPick = onPick
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField(placeholder, text: $model.text)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: model.text) { _, t in onTextChange?(t) }
                    .onSubmit {
                        if let first = model.results.first { pick(first) }
                    }
                if model.loading { ProgressView().controlSize(.small) }
            }
            if let e = model.error {
                Text(e).font(.caption).foregroundStyle(.red)
            }
            if !model.results.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.results) { r in
                        Button { pick(r) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(r.name).lineLimit(1)
                                Text(r.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                                if let d = r.description, !d.isEmpty {
                                    Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                            .padding(.vertical, 3)
                            .padding(.horizontal, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: .separatorColor)))
            }
        }
    }

    private func pick(_ r: WDEntityRef) {
        onPick(r)
        if onTextChange == nil { model.clear() } else { model.dismiss() }
    }
}

/// “city (Q515)” as a capsule with link and remove button.
struct EntityChip: View {
    let ref: WDEntityRef
    var onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            if ref.name != ref.id { Text(ref.name).lineLimit(1) }
            Button(ref.id) { WikidataPrefs.open(ref.id) }
                .buttonStyle(.link)
                .font(.caption.monospaced())
            if let onRemove {
                Button(action: onRemove) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
        .help(ref.display)
    }
}

/// Progress + cancel for the background runs.
struct WDProgressRow: View {
    let text: String
    let fraction: Double?
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let fraction {
                ProgressView(value: fraction).frame(maxWidth: .infinity)
            } else {
                ProgressView().controlSize(.small)
                Spacer()
            }
            Text(text).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Button("Cancel", action: cancel)
        }
    }
}

/// Weak reference that can be captured in @Sendable closures.
final class WeakRef<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ v: T) { value = v }
}

/// Thread-safe collector for results from parallel batches.
final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ v: T) { value = v }
    func with<R>(_ f: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return f(&value)
    }
}

/// Statusfarben (Raster, Kopf-Balken, Popover).
enum WDColors {
    static func color(_ s: WDCell.Status) -> NSColor {
        switch s {
        case .matched: .systemGreen
        case .candidates: .systemYellow
        case .none: .systemGray
        case .new: .systemBlue
        case .pending: .systemOrange
        }
    }
}
