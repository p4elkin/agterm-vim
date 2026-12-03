import agtermCore
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// The `--html` pages this origin serves to a presenting Mac, each folder under its own random token. The page
/// server's threads read it, so every access takes the lock.
///
/// The Mac shows a served page as a `--url` page, which gets no `agterm` bridge, so the page ends itself by
/// posting to its own token instead (`PageServer`): a submit is recorded here and answers that page's result on
/// this origin, and either ending calls `onEnded` to close the page on the Mac.
public final class HeadlessPages: @unchecked Sendable {
    public static let limit = 64

    /// The page a token's open produced on the Mac, and where it was opened.
    public struct Binding: Equatable, Sendable {
        public let page: String
        public let pane: String?
        public let session: UUID
    }

    public enum Ending: Equatable, Sendable {
        case ended
        /// No such token, or the Mac has not answered its open yet.
        case unknownPage
        case alreadyEnded
    }

    /// Called off the lock, on the caller's thread, once per page that ends here. Set before the server starts.
    public var onEnded: (@Sendable (Binding) -> Void)?

    public enum Publication: Equatable, Sendable {
        /// `path` is the file under the served root, `/`-separated and not encoded.
        case published(token: String, path: String)
        case refused(String)
    }

    private struct Entry {
        let root: String
        let session: UUID
        let order: Int
        var page: String?
        var pane: String?
        var ended = false
        var submitted: String?
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var published = 0
    private let home: String

    public init(home: String = NSHomeDirectory()) {
        self.home = home
    }

    /// Serves `file`'s folder, or `grantRoot` when given, by the rule the Mac applies to a local `--html` page.
    public func publish(file: String, grantRoot: String?, session: UUID) -> Publication {
        if let error = HtmlOverlay.grantError(file: file, grantRoot: grantRoot, home: home) { return .refused(error) }
        guard let realFile = Self.realPath(file), Self.isRegularFile(realFile) else {
            return .refused("html file not found: \(file)")
        }
        let root = grantRoot ?? (file as NSString).deletingLastPathComponent
        guard let realRoot = Self.realPath(root), let path = Self.relative(realFile, under: realRoot) else {
            return .refused("html file is outside cwd")
        }
        let token = UUID().uuidString.lowercased()
        lock.lock()
        defer { lock.unlock() }
        if entries.count >= Self.limit, let oldest = entries.min(by: { $0.value.order < $1.value.order }) {
            entries[oldest.key] = nil
        }
        published += 1
        entries[token] = Entry(root: realRoot, session: session, order: published)
        return .published(token: token, path: path)
    }

    /// The file a request path names: `/<token>/<path>`, percent-decoded, resolved with symlinks and still inside
    /// the token's root. Nil for anything else.
    public func file(forPath requestPath: String) -> String? {
        let bare = String(requestPath.prefix { $0 != "?" && $0 != "#" })
        let parts = bare.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].isEmpty else { return nil }
        let rest = parts[1].split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard rest.count == 2, let path = String(rest[1]).removingPercentEncoding, !path.isEmpty else { return nil }
        lock.lock()
        let root = entries[String(rest[0])]?.root
        lock.unlock()
        guard let root, let real = Self.realPath(root + "/" + path), Self.isRegularFile(real),
              Self.relative(real, under: root) != nil else { return nil }
        return real
    }

    /// Records the page id the Mac gave the open that published `token`.
    public func bind(token: String, page: String, pane: String?) {
        lock.lock()
        entries[token]?.page = page
        entries[token]?.pane = pane
        lock.unlock()
    }

    /// Ends the page published under `token`: a submit with its value, or a close with none. Only the first
    /// ending counts.
    public func end(token: String, submitting value: String?) -> Ending {
        lock.lock()
        guard let entry = entries[token], let page = entry.page else {
            lock.unlock()
            return .unknownPage
        }
        guard !entry.ended else {
            lock.unlock()
            return .alreadyEnded
        }
        entries[token]?.ended = true
        entries[token]?.submitted = value
        let callback = onEnded
        lock.unlock()
        callback?(Binding(page: page, pane: entry.pane, session: entry.session))
        return .ended
    }

    /// The value a page submitted here, nil when it did not.
    public func submittedValue(page: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return entries.values.first { $0.page == page }?.submitted
    }

    public func forget(token: String) {
        lock.lock()
        entries[token] = nil
        lock.unlock()
    }

    public func forget(session: UUID) {
        lock.lock()
        entries = entries.filter { $0.value.session != session }
        lock.unlock()
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func isRegularFile(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// `path` below `root` by whole components, nil when it is not strictly inside.
    static func relative(_ path: String, under root: String) -> String? {
        let rootParts = root.split(separator: "/")
        let parts = path.split(separator: "/")
        guard parts.count > rootParts.count, parts.starts(with: rootParts) else { return nil }
        return parts.dropFirst(rootParts.count).joined(separator: "/")
    }
}
