import CMCore
import SwiftUI

/// Result of the structure check made while indexing (`StructureReport`): field counts that differ
/// from the header row, an unclosed quote, mixed line endings, NUL bytes.
struct StructureView: View {
    let report: StructureReport
    /// Number of data rows that can be shown (deviating rows + the row with the open quote).
    let affectedRows: Int
    /// Rows with more fields than the header, and the column titles to merge into.
    var tooManyRows = 0
    var columnTitles: [String] = []
    var onShowRows: (() -> Void)?
    var onMerge: ((Int) -> Void)?
    var onClose: (() -> Void)?
    @State private var mergeColumn = 0

    private func n(_ v: Int) -> String { v.formatted() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(report.hasIssues ? "Structure problems found" : "No structure problems found",
                  systemImage: report.hasIssues ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(report.hasIssues ? .orange : .green)

            VStack(alignment: .leading, spacing: 6) {
                if report.checksFields {
                    if report.deviatingCount > 0 {
                        Text("\(n(report.deviatingCount)) rows have a different number of fields than the header row (\(n(report.expectedFields))).")
                        Text(distribution).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("All rows have \(n(report.expectedFields)) fields, like the header row.")
                    }
                } else {
                    Text("Field counts are not checked with “Merge delimiters” or fixed width.")
                        .foregroundStyle(.secondary)
                }
                if let r = report.unclosedQuoteRecord {
                    Text("A quote opened in line \(n(r + 1)) is never closed — that line swallows the rest of the file. Check the string delimiter in the import options (⌥⌘I).")
                }
                if report.mixedLineEndings {
                    Text("Mixed line endings: \(n(report.lf)) × LF, \(n(report.crlf)) × CRLF, \(n(report.cr)) × CR.")
                    Text("Saving writes the same line ending everywhere (choose it in “Save As…”).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if report.nulBytes > 0 {
                    Text("\(n(report.nulBytes)) NUL bytes — the file may be binary or use another character set.")
                }
                if report.blankLines > 0 {
                    Text("\(n(report.blankLines)) blank lines (ignored by the check).")
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            if tooManyRows > 0, onMerge != nil, !columnTitles.isEmpty {
                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(n(tooManyRows)) rows have too many fields — usually a separator inside a value that wasn't quoted. Merge the extra fields back into one column:")
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Picker("Column:", selection: $mergeColumn) {
                                ForEach(Array(columnTitles.enumerated()), id: \.offset) { Text($0.element).tag($0.offset) }
                            }
                            .frame(width: 260)
                            Button("Merge") { onMerge?(mergeColumn) }
                        }
                    }
                    .padding(4)
                }
            }

            HStack {
                if affectedRows > 0, let onShowRows {
                    Button("Show Affected Rows (\(n(affectedRows)))", action: onShowRows)
                }
                Spacer()
                if let onClose {
                    Button("Done", action: onClose).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
        .frame(width: 420)
    }

    /// “199 × 30 fields · 1 × 20 fields” — most frequent first.
    private var distribution: String {
        report.fieldCounts.sorted { $0.value > $1.value }.prefix(6).map { count, rows in
            String(localized: "\(n(rows)) × \(n(count)) fields")
        }.joined(separator: " · ")
    }
}
