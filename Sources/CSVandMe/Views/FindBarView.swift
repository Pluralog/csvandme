import CMCore
import SwiftUI

/// State of a window's find/replace bar.
@MainActor
final class FindModel: ObservableObject {
    @Published var query = ""
    @Published var replacement = ""
    @Published var regex = false
    @Published var caseSensitive = false
    @Published var onlySelection = false
    /// Show only rows with matches (works like a filter).
    @Published var filterRows = false
    @Published var showReplace = false
    @Published var message: String?
    /// “12 matches” — updates on every change of search/data.
    @Published var countText: String?
    @Published var counting = false
    @Published var isError = false
    /// Increment → focus the search field.
    @Published var focusToken = 0

    var onSearchChanged: (() -> Void)?
    var onFind: ((_ backwards: Bool) -> Void)?
    var onReplace: (() -> Void)?
    var onReplaceAll: (() -> Void)?
    var onClose: (() -> Void)?

    func info(_ s: String?) { message = s; isError = false }
    func error(_ s: String) { message = s; isError = true }
}

/// Bar above the grid (like in Xcode/Pages): find, optionally replace.
struct FindBarView: View {
    @ObservedObject var model: FindModel
    @FocusState private var focus: Field?

    enum Field { case query, replacement }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Picker("", selection: $model.showReplace) {
                    Text("Find").tag(false)
                    Text("Replace").tag(true)
                }
                .labelsHidden()
                .fixedSize()

                TextField(model.regex ? "Regular expression" : "Find", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .query)
                    .onSubmit { model.onFind?(NSEvent.modifierFlags.contains(.shift)) }
                    .frame(minWidth: 180)

                ControlGroup {
                    Button { model.onFind?(true) } label: { Image(systemName: "chevron.left") }
                        .help("Previous match (⇧⌘G)")
                    Button { model.onFind?(false) } label: { Image(systemName: "chevron.right") }
                        .help("Next match (⌘G)")
                }
                .fixedSize()
                .disabled(model.query.isEmpty)

                Toggle("Regex", isOn: $model.regex)
                    .toggleStyle(.button)
                    .help("Regular expression (replace with $1, $2 …)")
                Toggle("Aa", isOn: $model.caseSensitive)
                    .toggleStyle(.button)
                    .help("Match case")
                Toggle("Only Selection", isOn: $model.onlySelection)
                    .toggleStyle(.button)
                    .help("Find/replace only in the selected cells (when filtering: selected columns)")
                Toggle(isOn: $model.filterRows) {
                    Image(systemName: "line.3.horizontal.decrease")
                }
                .toggleStyle(.button)
                .help("Show only rows with matches")

                Spacer(minLength: 4)
                if model.counting {
                    ProgressView().controlSize(.mini)
                } else if let c = model.countText {
                    Text(c).monospacedDigit().fontWeight(.medium).lineLimit(1)
                }
                if let m = model.message {
                    Text(m)
                        .foregroundStyle(model.isError ? Theme.accentSwiftUI : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Button("Done") { model.onClose?() }
                    .keyboardShortcut(.cancelAction)
            }

            if model.showReplace {
                HStack(spacing: 8) {
                    Text("Replace with").foregroundStyle(.secondary).fixedSize()
                    TextField(model.regex ? "e.g. $1" : "Replace", text: $model.replacement)
                        .textFieldStyle(.roundedBorder)
                        .focused($focus, equals: .replacement)
                        .onSubmit { model.onReplace?() }
                        .frame(minWidth: 180)
                    Button("Replace") { model.onReplace?() }
                        .help("Replace current match and find next")
                    Button("Replace All") { model.onReplaceAll?() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .help(model.onlySelection ? "Replace in all selected cells (⌘↩)" : "Replace in all displayed rows (⌘↩)")
                    Spacer()
                }
                .disabled(model.query.isEmpty && !model.regex)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
        .onChange(of: model.query) { model.onSearchChanged?() }
        .onChange(of: model.regex) { model.onSearchChanged?() }
        .onChange(of: model.caseSensitive) { model.onSearchChanged?() }
        .onChange(of: model.onlySelection) { model.onSearchChanged?() }
        .onChange(of: model.filterRows) { model.onSearchChanged?() }
        // Set focus only in the next run loop — directly when showing, it doesn't take effect.
        .onChange(of: model.focusToken) { DispatchQueue.main.async { focus = .query } }
        .onAppear { DispatchQueue.main.async { focus = .query } }
    }
}
