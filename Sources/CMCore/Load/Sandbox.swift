import Foundation

/// App Sandbox helpers (the App Store variant can be signed with
/// `Resources/CSVandMe.entitlements`, see `make app SANDBOX=1`).
public enum Sandbox {
    /// True when the process runs inside the App Sandbox.
    public static let isActive = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

    /// Bookmark that grants access to `url` again after a relaunch. Inside the sandbox this
    /// must be security-scoped (entitlement `com.apple.security.files.bookmarks.app-scope`);
    /// outside it a plain bookmark is enough.
    public static func bookmark(for url: URL) -> Data? {
        try? url.bookmarkData(options: isActive ? [.withSecurityScope] : [],
                              includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// Resolves a bookmark from `bookmark(for:)` and starts accessing it. The caller must call
    /// `stopAccessingSecurityScopedResource()` on the returned URL when done (no-op outside
    /// the sandbox).
    public static func resolve(_ data: Data) -> URL? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: isActive ? [.withSecurityScope] : [],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        _ = url.startAccessingSecurityScopedResource()
        return url
    }
}
