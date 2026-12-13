import CMCore
import Combine
import Foundation

/// One reason why rows are hidden (AutoFilter of a column, search, expression, row subset …).
struct ActiveFilter: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let remove: () -> Void
}

/// Observable state of a document for inspector and status bar. `dialect`/`sheet` are drafts:
/// changes reach the document debounced, which adopts them or (after asking) resets them.
@MainActor
final class DocumentState: ObservableObject {
    @Published var dialect = Dialect()
    @Published var sheet = 0
    @Published var sheetNames: [String] = []
    /// JSON with lists inside records: the inspector offers “Lists in records”.
    @Published var hasNestedLists = false
    @Published var isText = true
    /// False for documents created in the app (⌘N): nothing was imported, so there are no options.
    @Published var hasImportOptions = true

    @Published var stats: SelectionStats?
    @Published var statsPending = false
    @Published var visibleRows = 0
    @Published var totalRows = 0
    @Published var columns = 0
    @Published var busy: String?
    @Published var progress: Double?
    @Published var hasActiveFilter = false
    @Published var hiddenColumns = 0
    /// Everything that currently hides rows — the status bar's filter chip lists them, each with ✕.
    @Published var activeFilters: [ActiveFilter] = []
    /// Text of the toolbar's search field: shows only rows containing it (all columns,
    /// case-insensitive). Shared by the panes of a window, cleared by “Remove All Filters”.
    @Published var quickFilter = ""
    var clearAllFilters: (() -> Void)?
    /// Structure check of a text file (nil while indexing and for other formats).
    @Published var structure: StructureReport?
    /// The file was changed by another program while this window has unsaved changes.
    @Published var changedOnDisk = false
    var reloadFromDisk: (() -> Void)?

    enum InspectorTab: String { case importOptions, history }
    @Published var inspectorTab = InspectorTab.importOptions

    /// Set by the document: adopts a new dialect/sheet.
    var apply: ((Dialect, Int) -> Void)?
    var toggleInspector: (() -> Void)?
    /// Opens the inspector if it is collapsed.
    var revealInspector: (() -> Void)?
    var showStructure: (() -> Void)?
    #if WIKIDATA
    /// Shows the Wikidata sidebar (first Wikidata column).
    var revealWikidataSidebar: (() -> Void)?
    #endif

    private var applied: (Dialect, Int) = (Dialect(), 0)
    private var cancellables: Set<AnyCancellable> = []

    init() {
        Publishers.CombineLatest($dialect, $sheet)
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] d, s in
                guard let self else { return }
                if d == self.applied.0 && s == self.applied.1 { return }
                self.apply?(d, s)
            }
            .store(in: &cancellables)
    }

    /// From the document after a successful adoption or to reset.
    func setApplied(_ d: Dialect, sheet s: Int) {
        applied = (d, s)
        if dialect != d { dialect = d }
        if sheet != s { sheet = s }
    }
}
