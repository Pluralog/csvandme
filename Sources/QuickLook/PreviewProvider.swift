import CMCore
import Foundation
import QuickLookUI
import UniformTypeIdentifiers

/// Quick Look (space bar in the Finder) for CSV/TSV: the first rows as a table, with the detected
/// dialect — separator, character set and header row as csv|and|me would open the file.
@objc(CSVPreviewProvider)
final class CSVPreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let html = try TablePreview.html(for: request.fileURL)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 900, height: 600)) { _ in
            Data(html.utf8)
        }
    }
}
