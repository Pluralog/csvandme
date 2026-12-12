import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// “Apply Recipe to Folder…”: a recipe on every table file of a folder, results into another folder.
/// Sandbox: both folders come from an open panel (access to everything inside), the recipe from an
/// open panel or the history of a document.
@MainActor
final class BatchModel: ObservableObject {
    enum Format: String, CaseIterable, Identifiable {
        case same, csv, csvExcel, tsv, xlsx, ods
        var id: String { rawValue }
        var output: OutputFormat? {
            switch self {
            case .same: nil
            case .csv: .csv
            case .csvExcel: .csvExcel
            case .tsv: .tsv
            case .xlsx: .xlsx
            case .ods: .ods
            }
        }
        var title: String { output?.displayName ?? String(localized: "Same as input") }
    }

    @Published var recipe: Recipe?
    @Published var recipeName = ""
    @Published var skipped: [String] = []
    @Published var inputFolder: URL? { didSet { files = inputFolder.map(RecipeBatch.inputFiles) ?? [] } }
    @Published private(set) var files: [URL] = []
    @Published var outputFolder: URL?
    @Published var format = Format.same
    @Published var overwrite = false
    @Published private(set) var results: [RecipeBatch.FileResult] = []
    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published var error: String?
    private var token: CancelToken?

    var canRun: Bool {
        !running && recipe != nil && !files.isEmpty && outputFolder != nil
            && outputFolder?.standardizedFileURL != inputFolder?.standardizedFileURL
    }

    var failures: Int { results.filter { $0.error != nil }.count }

    func chooseRecipe(window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [CSVDocument.recipeType, .json]
        panel.message = String(localized: "Choose a recipe (.cmrecipe) or an OpenRefine operation history (.json).")
        run(panel, window) { [weak self] url in
            guard let self else { return }
            do {
                let (r, skipped) = try Recipe.load(try Data(contentsOf: url))
                self.recipe = r
                self.skipped = skipped
                self.recipeName = url.deletingPathExtension().lastPathComponent
                self.error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func chooseFolder(output: Bool, window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = output
        panel.prompt = String(localized: "Choose")
        panel.message = output ? String(localized: "Choose the folder for the results.")
            : String(localized: "Choose the folder with the files to process.")
        run(panel, window) { [weak self] url in
            if output { self?.outputFolder = url } else { self?.inputFolder = url }
        }
    }

    private func run(_ panel: NSOpenPanel, _ window: NSWindow?, _ done: @escaping (URL) -> Void) {
        let handler: (NSApplication.ModalResponse) -> Void = { resp in
            if resp == .OK, let url = panel.url { done(url) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handler) } else { handler(panel.runModal()) }
    }

    func start() {
        guard canRun, let recipe, let out = outputFolder else { return }
        let files = self.files, fmt = format.output, overwrite = self.overwrite
        results = []
        done = 0
        running = true
        let token = CancelToken()
        self.token = token
        DispatchQueue.global(qos: .userInitiated).async {
            RecipeBatch.run(files: files, recipe: recipe, outputFolder: out, format: fmt, overwrite: overwrite, cancel: token,
                            progress: { i, _ in DispatchQueue.main.async { [weak self] in self?.done = i } },
                            result: { r in DispatchQueue.main.async { [weak self] in self?.results.append(r) } })
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token === token else { return }
                self.running = false
                self.done = self.results.count
            }
        }
    }

    func cancel() {
        token?.cancel()
        running = false
    }

    func reveal() {
        if let outputFolder { NSWorkspace.shared.activateFileViewerSelecting([outputFolder]) }
    }
}

struct BatchView: View {
    @ObservedObject var model: BatchModel
    var window: () -> NSWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("square.stack.3d.down.right", String(localized: "Apply Recipe to Folder"),
                   String(localized: "Applies the steps to every table file in a folder and writes the results into another folder. The input files stay unchanged."))
            Form {
                LabeledContent("Recipe:") {
                    HStack {
                        Text(model.recipe == nil ? String(localized: "None")
                             : String(localized: "\(model.recipeName) · steps: \(model.recipe!.steps.count)"))
                            .foregroundStyle(model.recipe == nil ? .secondary : .primary)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Choose…") { model.chooseRecipe(window: window()) }
                    }
                }
                LabeledContent("Input folder:") {
                    HStack {
                        folderText(model.inputFolder, extra: model.inputFolder == nil ? nil
                                   : String(localized: "\(model.files.count) files"))
                        Spacer()
                        Button("Choose…") { model.chooseFolder(output: false, window: window()) }
                    }
                }
                LabeledContent("Output folder:") {
                    HStack {
                        folderText(model.outputFolder, extra: nil)
                        Spacer()
                        Button("Choose…") { model.chooseFolder(output: true, window: window()) }
                    }
                }
                Picker("Format:", selection: $model.format) {
                    ForEach(BatchModel.Format.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Overwrite existing files in the output folder", isOn: $model.overwrite)
            }
            if !model.skipped.isEmpty {
                Text("Not supported and skipped: \(model.skipped.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let input = model.inputFolder, input.standardizedFileURL == model.outputFolder?.standardizedFileURL {
                Label("Choose an output folder other than the input folder.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            if let e = model.error { Label(e, systemImage: "xmark.octagon").foregroundStyle(.red) }
            if model.running || !model.results.isEmpty {
                ProgressView(value: Double(model.done), total: Double(max(1, model.files.count))) {
                    Text(model.running ? String(localized: "Processing \(min(model.done + 1, model.files.count)) of \(model.files.count)…")
                         : String(localized: "\(model.results.count - model.failures) of \(model.results.count) files written, \(model.failures) errors"))
                        .font(.callout)
                }
                List(model.results) { r in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: r.error == nil ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(r.error == nil ? .green : .red)
                        VStack(alignment: .leading) {
                            Text(r.input.lastPathComponent)
                            Text(r.error ?? String(localized: "\(r.rows.formatted()) rows → \(r.output?.lastPathComponent ?? "")"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(minHeight: 120)
            }
            HStack {
                if !model.results.isEmpty && !model.running { Button("Show in Finder") { model.reveal() } }
                Spacer()
                if model.running {
                    Button("Stop") { model.cancel() }
                } else {
                    Button("Start") { model.start() }.keyboardShortcut(.defaultAction).disabled(!model.canRun)
                }
            }
        }
        .padding(16)
        .frame(width: 560)
    }

    private func folderText(_ url: URL?, extra: String?) -> some View {
        Text(url.map { $0.lastPathComponent + (extra.map { " · " + $0 } ?? "") } ?? String(localized: "None"))
            .foregroundStyle(url == nil ? .secondary : .primary)
            .lineLimit(1).truncationMode(.middle)
            .help(url?.path ?? "")
    }
}

/// One batch window for the app (works without an open document).
@MainActor
enum BatchWindow {
    private static var window: NSWindow?
    private static var model: BatchModel?

    static func show(recipe: Recipe?, name: String? = nil) {
        let m = model ?? BatchModel()
        model = m
        if let recipe, !m.running {
            m.recipe = recipe
            m.recipeName = name ?? String(localized: "History")
            m.skipped = []
        }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = String(localized: "Apply Recipe to Folder")
            w.isReleasedWhenClosed = false
            let host = NSHostingController(rootView: BatchView(model: m, window: { window }))
            host.sizingOptions = [.preferredContentSize]
            w.contentViewController = host
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
    }
}
