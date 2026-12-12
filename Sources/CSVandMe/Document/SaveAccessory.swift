import AppKit
import CMCore
import UniformTypeIdentifiers

/// Accessory in the save/export panel: format + CSV options.
final class SaveAccessory: NSObject {
    private weak var panel: NSSavePanel?
    private let sourceDialect: Dialect
    private(set) var format: OutputFormat
    private(set) var dialect: Dialect
    private(set) var onlyFiltered = false

    let view = NSView()
    private let formatPopup = NSPopUpButton()
    private let separatorPopup = NSPopUpButton()
    private let encodingPopup = NSPopUpButton()
    private let lineEndingPopup = NSPopUpButton()
    private let bomCheck = NSButton(checkboxWithTitle: String(localized: "Byte Order Mark (BOM)"), target: nil, action: nil)
    private let filteredCheck = NSButton(checkboxWithTitle: String(localized: "Only filtered rows"), target: nil, action: nil)
    private var csvRows: [NSGridRow] = []

    private static let separators: [(String, UInt8)] = [
        (String(localized: "Comma ( , )"), 0x2C), (String(localized: "Semicolon ( ; )"), 0x3B), (String(localized: "Tab"), 0x09), (String(localized: "Vertical bar ( | )"), 0x7C),
    ]

    init(panel: NSSavePanel, format: OutputFormat, sourceDialect: Dialect, isFiltered: Bool) {
        self.panel = panel
        self.sourceDialect = sourceDialect
        self.format = format
        dialect = format.dialect(basedOn: sourceDialect)
        super.init()
        build(isFiltered: isFiltered)
        sync()
        panel.accessoryView = view
        panel.allowedContentTypes = [UTType(format.typeIdentifier) ?? .commaSeparatedText]
    }

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.alignment = .right
        return l
    }

    private func build(isFiltered: Bool) {
        for f in OutputFormat.allCases { formatPopup.addItem(withTitle: f.displayName) }
        formatPopup.target = self
        formatPopup.action = #selector(formatChanged)
        for (t, _) in Self.separators { separatorPopup.addItem(withTitle: t) }
        separatorPopup.target = self
        separatorPopup.action = #selector(optionsChanged)
        for e in TextEncoding.allCases { encodingPopup.addItem(withTitle: e.displayName) }
        encodingPopup.target = self
        encodingPopup.action = #selector(optionsChanged)
        for le in LineEnding.allCases { lineEndingPopup.addItem(withTitle: le.displayName) }
        lineEndingPopup.target = self
        lineEndingPopup.action = #selector(optionsChanged)
        bomCheck.target = self
        bomCheck.action = #selector(optionsChanged)
        filteredCheck.target = self
        filteredCheck.action = #selector(optionsChanged)

        var rows: [[NSView]] = [
            [label(String(localized: "Format:")), formatPopup],
            [label(String(localized: "Separator:")), separatorPopup],
            [label(String(localized: "Character set:")), encodingPopup],
            [label(String(localized: "Line ending:")), lineEndingPopup],
            [NSGridCell.emptyContentView, bomCheck],
        ]
        if isFiltered { rows.append([NSGridCell.emptyContentView, filteredCheck]) }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        csvRows = (1...4).map { grid.row(at: $0) }
        grid.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
            grid.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            grid.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 20),
        ])
    }

    /// Set the controls from format/dialect.
    private func sync() {
        formatPopup.selectItem(at: OutputFormat.allCases.firstIndex(of: format) ?? 0)
        let sep = dialect.primarySeparator
        separatorPopup.selectItem(at: Self.separators.firstIndex { $0.1 == sep } ?? 0)
        encodingPopup.selectItem(at: TextEncoding.allCases.firstIndex(of: dialect.encoding) ?? 0)
        lineEndingPopup.selectItem(at: LineEnding.allCases.firstIndex(of: dialect.lineEnding) ?? 0)
        bomCheck.state = dialect.hasBOM ? .on : .off
        bomCheck.isEnabled = dialect.encoding.supportsBOM
        for r in csvRows { r.isHidden = !format.isText }
    }

    @objc private func formatChanged() {
        format = OutputFormat.allCases[formatPopup.indexOfSelectedItem]
        dialect = format.dialect(basedOn: sourceDialect)
        sync()
        guard let panel else { return }
        panel.allowedContentTypes = [UTType(format.typeIdentifier) ?? .commaSeparatedText]
        // Endung im Namensfeld mitziehen
        let base = (panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.nameFieldStringValue = base + "." + format.fileExtension
    }

    @objc private func optionsChanged() {
        let sep = Self.separators[separatorPopup.indexOfSelectedItem].1
        dialect.mode = .separated
        dialect.tab = sep == 0x09
        dialect.comma = sep == 0x2C
        dialect.semicolon = sep == 0x3B
        dialect.space = false
        dialect.other = sep == 0x7C ? "|" : ""
        dialect.encoding = TextEncoding.allCases[encodingPopup.indexOfSelectedItem]
        dialect.lineEnding = LineEnding.allCases[lineEndingPopup.indexOfSelectedItem]
        dialect.hasBOM = bomCheck.state == .on && dialect.encoding.supportsBOM
        if dialect.quote == .none { dialect.quote = .double }
        onlyFiltered = filteredCheck.state == .on
        sync()
    }
}
