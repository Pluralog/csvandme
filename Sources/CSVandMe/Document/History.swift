import AppKit
import CMCore
import UniformTypeIdentifiers

/// History of a document: one entry per undo step (top-level undo group). Entries carry the
/// repeatable `Step`s of that action; actions without a step (cell edits, paste, Wikidata …) are
/// listed but not part of a recipe. The position follows undo/redo because each entry registers its
/// own undo action inside the group it belongs to — so history and Edit → Undo can't drift apart.
@MainActor
final class HistoryModel: ObservableObject {
    struct Entry: Identifiable {
        let id = UUID()
        var title: String
        var steps: [Step] = []
        var isRepeatable: Bool { !steps.isEmpty }
    }

    @Published private(set) var entries: [Entry] = []
    /// Number of applied entries (entries after it are undone and come back with redo).
    @Published fileprivate(set) var position = 0

    /// Set by the document.
    var onJump: ((Int) -> Void)?
    var onSaveRecipe: (() -> Void)?
    var onApplyRecipe: (() -> Void)?
    var onApplyToFolder: (() -> Void)?

    var applied: ArraySlice<Entry> { entries.prefix(position) }
    var appliedSteps: [Step] { applied.flatMap(\.steps) }
    var hasRepeatableSteps: Bool { applied.contains { $0.isRepeatable } }

    fileprivate func push(_ title: String) {
        entries.removeSubrange(position...)
        entries.append(Entry(title: title))
        position = entries.count
    }

    fileprivate func updateLast(title: String?, step: Step?) {
        guard position > 0 else { return }
        if let title, !title.isEmpty { entries[position - 1].title = title }
        if let step { entries[position - 1].steps.append(step) }
    }

    fileprivate func clear() {
        entries = []
        position = 0
    }
}

extension CSVDocument {
    // MARK: Recording

    /// Called by every undo registration of the document (and by callers that know the step).
    /// The first call in a top-level undo group creates the entry.
    func noteHistory(_ name: String?, step: Step? = nil) {
        guard let um = undoManager, !um.isUndoing, !um.isRedoing else { return }
        if !historyGroupMarked {
            // Register first: this may open the (automatic) undo group, whose “did open”
            // notification resets the mark.
            um.registerUndo(withTarget: self) { $0.moveHistory(by: -1) }
            historyGroupMarked = true
            history.push(name ?? "")
        }
        history.updateLast(title: name, step: step)
    }

    /// A repeatable step of the current action (same run loop pass as the change itself).
    func recordStep(_ step: Step?) {
        guard let step else { return }
        noteHistory(nil, step: step)
    }

    private func moveHistory(by d: Int) {
        history.position = max(0, min(history.entries.count, history.position + d))
        undoManager?.registerUndo(withTarget: self) { $0.moveHistory(by: -d) }
    }

    func clearHistory() {
        history.clear()
        historyGroupMarked = false
    }

    /// Observes the undo manager: a new top-level group starts a new entry; its final action name
    /// becomes the title.
    func observeUndoGroups() {
        guard let um = undoManager, historyObservers.isEmpty else { return }
        let nc = NotificationCenter.default
        historyObservers.append(nc.addObserver(forName: .NSUndoManagerDidOpenUndoGroup, object: um, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, um.groupingLevel == 1, !um.isUndoing, !um.isRedoing else { return }
                self.historyGroupMarked = false
            }
        })
        historyObservers.append(nc.addObserver(forName: .NSUndoManagerDidCloseUndoGroup, object: um, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, um.groupingLevel == 0, !um.isUndoing, !um.isRedoing else { return }
                if self.historyGroupMarked { self.history.updateLast(title: um.undoActionName, step: nil) }
                self.historyGroupMarked = false
            }
        })
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            historyObservers.append(nc.addObserver(forName: name, object: um, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.historyGroupMarked = false }
            })
        }
        history.onJump = { [weak self] p in self?.jumpHistory(to: p) }
        history.onSaveRecipe = { [weak self] in self?.saveRecipe(nil) }
        history.onApplyRecipe = { [weak self] in self?.csvApplyRecipe(nil) }
        history.onApplyToFolder = { [weak self] in
            guard let self else { return }
            let steps = self.history.appliedSteps
            BatchWindow.show(recipe: steps.isEmpty ? nil : Recipe(steps: steps),
                             name: String(localized: "History of “\(self.displayName ?? "")”"))
        }
    }

    /// Undo/redo until `p` entries are applied (click in the history).
    func jumpHistory(to p: Int) {
        guard let um = undoManager, !isIndexing else { NSSound.beep(); return }
        grid?.endEditing(commit: true)
        var guardCount = 10_000
        while history.position > p, um.canUndo, guardCount > 0 { um.undo(); guardCount -= 1 }
        while history.position < p, um.canRedo, guardCount > 0 { um.redo(); guardCount -= 1 }
    }

    // MARK: Whole-state changes (recipes)

    /// Undo/redo swaps the whole edit state (columns, titles, cells, rows, sort).
    func registerStateUndo(_ previous: TableModel.EditState, actionName: String) {
        undoManager?.registerUndo(withTarget: self) { doc in
            let current = doc.model.editState
            doc.model.restore(previous)
            doc.registerStateUndo(current, actionName: actionName)
            doc.stateDidChange()
        }
        undoManager?.setActionName(actionName)
    }

    private func stateDidChange() {
        grids.forEach { $0.modelDidChange(resetColumns: true) }
        if model.hasViewFilters { runPipeline() }
    }

    /// Applies steps in the background on a private copy of the model, then adopts the result as
    /// one undo step (one history entry with all steps). `done(nil)` on success, else the error and
    /// the index of the failed step; on error nothing changes.
    func applySteps(_ steps: [Step], actionName: String, done: @escaping (Error?, Int?) -> Void) {
        guard !isIndexing else {
            done(StepRunnerBusy(), nil)
            return
        }
        let model = self.model!
        let before = model.editState
        let work = TableModel(source: model.source, dialect: model.dialect)
        work.restore(before)
        state.busy = String(localized: "Applying recipe…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var failed: (Error, Int)?
            for (i, s) in steps.enumerated() {
                do { try StepRunner.apply(s, to: work) } catch {
                    failed = (error, i)
                    break
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.state.busy = nil
                guard self.model === model else { return }
                if let failed {
                    done(failed.0, failed.1)
                    return
                }
                model.restore(work.editState)
                self.registerStateUndo(before, actionName: actionName)
                self.noteHistory(actionName)
                for s in steps { self.recordStep(s) }
                self.stateDidChange()
                done(nil, nil)
            }
        }
    }

    struct StepRunnerBusy: LocalizedError {
        var errorDescription: String? { String(localized: "Please wait until the file has been read completely.") }
    }

    // MARK: Recipes

    static let recipeType = UTType(exportedAs: "de.pluralog.csvandme.recipe", conformingTo: .json)

    /// Saves the repeatable steps of the applied history.
    @objc func saveRecipe(_ sender: Any?) {
        guard let window = windowControllers.first?.window else { return }
        let applied = history.applied
        let steps = history.appliedSteps
        guard !steps.isEmpty else { NSSound.beep(); return }
        let skipped = applied.filter { !$0.isRepeatable }.map(\.title)
        let save = {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [Self.recipeType]
            panel.nameFieldStringValue = (self.displayName as NSString).deletingPathExtension + "." + Recipe.fileExtension
            panel.beginSheetModal(for: window) { resp in
                guard resp == .OK, let url = panel.url else { return }
                do {
                    try Recipe(steps: steps).encoded().write(to: url, options: .atomic)
                } catch {
                    self.presentError(error)
                }
            }
        }
        guard !skipped.isEmpty else { save(); return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Some steps can't be repeated")
        alert.informativeText = String(localized: "These changes refer to single cells or rows and are not saved in the recipe:")
            + "\n\n" + skipped.prefix(12).map { "• " + $0 }.joined(separator: "\n") + (skipped.count > 12 ? "\n…" : "")
        alert.addButton(withTitle: String(localized: "Save Recipe"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { resp in
            if resp == .alertFirstButtonReturn { DispatchQueue.main.async(execute: save) }
        }
    }

    /// Open a recipe (or OpenRefine operation history) and apply it after a preview.
    @objc func csvApplyRecipe(_ sender: Any?) {
        guard let window = windowControllers.first?.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.recipeType, .json]
        panel.message = String(localized: "Choose a recipe (.cmrecipe) or an OpenRefine operation history (.json).")
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard let self, resp == .OK, let url = panel.url else { return }
            do {
                let (recipe, skipped) = try Recipe.load(try Data(contentsOf: url))
                DispatchQueue.main.async { self.grid?.presentRecipe(recipe, name: url.deletingPathExtension().lastPathComponent, skipped: skipped) }
            } catch {
                self.presentError(error)
            }
        }
    }
}
