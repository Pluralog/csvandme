import AppKit
import CMCore
import SwiftUI

/// Asked right after opening a workbook with several sheets or a JSON file with lists in its
/// records: which sheet, and how lists become columns. Both can be changed later in the inspector
/// (and the sheet in the status bar).
extension CSVDocument {
    func presentImportChoice() {
        guard case .workbook(let wb) = source, let grid else { return }
        let vm = ImportChoiceModel(sheetNames: wb.sheetNames, sheet: sheetIndex,
                                   showsLists: wb.hasNestedLists, listsAsColumns: dialect.jsonListsAsColumns)
        let host = NSHostingController(rootView: ImportChoiceView(model: vm))
        vm.onDone = { [weak self, weak grid, weak host] in
            if let host { grid?.dismiss(host) }
            guard let self else { return }
            var d = self.dialect
            d.jsonListsAsColumns = vm.listsAsColumns
            if vm.sheet != self.sheetIndex { d = wb.dialect(sheet: vm.sheet, base: d) } // header row of that sheet
            if vm.sheet != self.sheetIndex || d != self.dialect {
                self.reinterpret(dialect: d, sheet: vm.sheet)
            }
        }
        grid.presentSheet(host)
    }
}

@MainActor
final class ImportChoiceModel: ObservableObject {
    let sheetNames: [String]
    let showsLists: Bool
    @Published var sheet: Int
    @Published var listsAsColumns: Bool
    var onDone: (() -> Void)?

    init(sheetNames: [String], sheet: Int, showsLists: Bool, listsAsColumns: Bool) {
        self.sheetNames = sheetNames
        self.sheet = sheet
        self.showsLists = showsLists
        self.listsAsColumns = listsAsColumns
    }
}

struct ImportChoiceView: View {
    @ObservedObject var model: ImportChoiceModel

    private var selection: Binding<Int?> {
        Binding(get: { model.sheet }, set: { if let s = $0 { model.sheet = s } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.sheetNames.count > 1 {
                Text("Which sheet do you want to open?").font(.headline)
                List(selection: selection) {
                    ForEach(Array(model.sheetNames.enumerated()), id: \.offset) { i, name in
                        Label(name, systemImage: "tablecells").tag(Optional(i))
                    }
                }
                .contextMenu(forSelectionType: Int.self) { _ in } primaryAction: { _ in model.onDone?() }
                .frame(minHeight: 120, idealHeight: CGFloat(min(model.sheetNames.count, 10)) * 28 + 12)
            }
            if model.showsLists {
                Text("Lists in records").font(.headline)
                JSONListsPicker(listsAsColumns: $model.listsAsColumns)
            }
            HStack {
                Text("You can change this later in the inspector (⌥⌘I).")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Open") { model.onDone?() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 420)
    }
}

/// “Lists in records” for JSON: joined in one column (only the upper levels become columns) or
/// one column per list element (all levels flat).
struct JSONListsPicker: View {
    @Binding var listsAsColumns: Bool

    var body: some View {
        Picker("Lists in records", selection: $listsAsColumns) {
            Text("Join values in one column (tags: a; b)").tag(false)
            Text("Flatten all levels: one column per element (tags.1, tags.2)").tag(true)
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
    }
}
