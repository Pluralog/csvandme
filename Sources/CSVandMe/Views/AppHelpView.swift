import AppKit
import CMCore
import SwiftUI

/// The app's help window (one for all documents).
enum AppHelpWindow {
    private static var controller: NSWindowController?
    private static let nav = HelpNavigation()

    static func show(_ section: HelpSection = .overview) {
        nav.section = section
        nav.search = ""
        if let c = controller {
            c.window?.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: AppHelpView(nav: nav))
        let w = NSWindow(contentViewController: host)
        w.title = String(localized: "\(AppVariant.name) Help")
        w.setContentSize(NSSize(width: 900, height: 680))
        w.styleMask.insert(.resizable)
        w.setFrameAutosaveName("AppHelp")
        let c = NSWindowController(window: w)
        controller = c
        c.showWindow(nil)
    }
}

final class HelpNavigation: ObservableObject {
    @Published var section: HelpSection? = .overview
    @Published var search = ""
}

enum HelpSection: Hashable {
    case overview, open, view, filter, find, edit, columns, profile, duplicates, compare, tables, sql, schema, pseudonyms, wikidata, ai, recipes, automation, save, privacy, shortcuts
    case grelBasics, grel(GRELCategory), grelTemplates

    static let app: [HelpSection] = [.overview, .open, .view, .filter, .find, .edit, .columns, .profile,
                                     .duplicates, .compare, .tables, .sql, .schema, .pseudonyms]
        + (AppVariant.hasWikidata ? [.wikidata] : []) + [.ai, .recipes, .automation, .save, .privacy, .shortcuts]
    /// GREL categories in the help — the Wikidata functions only in CSVandMe+ (they work offline
    /// without it too, but are just clutter there).
    static let grelCategories = GRELCategory.allCases.filter { AppVariant.hasWikidata || $0 != .wikidata }
    static let grelSections: [HelpSection] = [.grelBasics] + grelCategories.map { .grel($0) } + [.grelTemplates]

    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .open: String(localized: "Open & Import")
        case .view: String(localized: "View & Sort")
        case .filter: String(localized: "Filter")
        case .find: String(localized: "Find & Replace")
        case .edit: String(localized: "Edit")
        case .columns: String(localized: "Columns")
        case .profile: String(localized: "Column Profile")
        case .duplicates: String(localized: "Duplicates")
        case .compare: String(localized: "Compare Files")
        case .tables: String(localized: "Several Tables")
        case .sql: String(localized: "SQL")
        case .schema: String(localized: "Check Against Schema")
        case .pseudonyms: String(localized: "IDs Instead of Personal Data")
        case .wikidata: String(localized: "Wikidata & QuickStatements")
        case .ai: String(localized: "AI Instruction")
        case .recipes: String(localized: "History & Recipes")
        case .automation: String(localized: "Automation")
        case .save: String(localized: "Save & Export")
        case .privacy: String(localized: "Privacy")
        case .shortcuts: String(localized: "Keyboard Shortcuts")
        case .grelBasics: String(localized: "GREL Basics")
        case .grel(let c): c.title
        case .grelTemplates: String(localized: "GREL Templates")
        }
    }

    var icon: String {
        switch self {
        case .overview: "house"
        case .open: "folder"
        case .view: "arrow.up.arrow.down"
        case .filter: "line.3.horizontal.decrease.circle"
        case .find: "magnifyingglass"
        case .edit: "pencil"
        case .columns: "rectangle.split.3x1"
        case .profile: "chart.bar.doc.horizontal"
        case .duplicates: "square.on.square"
        case .compare: "arrow.left.arrow.right.square"
        case .tables: "tablecells.badge.ellipsis"
        case .sql: "cylinder.split.1x2"
        case .schema: "checklist"
        case .pseudonyms: "person.badge.key"
        case .wikidata: "globe"
        case .ai: "apple.intelligence"
        case .recipes: "list.bullet.rectangle"
        case .automation: "gearshape.2"
        case .save: "square.and.arrow.down"
        case .privacy: "hand.raised"
        case .shortcuts: "keyboard"
        case .grelBasics: "function"
        case .grelTemplates: "wand.and.stars"
        case .grel(let c):
            switch c {
            case .text: "textformat"
            case .split: "scissors"
            case .search: "text.magnifyingglass"
            case .number: "number"
            case .date: "calendar"
            case .array: "list.bullet"
            case .logic: "arrow.triangle.branch"
            case .convert: "arrow.left.arrow.right"
            case .wikidata: "globe"
            }
        }
    }
}

/// Building block of a help text.
enum HelpBlock {
    case p(String)
    case h(String)
    case code(String)
    case bullets([String])
    case keys([(String, String)])
    /// Example: title and steps
    case example(String, [String])

    var text: String {
        switch self {
        case .p(let s), .h(let s), .code(let s): s
        case .bullets(let b): b.joined(separator: " ")
        case .keys(let k): k.map { $0.0 + " " + $0.1 }.joined(separator: " ")
        case .example(let t, let s): t + " " + s.joined(separator: " ")
        }
    }
}

struct AppHelpView: View {
    @ObservedObject var nav: HelpNavigation

    var body: some View {
        NavigationSplitView {
            List(selection: $nav.section) {
                Section(AppVariant.name) {
                    ForEach(HelpSection.app, id: \.self) { s in Label(s.title, systemImage: s.icon).tag(s) }
                }
                Section("GREL Expressions") {
                    ForEach(HelpSection.grelSections, id: \.self) { s in Label(s.title, systemImage: s.icon).tag(s) }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if nav.search.isEmpty {
                        page(nav.section ?? .overview)
                    } else {
                        searchResults
                    }
                }
                .padding(24)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
        .searchable(text: $nav.search, placement: .toolbar, prompt: "Search Help")
    }

    @ViewBuilder private func page(_ s: HelpSection) -> some View {
        Text(s.title).font(.largeTitle.bold()).padding(.bottom, 4)
        switch s {
        case .grel(let c): functionList(GRELLibrary.docs.filter { $0.category == c })
        case .grelTemplates: templates
        default: ForEach(Array((HelpContent.pages[s] ?? []).enumerated()), id: \.offset) { _, b in block(b) }
        }
    }

    private var searchResults: some View {
        let q = nav.search
        let pages = (HelpSection.app + [.grelBasics]).filter { s in
            s.title.localizedCaseInsensitiveContains(q)
                || (HelpContent.pages[s] ?? []).contains { $0.text.localizedCaseInsensitiveContains(q) }
        }
        let fns = GRELLibrary.docs.filter {
            HelpSection.grelCategories.contains($0.category)
                && ($0.name.localizedCaseInsensitiveContains(q) || $0.localizedSummary.localizedCaseInsensitiveContains(q))
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Search “\(q)”").font(.title.bold())
            if pages.isEmpty && fns.isEmpty { Text("Nothing found.").foregroundStyle(.secondary) }
            if !pages.isEmpty {
                Text("Topics").font(.headline)
                ForEach(pages, id: \.self) { s in
                    Button { nav.search = ""; nav.section = s } label: { Label(s.title, systemImage: s.icon) }
                        .buttonStyle(.link)
                }
            }
            if !fns.isEmpty {
                Text("GREL Functions").font(.headline).padding(.top, 6)
                functionList(fns)
            }
        }
    }

    @ViewBuilder private func block(_ b: HelpBlock) -> some View {
        switch b {
        case .p(let s):
            Text(LocalizedStringKey(s)).fixedSize(horizontal: false, vertical: true)
        case .h(let s):
            Text(s).font(.title3.bold()).padding(.top, 10)
        case .code(let s):
            Text(s)
                .font(.system(.callout, design: .monospaced))
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                        Text(LocalizedStringKey(i)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .keys(let pairs):
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                ForEach(Array(pairs.enumerated()), id: \.offset) { _, p in
                    GridRow {
                        Text(p.0).font(.system(.body, design: .monospaced)).frame(minWidth: 90, alignment: .leading)
                        Text(p.1)
                    }
                }
            }
        case .example(let title, let steps):
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: "lightbulb").font(.headline)
                ForEach(Array(steps.enumerated()), id: \.offset) { i, st in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                        Text(LocalizedStringKey(st)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.08)))
        }
    }

    private func functionList(_ docs: [GRELFunctionDoc]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(docs) { d in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(d.localizedSignature).font(.system(.body, design: .monospaced).bold())
                        if d.isExtension {
                            Text("CSVandMe")
                                .font(.caption2)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                                .help("Extension — not available in OpenRefine")
                        }
                    }
                    Text(d.localizedSummary).fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(d.localizedExample).font(.system(.callout, design: .monospaced))
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                        Text(d.localizedResult).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .textBackgroundColor)))
                }
                Divider()
            }
        }
    }

    private var templates: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Insert with one click in the “Transform Column (GREL)” window under “Templates”.")
                .foregroundStyle(.secondary)
            ForEach(GRELTemplate.all, id: \.group) { g in
                Text(g.group).font(.headline).padding(.top, 6)
                ForEach(g.items) { t in
                    HStack(alignment: .firstTextBaseline) {
                        Text(t.title).frame(width: 280, alignment: .leading)
                        Text(t.expression).font(.system(.callout, design: .monospaced))
                    }
                }
            }
        }
    }
}

/// Help texts, one set per UI language (`Help/HelpContent+en/de/fr/es.swift`).
/// Markdown (**bold**, `code`) works in paragraphs, bullets and example steps.
enum HelpContent {
    static var pages: [HelpSection: [HelpBlock]] {
        switch UILanguage.current {
        case .en: english
        case .de: german
        case .fr: french
        case .es: spanish
        }
    }

    #if WIKIDATA
    private static let english = englishCommon.merging([.wikidata: wikidataPageEN]) { $1 }
    private static let german = germanCommon.merging([.wikidata: wikidataPageDE]) { $1 }
    private static let french = frenchCommon.merging([.wikidata: wikidataPageFR]) { $1 }
    private static let spanish = spanishCommon.merging([.wikidata: wikidataPageES]) { $1 }
    #else
    private static let english = englishCommon
    private static let german = germanCommon
    private static let french = frenchCommon
    private static let spanish = spanishCommon
    #endif
}
