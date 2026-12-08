import CMCore
import Combine
import Foundation

/// Beobachtbarer Zustand eines Dokuments für Inspektor und Statusleiste.
/// `dialect`/`sheet` sind Entwürfe: Änderungen landen entprellt beim
/// Dokument, das sie übernimmt oder (nach Rückfrage) zurücksetzt.
@MainActor
final class DocumentState: ObservableObject {
    @Published var dialect = Dialect()
    @Published var sheet = 0
    @Published var sheetNames: [String] = []
    @Published var isText = true

    @Published var stats: SelectionStats?
    @Published var statsPending = false
    @Published var visibleRows = 0
    @Published var totalRows = 0
    @Published var columns = 0
    @Published var busy: String?
    @Published var progress: Double?
    @Published var hasActiveFilter = false
    @Published var hiddenColumns = 0
    /// Warum nur bestimmte Zeilen gezeigt werden (Profil, Dateivergleich).
    @Published var filterNote: String?

    /// Wird vom Dokument gesetzt: übernimmt einen neuen Dialekt/ein Blatt.
    var apply: ((Dialect, Int) -> Void)?
    var toggleInspector: (() -> Void)?
    /// Blendet die Wikidata-Seitenleiste ein (erste Wikidata-Spalte).
    var revealWikidataSidebar: (() -> Void)?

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

    /// Vom Dokument nach erfolgreicher Übernahme bzw. zum Zurücksetzen.
    func setApplied(_ d: Dialect, sheet s: Int) {
        applied = (d, s)
        if dialect != d { dialect = d }
        if sheet != s { sheet = s }
    }
}
