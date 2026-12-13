import AppKit
import CMCore

/// Watches the document's file for changes by other programs (a log that grows, a script that
/// rewrites the export). A dispatch source on the file descriptor reports writes; files replaced by
/// an atomic save (rename) are watched again under the same path. Events are debounced.
final class FileWatcher {
    private let url: URL
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private let onChange: () -> Void

    init(url: URL, onChange: @escaping () -> Void) {
        self.url = url
        self.onChange = onChange
        arm()
    }

    deinit { stop() }

    func stop() {
        pending?.cancel()
        source?.cancel()
        source = nil
    }

    private func arm() {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            // replaced or moved: try again shortly (an atomic save takes a moment)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.source == nil else { return }
                if FileManager.default.fileExists(atPath: self.url.path) { self.arm() }
            }
            return
        }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .rename, .delete],
                                                          queue: .main)
        s.setEventHandler { [weak self] in
            guard let self, let s = self.source else { return }
            let replaced = !s.data.intersection([.rename, .delete]).isEmpty
            if replaced {
                s.cancel()
                self.source = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.arm() }
            }
            self.schedule()
        }
        s.setCancelHandler { close(fd) }
        source = s
        s.resume()
    }

    private func schedule() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.onChange() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
}

extension CSVDocument {
    /// Starts watching a file that is saved in place (text files); imported files are not watched.
    func startWatching() {
        fileWatcher?.stop()
        fileWatcher = nil
        guard let url = fileURL else { return }
        fileWatcher = FileWatcher(url: url) { [weak self] in self?.fileChangedOnDisk() }
    }

    private func diskModificationDate() -> Date? {
        guard let url = fileURL else { return nil }
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// Our own saves change the date to `fileModificationDate` — only other changes count.
    func fileChangedOnDisk() {
        guard let disk = diskModificationDate(), let mine = fileModificationDate, disk > mine.addingTimeInterval(0.5) else { return }
        if isDocumentEdited || isIndexing {
            state.changedOnDisk = true
        } else {
            reloadFromDisk()
        }
    }

    /// Reads the file again (“Reload” in the status bar, automatically when unchanged here). With
    /// “Follow End of File” the table scrolls to the last row.
    @objc func reloadFromDisk() {
        guard let url = fileURL, let type = fileType else { return }
        let follow = followsFile
        do {
            try revert(toContentsOf: url, ofType: type)
            state.changedOnDisk = false
            if follow { grid?.scrollToEnd() }
        } catch {
            presentError(error)
        }
    }

    @objc func csvReloadFromDisk(_ sender: Any?) {
        guard isDocumentEdited, let window = windowControllers.first?.window else { reloadFromDisk(); return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Reload the file?")
        alert.informativeText = String(localized: "The file was changed by another program. Reloading discards your changes in this window.")
        alert.addButton(withTitle: String(localized: "Reload"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] resp in
            if resp == .alertFirstButtonReturn { self?.reloadFromDisk() }
        }
    }

    @objc func csvFollowFile(_ sender: Any?) {
        followsFile.toggle()
        if followsFile { grid?.scrollToEnd() }
    }
}
