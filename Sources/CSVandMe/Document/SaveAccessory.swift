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
    private(set) var onlyVisibleColumns = false
    private(set) var options = CSVOptions()
    /// Formats in the popup: table formats for “Save As”, all for “Export”.
    private let formats: [OutputFormat]

    let view = NSView()
    private let formatPopup = NSPopUpButton()
    private let separatorPopup = NSPopUpButton()
    private let encodingPopup = NSPopUpButton()
    private let lineEndingPopup = NSPopUpButton()
    private let bomCheck = NSButton(checkboxWithTitle: String(localized: "Byte Order Mark (BOM)"), target: nil, action: nil)
    private let filteredCheck = NSButton(checkboxWithTitle: String(localized: "Only filtered rows"), target: nil, action: nil)
    private let visibleColumnsCheck = NSButton(checkboxWithTitle: String(localized: "Only visible columns"), target: nil, action: nil)
    private let quotingPopup = NSPopUpButton()
    private let escapePopup = NSPopUpButton()
    private let decimalPopup = NSPopUpButton()
    /// Separator (shown for text formats) and the advanced rows behind the disclosure.
    private var separatorRow: NSGridRow?
    private var advancedToggleRow: NSGridRow?
    private var advancedRows: [NSGridRow] = []
    private let advancedButton = NSButton()
    private let advancedLabel = NSTextField(labelWithString: "")
    /// Remembered between panels: most people never need the advanced options.
    private static let advancedKey = "saveShowsAdvancedOptions"
    private var showsAdvanced: Bool {
        get { UserDefaults.standard.bool(forKey: Self.advancedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.advancedKey) }
    }

    private static let separators: [(String, UInt8)] = [
        (String(localized: "Comma ( , )"), 0x2C), (String(localized: "Semicolon ( ; )"), 0x3B), (String(localized: "Tab"), 0x09), (String(localized: "Vertical bar ( | )"), 0x7C),
    ]

    init(panel: NSSavePanel, format: OutputFormat, sourceDialect: Dialect, isFiltered: Bool, hasHiddenColumns: Bool = false,
         exporting: Bool = false) {
        self.panel = panel
        self.sourceDialect = sourceDialect
        formats = exporting ? OutputFormat.allCases : OutputFormat.documentFormats
        self.format = formats.contains(format) ? format : .csv
        dialect = self.format.dialect(basedOn: sourceDialect)
        super.init()
        build(isFiltered: isFiltered, hasHiddenColumns: hasHiddenColumns, exporting: exporting)
        sync()
        panel.accessoryView = view
        panel.allowedContentTypes = [UTType(format.typeIdentifier) ?? .commaSeparatedText]
    }

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.alignment = .right
        return l
    }

    private func build(isFiltered: Bool, hasHiddenColumns: Bool, exporting: Bool) {
        for f in formats { formatPopup.addItem(withTitle: f.displayName) }
        for q in CSVOptions.Quoting.allCases { quotingPopup.addItem(withTitle: q.title) }
        for e in CSVOptions.Escape.allCases { escapePopup.addItem(withTitle: e.title) }
        for d in CSVOptions.Decimal.allCases { decimalPopup.addItem(withTitle: d.title) }
        for p in [quotingPopup, escapePopup, decimalPopup] {
            p.target = self
            p.action = #selector(optionsChanged)
        }
        visibleColumnsCheck.target = self
        visibleColumnsCheck.action = #selector(optionsChanged)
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

        advancedButton.bezelStyle = .disclosure
        advancedButton.setButtonType(.pushOnPushOff)
        advancedButton.title = ""
        advancedButton.target = self
        advancedButton.action = #selector(toggleAdvanced)
        advancedLabel.textColor = .secondaryLabelColor
        let click = NSClickGestureRecognizer(target: self, action: #selector(toggleAdvancedFromLabel))
        advancedLabel.addGestureRecognizer(click)
        let advancedStack = NSStackView(views: [advancedButton, advancedLabel])
        advancedStack.spacing = 2

        var rows: [[NSView]] = [
            [label(String(localized: "Format:")), formatPopup],
            [label(String(localized: "Separator:")), separatorPopup],
            [NSGridCell.emptyContentView, advancedStack],
            [label(String(localized: "Character set:")), encodingPopup],
            [label(String(localized: "Line ending:")), lineEndingPopup],
            [NSGridCell.emptyContentView, bomCheck],
            [label(String(localized: "Quotes:")), quotingPopup],
            [label(String(localized: "Quotes inside:")), escapePopup],
            [label(String(localized: "Decimal separator:")), decimalPopup],
        ]
        if isFiltered { rows.append([NSGridCell.emptyContentView, filteredCheck]) }
        if hasHiddenColumns && exporting { rows.append([NSGridCell.emptyContentView, visibleColumnsCheck]) }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        separatorRow = grid.row(at: 1)
        advancedToggleRow = grid.row(at: 2)
        advancedRows = (3...8).map { grid.row(at: $0) }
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
        formatPopup.selectItem(at: formats.firstIndex(of: format) ?? 0)
        quotingPopup.selectItem(at: CSVOptions.Quoting.allCases.firstIndex(of: options.quoting) ?? 0)
        escapePopup.selectItem(at: CSVOptions.Escape.allCases.firstIndex(of: options.escape) ?? 0)
        decimalPopup.selectItem(at: CSVOptions.Decimal.allCases.firstIndex(of: options.decimal) ?? 0)
        let sep = dialect.primarySeparator
        separatorPopup.selectItem(at: Self.separators.firstIndex { $0.1 == sep } ?? 0)
        encodingPopup.selectItem(at: TextEncoding.allCases.firstIndex(of: dialect.encoding) ?? 0)
        lineEndingPopup.selectItem(at: LineEnding.allCases.firstIndex(of: dialect.lineEnding) ?? 0)
        bomCheck.state = dialect.hasBOM ? .on : .off
        bomCheck.isEnabled = dialect.encoding.supportsBOM
        separatorRow?.isHidden = !format.isText
        advancedToggleRow?.isHidden = !format.isText
        for r in advancedRows { r.isHidden = !format.isText || !showsAdvanced }
        advancedButton.state = showsAdvanced ? .on : .off
        // collapsed: the current settings in one line, so nothing is hidden silently
        var summary = [dialect.encoding.shortName, dialect.lineEnding.rawValue.uppercased()]
        if dialect.hasBOM { summary.append("BOM") }
        if !options.isDefault { summary.append(String(localized: "custom quotes/decimals")) }
        advancedLabel.stringValue = showsAdvanced ? String(localized: "Advanced Options")
            : String(localized: "Advanced Options (\(summary.joined(separator: ", ")))")
    }

    @objc private func toggleAdvanced() {
        showsAdvanced = advancedButton.state == .on
        sync()
        // let the panel resize to the new accessory height
        if let panel {
            panel.accessoryView = nil
            panel.accessoryView = view
        }
    }

    @objc private func toggleAdvancedFromLabel() {
        advancedButton.state = advancedButton.state == .on ? .off : .on
        toggleAdvanced()
    }

    @objc private func formatChanged() {
        format = formats[formatPopup.indexOfSelectedItem]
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
        onlyVisibleColumns = visibleColumnsCheck.state == .on
        options = CSVOptions(quoting: CSVOptions.Quoting.allCases[quotingPopup.indexOfSelectedItem],
                             escape: CSVOptions.Escape.allCases[escapePopup.indexOfSelectedItem],
                             decimal: CSVOptions.Decimal.allCases[decimalPopup.indexOfSelectedItem])
        sync()
    }
}
