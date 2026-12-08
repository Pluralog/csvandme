import CMCore
import SwiftUI

/// Zustand der Such-/Ersetzen-Leiste eines Fensters.
@MainActor
final class FindModel: ObservableObject {
    @Published var query = ""
    @Published var replacement = ""
    @Published var regex = false
    @Published var caseSensitive = false
    @Published var onlySelection = false
    /// Nur Zeilen mit Treffern zeigen (wirkt wie ein Filter).
    @Published var filterRows = false
    @Published var showReplace = false
    @Published var message: String?
    /// „12 Treffer“ — aktualisiert sich bei jeder Änderung von Suche/Daten.
    @Published var countText: String?
    @Published var counting = false
    @Published var isError = false
    /// Hochzählen → Suchfeld fokussieren.
    @Published var focusToken = 0

    var onSearchChanged: (() -> Void)?
    var onFind: ((_ backwards: Bool) -> Void)?
    var onReplace: (() -> Void)?
    var onReplaceAll: (() -> Void)?
    var onClose: (() -> Void)?

    func info(_ s: String?) { message = s; isError = false }
    func error(_ s: String) { message = s; isError = true }
}

/// Leiste über dem Raster (wie in Xcode/Pages): Suchen, optional Ersetzen.
struct FindBarView: View {
    @ObservedObject var model: FindModel
    @FocusState private var focus: Field?

    enum Field { case query, replacement }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Picker("", selection: $model.showReplace) {
                    Text("Suchen").tag(false)
                    Text("Ersetzen").tag(true)
                }
                .labelsHidden()
                .fixedSize()

                TextField(model.regex ? "Regulärer Ausdruck" : "Suchen", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .query)
                    .onSubmit { model.onFind?(NSEvent.modifierFlags.contains(.shift)) }
                    .frame(minWidth: 180)

                ControlGroup {
                    Button { model.onFind?(true) } label: { Image(systemName: "chevron.left") }
                        .help("Vorheriger Treffer (⇧⌘G)")
                    Button { model.onFind?(false) } label: { Image(systemName: "chevron.right") }
                        .help("Nächster Treffer (⌘G)")
                }
                .fixedSize()
                .disabled(model.query.isEmpty)

                Toggle("Regex", isOn: $model.regex)
                    .toggleStyle(.button)
                    .help("Regulärer Ausdruck (Ersetzen mit $1, $2 …)")
                Toggle("Aa", isOn: $model.caseSensitive)
                    .toggleStyle(.button)
                    .help("Groß-/Kleinschreibung beachten")
                Toggle("Nur Auswahl", isOn: $model.onlySelection)
                    .toggleStyle(.button)
                    .help("Nur in den markierten Zellen suchen/ersetzen (beim Filtern: markierte Spalten)")
                Toggle(isOn: $model.filterRows) {
                    Image(systemName: "line.3.horizontal.decrease")
                }
                .toggleStyle(.button)
                .help("Nur Zeilen mit Treffern anzeigen")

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
                Button("Fertig") { model.onClose?() }
                    .keyboardShortcut(.cancelAction)
            }

            if model.showReplace {
                HStack(spacing: 8) {
                    Text("Ersetzen durch").foregroundStyle(.secondary).fixedSize()
                    TextField(model.regex ? "z. B. $1" : "Ersetzen", text: $model.replacement)
                        .textFieldStyle(.roundedBorder)
                        .focused($focus, equals: .replacement)
                        .onSubmit { model.onReplace?() }
                        .frame(minWidth: 180)
                    Button("Ersetzen") { model.onReplace?() }
                        .help("Aktuellen Treffer ersetzen und weitersuchen")
                    Button("Alle ersetzen") { model.onReplaceAll?() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .help(model.onlySelection ? "In allen markierten Zellen ersetzen (⌘↩)" : "In allen angezeigten Zeilen ersetzen (⌘↩)")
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
        // Fokus erst im nächsten Durchlauf setzen — direkt beim Einblenden greift er nicht.
        .onChange(of: model.focusToken) { DispatchQueue.main.async { focus = .query } }
        .onAppear { DispatchQueue.main.async { focus = .query } }
    }
}
