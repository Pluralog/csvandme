import CMCore
import SwiftUI

/// Inspector tab “History”: every change of the document. Click = go back/forward to the state after
/// that change (via undo/redo); undone changes are greyed out until a new change replaces them.
struct HistoryView: View {
    @ObservedObject var history: HistoryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            List {
                row(index: 0, title: String(localized: "Original"), icon: "doc", repeatable: true, steps: [])
                ForEach(Array(history.entries.enumerated()), id: \.element.id) { i, e in
                    row(index: i + 1, title: e.title.isEmpty ? String(localized: "Change") : e.title,
                        icon: e.isRepeatable ? "arrow.triangle.2.circlepath" : "hand.point.up.left",
                        repeatable: e.isRepeatable, steps: e.steps)
                }
            }
            .listStyle(.inset)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if history.entries.isEmpty {
                    Text("Changes appear here. Repeatable ones can be saved as a recipe and applied to other files.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Save Recipe…") { history.onSaveRecipe?() }
                        .disabled(!history.hasRepeatableSteps)
                    Menu("Apply") {
                        Button("Apply Recipe…") { history.onApplyRecipe?() }
                        Button("Apply Recipe to Folder…") { history.onApplyToFolder?() }
                    }
                    .fixedSize()
                }
                .controlSize(.small)
            }
            .padding(12)
        }
    }

    private func row(index: Int, title: String, icon: String, repeatable: Bool, steps: [Step]) -> some View {
        let undone = index > history.position
        let current = index == history.position
        return Button {
            history.onJump?(index)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(repeatable ? Color.accentColor : .secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(2)
                    if steps.count > 1 || (steps.count == 1 && steps[0].summary != title) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                            Text(s.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    if !repeatable && index > 0 {
                        Text("Not repeatable").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
                if current { Image(systemName: "checkmark").foregroundStyle(.secondary) }
            }
            .contentShape(Rectangle())
            .opacity(undone ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .help(undone ? String(localized: "Redo up to here") : String(localized: "Go back to the state after this change"))
    }
}
