import AppKit
import CMCore
import SwiftUI

/// View → Conditional Formatting and the header menu “Column Color” (Phase 6). Rules are view-only:
/// they live in the document while it is open (shared by both panes of a split window), are neither
/// saved nor undoable.
extension CSVDocument {
    func formatRulesChanged() {
        // only a different column/condition/case of a counting rule needs a new pass
        let signature = formatRules.filter { $0.enabled && $0.condition.needsStats }
            .map { "\($0.id)|\($0.column ?? -1)|\($0.condition.rawValue)|\($0.caseSensitive)" }.joined(separator: ";")
        rebuildFormatter()
        if signature != formatStatsSignature {
            formatStatsSignature = signature
            scheduleFormatStats(delay: 0.2)
        }
    }

    func rebuildFormatter() {
        guard model != nil else { return }
        let active = formatRules.contains(where: \.enabled)
        formatEvaluator = active ? FormatEvaluator(rules: formatRules, numbers: NumberParser(dialect: model.dialect), stats: formatStats) : nil
        for g in grids {
            g.formatter = formatEvaluator
            g.redrawVisibleCells()
        }
    }

    /// Color scales and duplicates need a pass over the column — in the background, debounced, again
    /// after every data change.
    func scheduleFormatStats(delay: Double = 0.4) {
        formatStatsWork?.cancel()
        formatStatsToken?.cancel()
        let rules = formatRules.filter { $0.enabled && $0.condition.needsStats }
        guard !rules.isEmpty, model != nil else { return }
        let input = model.pipelineInput()
        let token = CancelToken()
        formatStatsToken = token
        let work = DispatchWorkItem { [weak self] in
            DispatchQueue.global(qos: .userInitiated).async {
                let stats = FormatRuleStats.compute(rules, input: input, cancel: token)
                DispatchQueue.main.async {
                    guard let self, !token.isCancelled else { return }
                    self.formatStats = stats
                    self.rebuildFormatter()
                }
            }
        }
        formatStatsWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

extension GridViewController {
    /// Redraw the visible cells and the frozen columns (formatting, bookmarks).
    func redrawVisibleCells() {
        ruler.needsDisplay = true
        let rows = table.rows(in: table.visibleRect)
        guard rows.length > 0, table.numberOfColumns > 0 else { return }
        table.reloadData(forRowIndexes: IndexSet(integersIn: rows.location..<(rows.location + rows.length)),
                         columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
    }

    @objc func csvConditionalFormatting(_ sender: Any?) {
        endEditing(commit: true)
        let columns = model.columns.enumerated().map { (vc, sc) in (column: sc, title: model.header(vc)) }
        let preset = (sender as? NSMenuItem)?.representedObject as? Int ?? cursorSourceColumn
        let vm = FormatRulesModel(rules: document.formatRules, columns: columns, preset: preset)
        let host = NSHostingController(rootView: FormatRulesView(model: vm))
        vm.onChange = { [weak self] rules in self?.document.formatRules = rules }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    /// Header menu → Column Color → a color (or “No Color”): one `.always` rule per column.
    @objc func csvSetColumnColor(_ sender: NSMenuItem) {
        guard let (sc, color) = sender.representedObject as? (Int, String?) else { return }
        var rules = document.formatRules.filter { !($0.condition == .always && $0.column == sc && !$0.wholeRow) }
        if let color { rules.append(FormatRule(column: sc, condition: .always, color: color)) }
        document.formatRules = rules
    }

    static let columnColors: [(name: String, hex: String)] = [
        (String(localized: "Red"), "#F28B82"), (String(localized: "Orange"), "#F9AB4A"),
        (String(localized: "Yellow"), "#F2D649"), (String(localized: "Green"), "#81C995"),
        (String(localized: "Blue"), "#8AB4F8"), (String(localized: "Purple"), "#C58AF9"),
        (String(localized: "Gray"), "#BDC1C6"),
    ]

    func columnColorMenuItem(sourceColumn sc: Int) -> NSMenuItem {
        let current = document.formatRules.first { $0.condition == .always && $0.column == sc && !$0.wholeRow }?.color
        let m = NSMenu()
        for c in Self.columnColors {
            let i = NSMenuItem(title: c.name, action: #selector(csvSetColumnColor(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = (sc, c.hex) as (Int, String?)
            i.image = Self.swatch(NSColor(hexString: c.hex) ?? .gray)
            i.state = current == c.hex ? .on : .off
            m.addItem(i)
        }
        m.addItem(.separator())
        let none = NSMenuItem(title: String(localized: "No Color"), action: #selector(csvSetColumnColor(_:)), keyEquivalent: "")
        none.target = self
        none.representedObject = (sc, nil) as (Int, String?)
        none.isEnabled = current != nil
        m.addItem(none)
        m.addItem(.separator())
        let more = NSMenuItem(title: String(localized: "Conditional Formatting…"), action: #selector(csvConditionalFormatting(_:)), keyEquivalent: "")
        more.target = self
        more.representedObject = sc
        m.addItem(more)
        let item = NSMenuItem(title: String(localized: "Column Color"), action: nil, keyEquivalent: "")
        item.submenu = m
        return item
    }

    static func swatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            color.setFill()
            NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).fill()
            NSColor.separatorColor.setStroke()
            NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).stroke()
            return true
        }
    }
}

// MARK: - Rules sheet

extension FormatRule.Condition {
    var label: String {
        switch self {
        case .always: String(localized: "Always (color the column)")
        case .empty: String(localized: "Is empty")
        case .notEmpty: String(localized: "Is not empty")
        case .equals: String(localized: "Is equal to")
        case .notEquals: String(localized: "Is not equal to")
        case .contains: String(localized: "Contains")
        case .beginsWith: String(localized: "Begins with")
        case .endsWith: String(localized: "Ends with")
        case .greater: String(localized: "Greater than")
        case .less: String(localized: "Less than")
        case .between: String(localized: "Between")
        case .matches: String(localized: "Matches regular expression")
        case .duplicate: String(localized: "Occurs more than once")
        case .unique: String(localized: "Occurs only once")
        case .colorScale: String(localized: "Color scale (stronger = larger)")
        }
    }
}

@MainActor
final class FormatRulesModel: ObservableObject {
    let columns: [(column: Int, title: String)]
    let preset: Int?
    @Published var rules: [FormatRule] { didSet { onChange?(rules) } }
    var onChange: (([FormatRule]) -> Void)?
    var onClose: (() -> Void)?

    init(rules: [FormatRule], columns: [(column: Int, title: String)], preset: Int?) {
        self.rules = rules
        self.columns = columns
        self.preset = preset
        if rules.isEmpty { add() }
    }

    func add() {
        rules.append(FormatRule(column: preset ?? columns.first?.column, condition: .greater, value: "",
                                color: GridViewController.columnColors[rules.count % GridViewController.columnColors.count].hex))
    }

    func remove(_ id: UUID) { rules.removeAll { $0.id == id } }

    func move(_ id: UUID, by d: Int) {
        guard let i = rules.firstIndex(where: { $0.id == id }), rules.indices.contains(i + d) else { return }
        rules.swapAt(i, i + d)
    }

    /// Why a rule has no effect (empty number, invalid pattern …), shown under it.
    func problem(_ r: FormatRule) -> String? {
        guard r.enabled else { return nil }
        if r.wholeRow && r.column == nil { return String(localized: "Choose a column to color whole rows.") }
        if r.condition.needsStats && r.column == nil { return String(localized: "Choose a column for this condition.") }
        let en = NumberParser(localeIdentifier: "en_US")
        let num: (String) -> Bool = { s in
            let t = s.trimmingCharacters(in: .whitespaces)
            return NumberParser(localeIdentifier: Locale.current.identifier).parse(t) != nil || en.parse(t) != nil
        }
        if r.condition.isNumeric && r.condition != .colorScale && !num(r.value) { return String(localized: "Enter a number.") }
        if r.condition == .between && !num(r.value2) { return String(localized: "Enter a second number.") }
        if r.condition == .matches && (try? NSRegularExpression(pattern: r.value)) == nil {
            return String(localized: "The regular expression is not valid.")
        }
        return nil
    }
}

struct FormatRulesView: View {
    @ObservedObject var model: FormatRulesModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("paintpalette", String(localized: "Conditional Formatting"),
                   String(localized: "Cells that meet a condition get a color. The first matching rule wins. Only for viewing: the colors are not saved in the file."))
            ScrollView {
                VStack(spacing: 10) {
                    ForEach($model.rules) { $rule in
                        RuleEditor(rule: $rule, columns: model.columns, problem: model.problem(rule),
                                   isFirst: model.rules.first?.id == rule.id, isLast: model.rules.last?.id == rule.id,
                                   move: { model.move(rule.id, by: $0) }, remove: { model.remove(rule.id) })
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(minHeight: 140, idealHeight: 300, maxHeight: 440)
            HStack {
                Button {
                    model.add()
                } label: {
                    Label("Add Rule", systemImage: "plus")
                }
                if !model.rules.isEmpty {
                    Button("Remove All") { model.rules = [] }
                }
                Spacer()
                Button("Done") { model.onClose?() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 640)
    }
}

private struct RuleEditor: View {
    @Binding var rule: FormatRule
    let columns: [(column: Int, title: String)]
    let problem: String?
    let isFirst: Bool
    let isLast: Bool
    let move: (Int) -> Void
    let remove: () -> Void

    private var color: Binding<Color> {
        Binding(get: { Color(nsColor: NSColor(hexString: rule.color) ?? .systemYellow) },
                set: { rule.color = NSColor($0).usingColorSpace(.sRGB)?.hexString ?? rule.color })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Toggle("", isOn: $rule.enabled).labelsHidden()
                Picker("Column", selection: $rule.column) {
                    Text("All columns").tag(Int?.none)
                    ForEach(columns, id: \.column) { c in Text(c.title).tag(Int?.some(c.column)) }
                }
                .labelsHidden()
                .frame(width: 170)
                Picker("Condition", selection: $rule.condition) {
                    ForEach(FormatRule.Condition.allCases, id: \.self) { c in Text(c.label).tag(c) }
                }
                .labelsHidden()
                .frame(width: 230)
                ColorPicker("Color", selection: color, supportsOpacity: false).labelsHidden()
                Spacer()
                Button { move(-1) } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.borderless).disabled(isFirst).help("Higher priority")
                Button { move(1) } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.borderless).disabled(isLast).help("Lower priority")
                Button(action: remove) { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Remove rule")
            }
            HStack(spacing: 8) {
                if rule.condition.needsValue {
                    TextField(rule.condition == .between ? String(localized: "From") : String(localized: "Value"), text: $rule.value)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: rule.condition == .between ? 100 : 220)
                }
                if rule.condition.needsSecondValue {
                    Text("and")
                    TextField("To", text: $rule.value2).textFieldStyle(.roundedBorder).frame(width: 100)
                }
                if rule.condition.isTextual || rule.condition == .matches {
                    Toggle("Match case", isOn: $rule.caseSensitive)
                }
                if rule.column != nil && rule.condition != .colorScale {
                    Toggle("Whole row", isOn: $rule.wholeRow)
                }
            }
            .padding(.leading, 28)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).padding(.leading, 28)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .quaternarySystemFill)))
        .opacity(rule.enabled ? 1 : 0.6)
    }
}
