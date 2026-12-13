import CMCore
import SwiftUI

/// Result of split/merge: new columns right of `afterViewCol` with values per source row;
/// optionally source columns are removed.
struct ColumnBuild {
    let afterViewCol: Int
    let titles: [String]
    /// [source row] → values per new column
    let rows: [Int32]
    let values: [[String]]
    let removeSourceColumns: [Int]
    let actionName: String
    /// Repeatable form (recipes); nil = not repeatable.
    var step: Step? = nil
}

// MARK: Teilen

@MainActor
final class SplitModel: ObservableObject {
    enum Sep: String, CaseIterable, Identifiable {
        case comma, semicolon, space, tab, pipe, custom, regex
        var id: String { rawValue }
        var title: String {
            switch self {
            case .comma: String(localized: "Comma")
            case .semicolon: String(localized: "Semicolon")
            case .space: String(localized: "Space")
            case .tab: String(localized: "Tab")
            case .pipe: String(localized: "Vertical bar |")
            case .custom: String(localized: "Custom text")
            case .regex: String(localized: "Regular expression")
            }
        }
    }

    let title: String
    let viewCol: Int
    let sourceCol: Int
    let snapshot: TableSnapshot
    let rows: [Int32]

    @Published var sep = Sep.comma { didSet { refresh() } }
    @Published var custom = "" { didSet { refresh() } }
    @Published var limitParts = false { didSet { refresh() } }
    @Published var maxParts = 2 { didSet { refresh() } }
    @Published var trim = true { didSet { refresh() } }
    @Published var removeOriginal = false
    @Published var prefix: String
    @Published private(set) var preview: [(String, [String])] = []
    @Published private(set) var partCount = 0
    @Published private(set) var error: String?
    @Published private(set) var computing = false

    var onApply: ((ColumnBuild) -> Void)?
    var onClose: (() -> Void)?
    private var token: CancelToken?
    private var computed: [[String]]?

    static let maxColumns = 50

    init(title: String, viewCol: Int, sourceCol: Int, snapshot: TableSnapshot, rows: [Int32]) {
        self.title = title
        self.viewCol = viewCol
        self.sourceCol = sourceCol
        self.snapshot = snapshot
        self.rows = rows
        prefix = title
        // guess the separator from the data
        let sample = rows.prefix(200).map { snapshot.value(Int($0), sourceCol) }.joined(separator: "\n")
        if sample.contains(";") { sep = .semicolon } else if sample.contains(",") { sep = .comma }
        else if sample.contains("|") { sep = .pipe } else if sample.contains("\t") { sep = .tab } else { sep = .space }
        refresh()
    }

    private func splitter() throws -> ColumnSplitter {
        let s: SplitSeparator = switch sep {
        case .comma: .text(",")
        case .semicolon: .text(";")
        case .space: .whitespace
        case .tab: .text("\t")
        case .pipe: .text("|")
        case .custom: .text(custom)
        case .regex: .regex(custom)
        }
        return try ColumnSplitter(s, maxParts: limitParts ? maxParts : nil, trim: trim)
    }

    func refresh() {
        token?.cancel()
        computed = nil
        error = nil
        guard (sep != .custom && sep != .regex) || !custom.isEmpty, let sp = try? splitter() else {
            if sep == .regex, !custom.isEmpty { error = String(localized: "Invalid regular expression") }
            preview = []
            partCount = 0
            return
        }
        let snap = snapshot, col = sourceCol
        preview = rows.prefix(8).map { r in
            let v = snap.value(Int(r), col)
            return (v, sp.split(v))
        }
        let token = CancelToken()
        self.token = token
        computing = true
        let rows = self.rows
        DispatchQueue.global(qos: .userInitiated).async {
            var out: [[String]] = []
            out.reserveCapacity(rows.count)
            for (i, r) in rows.enumerated() {
                if i & 0xFFF == 0 && token.isCancelled { return }
                out.append(sp.split(snap.value(Int(r), col)))
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token === token else { return }
                self.computing = false
                self.computed = out
                self.partCount = out.map(\.count).max() ?? 0
            }
        }
    }

    var canApply: Bool { computed != nil && partCount > 1 && partCount <= Self.maxColumns }

    func apply() {
        guard let computed, canApply else { return }
        let n = partCount
        let base = prefix.trimmingCharacters(in: .whitespaces).isEmpty ? title : prefix.trimmingCharacters(in: .whitespaces)
        let values = computed.map { p in (0..<n).map { $0 < p.count ? p[$0] : "" } }
        let mode: Step.Split.Mode, sepText: String
        switch sep {
        case .comma: (mode, sepText) = (.text, ",")
        case .semicolon: (mode, sepText) = (.text, ";")
        case .space: (mode, sepText) = (.whitespace, "")
        case .tab: (mode, sepText) = (.text, "\t")
        case .pipe: (mode, sepText) = (.text, "|")
        case .custom: (mode, sepText) = (.text, custom)
        case .regex: (mode, sepText) = (.regex, custom)
        }
        let step = Step.split(.init(column: title, mode: mode, separator: sepText, maxParts: limitParts ? maxParts : nil,
                                    trim: trim, prefix: base == title ? nil : base, removeOriginal: removeOriginal))
        onApply?(ColumnBuild(afterViewCol: viewCol, titles: (1...n).map { "\(base) \($0)" }, rows: rows, values: values,
                             removeSourceColumns: removeOriginal ? [sourceCol] : [], actionName: String(localized: "Split Column"),
                             step: step))
        onClose?()
    }
}

struct SplitColumnView: View {
    @ObservedObject var model: SplitModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("rectangle.split.3x1", String(localized: "Split Column"), String(localized: "Column “\(model.title)” · all \(model.rows.count.formatted()) rows"))
            Form {
                Picker("Split at:", selection: $model.sep) {
                    ForEach(SplitModel.Sep.allCases) { Text($0.title).tag($0) }
                }
                if model.sep == .custom || model.sep == .regex {
                    TextField(model.sep == .regex ? "e.g. \\s*[,;]\\s*" : "Separator text", text: $model.custom)
                        .font(.system(.body, design: .monospaced))
                }
                HStack {
                    Toggle("At most", isOn: $model.limitParts)
                    Stepper(value: $model.maxParts, in: 2...20) { Text("\(model.maxParts) parts") }
                        .disabled(!model.limitParts)
                    Text("(rest stays in the last one)").foregroundStyle(.secondary).font(.caption)
                }
                Toggle("Trim spaces around the parts", isOn: $model.trim)
                TextField("Titles of the new columns:", text: $model.prefix)
                Toggle("Remove original column afterwards", isOn: $model.removeOriginal)
            }
            if let e = model.error { Label(e, systemImage: "xmark.octagon").foregroundStyle(.red) }
            if !model.preview.isEmpty {
                let n = min(max(model.preview.map(\.1.count).max() ?? 0, 1), 6)
                ScrollView(.horizontal) {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        GridRow {
                            Text("Before").font(.caption.bold()).foregroundStyle(.secondary)
                            ForEach(0..<n, id: \.self) { i in
                                Text("\(model.prefix) \(i + 1)").font(.caption.bold()).foregroundStyle(.secondary)
                            }
                        }
                        Divider()
                        ForEach(Array(model.preview.enumerated()), id: \.offset) { _, row in
                            GridRow {
                                previewCell(row.0).foregroundStyle(.secondary)
                                ForEach(0..<n, id: \.self) { i in previewCell(i < row.1.count ? row.1[i] : "") }
                            }
                        }
                    }
                    .padding(10)
                }
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
            }
            HStack(spacing: 6) {
                if model.computing { ProgressView().controlSize(.small) }
                if model.partCount > SplitModel.maxColumns {
                    Text("\(model.partCount) parts — at most \(SplitModel.maxColumns) possible. Use “At most … parts”.")
                        .foregroundStyle(.red).font(.caption)
                } else if model.partCount > 0 {
                    Text("Results in \(model.partCount) new columns.").font(.caption).foregroundStyle(.secondary)
                }
            }
            footer(apply: String(localized: "Split"), canApply: model.canApply, apply: model.apply, close: { model.onClose?() })
        }
        .padding(18)
        .frame(width: 600)
    }
}

// MARK: Merge

@MainActor
final class MergeModel: ObservableObject {
    struct Column: Identifiable {
        let id: Int // Quellspalte
        let viewCol: Int
        let title: String
        var selected: Bool
    }

    let snapshot: TableSnapshot
    let rows: [Int32]
    @Published var columns: [Column] { didSet { refresh() } }
    @Published var separator = " " { didSet { refresh() } }
    @Published var skipEmpty = true { didSet { refresh() } }
    @Published var removeOriginals = false
    @Published var title = ""
    @Published private(set) var preview: [String] = []

    var onApply: ((ColumnBuild) -> Void)?
    var onClose: (() -> Void)?

    init(columns: [Column], snapshot: TableSnapshot, rows: [Int32]) {
        self.columns = columns
        self.snapshot = snapshot
        self.rows = rows
        title = columns.filter(\.selected).map(\.title).joined(separator: " + ")
        refresh()
    }

    var chosen: [Column] { columns.filter(\.selected) }
    var canApply: Bool { chosen.count >= 2 }

    func move(_ c: Column, by d: Int) {
        guard let i = columns.firstIndex(where: { $0.id == c.id }), columns.indices.contains(i + d) else { return }
        columns.swapAt(i, i + d)
    }

    private func refresh() {
        let cols = chosen.map(\.id), snap = snapshot
        preview = rows.prefix(8).map { r in
            ColumnMerge.join(cols.map { snap.value(Int(r), $0) }, separator: separator, skipEmpty: skipEmpty)
        }
    }

    func apply() {
        guard canApply else { return }
        let cols = chosen.map(\.id), snap = snapshot, sep = separator, skip = skipEmpty
        let values = rows.map { r in [ColumnMerge.join(cols.map { snap.value(Int(r), $0) }, separator: sep, skipEmpty: skip)] }
        let t = title.trimmingCharacters(in: .whitespaces)
        let finalTitle = t.isEmpty ? String(localized: "Merged") : t
        onApply?(ColumnBuild(afterViewCol: chosen.map(\.viewCol).max() ?? 0, titles: [finalTitle],
                             rows: rows, values: values, removeSourceColumns: removeOriginals ? cols : [],
                             actionName: String(localized: "Merge Columns"),
                             step: .merge(.init(columns: chosen.map(\.title), separator: sep, skipEmpty: skip,
                                                title: finalTitle, removeOriginals: removeOriginals))))
        onClose?()
    }
}

struct MergeColumnsView: View {
    @ObservedObject var model: MergeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("rectangle.compress.vertical", String(localized: "Merge Columns"),
                   String(localized: "Values of several columns into one new column · all \(model.rows.count.formatted()) rows"))
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Columns (order with ↑ ↓)").font(.subheadline.bold())
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach($model.columns) { $c in
                                HStack {
                                    Toggle(c.title, isOn: $c.selected).toggleStyle(.checkbox).lineLimit(1)
                                    Spacer()
                                    if c.selected {
                                        Button { model.move(c, by: -1) } label: { Image(systemName: "chevron.up") }
                                        Button { model.move(c, by: 1) } label: { Image(systemName: "chevron.down") }
                                    }
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        .padding(6)
                    }
                    .frame(height: 200)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                }
                .frame(width: 260)
                Form {
                    TextField("Separator:", text: $model.separator)
                    Text(model.separator == " " ? "One space" : model.separator.isEmpty ? "No separator"
                         : "“\(model.separator)”")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Omit empty values", isOn: $model.skipEmpty)
                        .help("No double separators when a column is empty")
                    TextField("Title:", text: $model.title)
                    Toggle("Remove original columns", isOn: $model.removeOriginals)
                }
            }
            if !model.preview.isEmpty, model.canApply {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Preview").font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(Array(model.preview.enumerated()), id: \.offset) { _, v in previewCell(v) }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
            } else {
                Text("Choose at least two columns.").foregroundStyle(.secondary)
            }
            footer(apply: String(localized: "Merge"), canApply: model.canApply, apply: model.apply, close: { model.onClose?() })
        }
        .padding(18)
        .frame(width: 640)
    }
}

// MARK: Gemeinsame Bausteine

func header(_ icon: String, _ title: String, _ subtitle: String) -> some View {
    HStack(spacing: 8) {
        Image(systemName: icon).font(.title2).foregroundStyle(.tint)
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

func footer(apply title: String, canApply: Bool, apply: @escaping () -> Void, close: @escaping () -> Void) -> some View {
    HStack {
        Spacer()
        Button("Cancel", action: close).keyboardShortcut(.cancelAction)
        Button(title, action: apply).keyboardShortcut(.defaultAction).disabled(!canApply)
    }
}

func previewCell(_ s: String) -> some View {
    Text(s.isEmpty ? "–" : s)
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(minWidth: 60, maxWidth: 260, alignment: .leading)
        .font(.system(.body, design: .monospaced))
}
