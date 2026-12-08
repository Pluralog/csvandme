import AppKit

/// Markiert XLSX/ODS/XML/JSON nach dem Öffnen als importiert (siehe CSVDocument).
/// Muss vor `NSApplication.shared` erzeugt werden, damit es der geteilte
/// Controller wird.
final class DocumentController: NSDocumentController {
    override func makeDocument(withContentsOf url: URL, ofType typeName: String) throws -> NSDocument {
        let doc = try super.makeDocument(withContentsOf: url, ofType: typeName)
        (doc as? CSVDocument)?.didOpen(from: url)
        return doc
    }
}
