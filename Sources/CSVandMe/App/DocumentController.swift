import AppKit

/// Marks XLSX/ODS/XML/JSON as imported after opening (see CSVDocument). Must be created before
/// `NSApplication.shared` so it becomes the shared controller.
final class DocumentController: NSDocumentController {
    override func makeDocument(withContentsOf url: URL, ofType typeName: String) throws -> NSDocument {
        let doc = try super.makeDocument(withContentsOf: url, ofType: typeName)
        (doc as? CSVDocument)?.didOpen(from: url)
        return doc
    }
}
