import CMCore
import SwiftUI

enum ConditionKind: String, CaseIterable, Identifiable {
    case none, contains, notContains, equals, beginsWith, endsWith, regex
    case greater, greaterOrEqual, less, lessOrEqual, empty, notEmpty

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: String(localized: "No condition")
        case .contains: String(localized: "contains")
        case .notContains: String(localized: "does not contain")
        case .equals: String(localized: "equals")
        case .beginsWith: String(localized: "begins with")
        case .endsWith: String(localized: "ends with")
        case .regex: String(localized: "regular expression")
        case .greater: String(localized: "greater than")
        case .greaterOrEqual: String(localized: "greater than or equal")
        case .less: String(localized: "less than")
        case .lessOrEqual: String(localized: "less than or equal")
        case .empty: String(localized: "is empty")
        case .notEmpty: String(localized: "is not empty")
        }
    }

    var needsText: Bool { !(self == .none || self == .empty || self == .notEmpty) }
    var isNumeric: Bool { [.greater, .greaterOrEqual, .less, .lessOrEqual].contains(self) }

    static func from(_ c: FilterCondition) -> (ConditionKind, String) {
        let fmt = { (d: Double) in NumberParser(localeIdentifier: Locale.current.identifier).format(d) }
        switch c {
        case .none: return (.none, "")
        case .contains(let s): return (.contains, s)
        case .notContains(let s): return (.notContains, s)
        case .equals(let s): return (.equals, s)
        case .beginsWith(let s): return (.beginsWith, s)
        case .endsWith(let s): return (.endsWith, s)
        case .regex(let s): return (.regex, s)
        case .greater(let d): return (.greater, fmt(d))
        case .greaterOrEqual(let d): return (.greaterOrEqual, fmt(d))
        case .less(let d): return (.less, fmt(d))
        case .lessOrEqual(let d): return (.lessOrEqual, fmt(d))
        case .empty: return (.empty, "")
        case .notEmpty: return (.notEmpty, "")
        }
    }

    func condition(_ text: String) -> FilterCondition? {
        let num = NumberParser(localeIdentifier: Locale.current.identifier).parse(text)
        switch self {
        case .none: return FilterCondition.none
        case .contains: return .contains(text)
        case .notContains: return .notContains(text)
        case .equals: return .equals(text)
        case .beginsWith: return .beginsWith(text)
        case .endsWith: return .endsWith(text)
        case .regex: return .regex(text)
        case .greater: return num.map { .greater($0) }
        case .greaterOrEqual: return num.map { .greaterOrEqual($0) }
        case .less: return num.map { .less($0) }
        case .lessOrEqual: return num.map { .lessOrEqual($0) }
        case .empty: return .empty
        case .notEmpty: return .notEmpty
        }
    }
}

@MainActor
final class ColumnFilterModel: ObservableObject {
    let title: String
    let sortAscending: Bool?
    @Published var kind: ConditionKind
    @Published var text: String
    /// Exclusion list — or, after “None”, the list of shown values.
    @Published var excluded: Set<String>
    @Published var included: Set<String>?
    @Published var values: [(value: String, count: Int)]?
    @Published var truncated = false
    @Published var query = ""

    var onSort: ((Bool?) -> Void)?
    var onApply: ((ColumnFilter?) -> Void)?

    init(title: String, filter: ColumnFilter, sortAscending: Bool?) {
        self.title = title
        self.sortAscending = sortAscending
        (kind, text) = ConditionKind.from(filter.condition)
        excluded = filter.excluded
        included = filter.included
    }

    func setValues(_ d: Pipeline.DistinctValues?) {
        values = d?.values ?? []
        truncated = d?.truncated ?? false
    }

    var filteredValues: [(value: String, count: Int)] {
        guard let values else { return [] }
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return values }
        return values.filter { $0.value.localizedCaseInsensitiveContains(q) }
    }

    var conditionIsValid: Bool { kind.condition(text) != nil }

    func isShown(_ v: String) -> Bool { included.map { $0.contains(v) } ?? !excluded.contains(v) }

    func setShown(_ v: String, _ on: Bool) {
        if included != nil {
            if on { included!.insert(v) } else { included!.remove(v) }
        } else {
            if on { excluded.remove(v) } else { excluded.insert(v) }
        }
    }

    /// “All”/“None”: without a search term switch the mode (also affects values missing from the
    /// truncated list), with a search term only the matches.
    func showAll(_ on: Bool) {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            excluded = []
            included = on ? nil : []
        } else {
            for v in filteredValues { setShown(v.value, on) }
        }
    }

    func apply() {
        guard let cond = kind.condition(text) else { return }
        onApply?(ColumnFilter(excluded: included == nil ? excluded : [], included: included,
                              condition: kind.needsText && text.isEmpty ? .none : cond))
    }
}

/// AutoFilter popover of a column.
struct ColumnFilterView: View {
    @ObservedObject var model: ColumnFilterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.title).font(.headline).lineLimit(1)

            HStack {
                Button { model.onSort?(true) } label: {
                    Label("Ascending", systemImage: "arrow.up")
                }
                .tint(model.sortAscending == true ? Theme.accentSwiftUI : nil)
                Button { model.onSort?(false) } label: {
                    Label("Descending", systemImage: "arrow.down")
                }
                .tint(model.sortAscending == false ? Theme.accentSwiftUI : nil)
                if model.sortAscending != nil {
                    Button { model.onSort?(nil) } label: { Image(systemName: "xmark") }
                        .help("Clear sort")
                }
            }
            .controlSize(.small)
            Text("With ⇧ as an additional sort key.").font(.caption2).foregroundStyle(.secondary)

            Divider()

            HStack {
                Picker("Condition", selection: $model.kind) {
                    ForEach(ConditionKind.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .frame(width: 150)
                if model.kind.needsText {
                    TextField(model.kind.isNumeric ? "Number" : "Text", text: $model.text)
                        .onSubmit { model.apply() }
                }
            }

            Divider()

            HStack {
                TextField("Search values", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                Button("All") { model.showAll(true) }
                Button("None") { model.showAll(false) }
            }
            .controlSize(.small)

            Group {
                if let _ = model.values {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(model.filteredValues, id: \.value) { item in
                                Toggle(isOn: Binding(
                                    get: { model.isShown(item.value) },
                                    set: { model.setShown(item.value, $0) })
                                ) {
                                    HStack {
                                        Text(item.value.isEmpty ? String(localized: "(empty)") : item.value)
                                            .lineLimit(1)
                                            .foregroundStyle(item.value.isEmpty ? .secondary : .primary)
                                        Spacer()
                                        Text(item.count.formatted()).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                }
                                .toggleStyle(.checkbox)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .frame(height: 220)
                    if model.truncated {
                        Text("Only the most frequent values are shown.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }
                        .frame(height: 220)
                }
            }

            HStack {
                Button("Remove Filter") { model.onApply?(nil) }
                Spacer()
                Button("Apply") { model.apply() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.conditionIsValid)
            }
        }
        .padding(14)
        .frame(width: 340)
    }
}
