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
/// The Mac shows a served page as a `--url` page, which gets no `agterm` bridge, so the page posts its value to its
/// own token instead (`PageServer`) and then closes itself. The value answers that page's result on this origin and
/// is kept by page id, past its token and its session, because the result is read after both may be gone.
public final class HeadlessPages: @unchecked Sendable {
    public static let limit = 64

    public enum Submission: Equatable, Sendable {
        case recorded
        /// No such token, or the Mac has not answered its open yet.
        case unknownPage
        case alreadySubmitted
    }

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
        var submitted = false
        /// How often the page sent and its last snapshot, kept with the entry so the page's own end drops it.
        var sent: (count: Int, last: String)?
        /// What the host pushed to the page, kept with the entry for the same reason.
        var inbox = PageInbox()
        /// A result answer that is not `pending` ended the page: it takes no push and has no inbox.
        var ended = false

        /// Whether the page still takes pushes and answers pulls.
        var open: Bool { page != nil && !submitted && !ended }
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var submissions: [String: String] = [:]
    private var submissionOrder: [String] = []
    private var drafts: [String: String] = [:]
    private var draftOrder: [String] = []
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
        // a submitted or ended page has closed itself or is closing, so it goes before one still waiting for its answer
        if entries.count >= Self.limit,
           let oldest = entries.filter({ $0.value.submitted || $0.value.ended }).min(by: { $0.value.order < $1.value.order })
            ?? entries.min(by: { $0.value.order < $1.value.order }) {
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
    public func bind(token: String, page: String) {
        lock.lock()
        entries[token]?.page = page
        lock.unlock()
    }

    /// Records the value the page published under `token` submitted. Only the first submit counts.
    public func submit(token: String, value: String) -> Submission {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[token], let page = entry.page else { return .unknownPage }
        guard !entry.submitted, submissions[page] == nil else { return .alreadySubmitted }
        entries[token]?.submitted = true
        submissions[page] = value
        drafts[page] = nil
        draftOrder.removeAll { $0 == page }
        entries[token]?.sent = nil
        entries[token]?.inbox = PageInbox()
        submissionOrder.append(page)
        if submissionOrder.count > Self.limit { submissions[submissionOrder.removeFirst()] = nil }
        return .recorded
    }

    /// Keeps the value the page published under `token` has typed so far, until it submits; an empty value drops it.
    /// The Mac answers a closed page as dismissed, and the result here then carries this draft.
    public func draft(token: String, value: String) -> Submission {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[token], let page = entry.page else { return .unknownPage }
        guard !entry.submitted, submissions[page] == nil else { return .alreadySubmitted }
        draftOrder.removeAll { $0 == page }
        guard !value.isEmpty else {
            drafts[page] = nil
            return .recorded
        }
        drafts[page] = value
        draftOrder.append(page)
        if draftOrder.count > Self.limit { drafts[draftOrder.removeFirst()] = nil }
        return .recorded
    }

    /// Keeps the notes snapshot the page published under `token` sent and counts it, until it submits; an empty value
    /// is a real snapshot. The Mac never sees it, so a `pending` result here carries it.
    public func send(token: String, value: String) -> Submission {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[token], let page = entry.page else { return .unknownPage }
        guard !entry.submitted, submissions[page] == nil else { return .alreadySubmitted }
        entries[token]?.sent = ((entry.sent?.count ?? 0) + 1, value)
        return .recorded
    }

    /// How often a page sent here and its last snapshot, nil when it sent none, ended or its token is gone.
    public func sent(page: String) -> (count: Int, last: String)? {
        lock.lock()
        defer { lock.unlock() }
        return entries.values.first { $0.page == page }?.sent
    }

    /// Ends a page once its result is no longer pending: drops its sends and its inbox, and a later push or pull
    /// answers no such page.
    public func markEnded(page: String) {
        lock.lock()
        defer { lock.unlock() }
        for (token, entry) in entries where entry.page == page {
            entries[token]?.sent = nil
            entries[token]?.inbox = PageInbox()
            entries[token]?.ended = true
        }
    }

    /// Queues `value` in the inbox of the open page the Mac named `page`, and answers its seq.
    public func push(page: String, value: String) -> Result<Int, PageInboxFailure> {
        lock.lock()
        defer { lock.unlock() }
        guard let (token, found) = entries.first(where: { $0.value.page == page && $0.value.open }) else {
            return .failure(.unknownPage)
        }
        var entry = found
        let pushed = entry.inbox.push(value)
        entries[token] = entry
        return pushed
    }

    /// The inbox after `after` of the open page published under `token`, the page's own `GET .agterm/pull`; nil for an
    /// unknown, unbound or ended page.
    public func pull(token: String, after: Int) -> ControlPageInbox? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[token], entry.open else { return nil }
        return entry.inbox.pull(after: after)
    }

    /// The inbox after `after` of the open page the Mac named `page`, the CLI's `pull --page`; nil when there is none.
    public func pull(page: String, after: Int) -> ControlPageInbox? {
        lock.lock()
        defer { lock.unlock() }
        return entries.values.first { $0.page == page && $0.open }?.inbox.pull(after: after)
    }

    /// The draft a page kept here, nil when it kept none or submitted.
    public func draftValue(page: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return drafts[page]
    }

    /// The value a page submitted here, nil when it did not.
    public func submittedValue(page: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return submissions[page]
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
