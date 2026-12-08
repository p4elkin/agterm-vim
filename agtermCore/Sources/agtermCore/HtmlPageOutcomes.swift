import Foundation

/// ControlHtmlPageOutcomeState is where a page stands as a selector: still open, answered, or closed without one.
public enum ControlHtmlPageOutcomeState: String, Codable, Sendable, CaseIterable {
    case pending
    case submitted
    case dismissed
}

/// ControlHtmlPageOutcome is the wire payload of `session.overlay.result --page`; `value` is the submitted answer,
/// which may be empty, or on a dismissed page the draft it last kept. A pending page that sent its notes carries
/// how many sends there were and the last one; both are absent before the first send.
public struct ControlHtmlPageOutcome: Codable, Sendable, Equatable {
    public let pageID: String
    public let outcome: ControlHtmlPageOutcomeState
    public let value: String?
    public let sends: Int?
    public let sent: String?

    public init(pageID: String, outcome: ControlHtmlPageOutcomeState, value: String? = nil, sends: Int? = nil, sent: String? = nil) {
        self.pageID = pageID
        self.outcome = outcome
        self.value = value
        self.sends = sends
        self.sent = sent
    }
}

/// HtmlPageOutcomes records how each HTML page ended, keyed by page id rather than by slot, so a caller
/// blocked on a page reads the answer after the page, its session or its window are gone. Open pages bound
/// the pending set; finished outcomes keep the most recent `retainedLimit`.
@MainActor
public final class HtmlPageOutcomes {
    public static let shared = HtmlPageOutcomes()
    static let retainedLimit = 32

    private var pending: Set<UUID> = []
    private var drafts: [UUID: String] = [:]
    private var sends: [UUID: (count: Int, last: String)] = [:]
    private var inboxes: [UUID: PageInbox] = [:]
    /// replicas are this Mac's ids for pages another Mac or a server opened, whose inbox is that origin's.
    private var replicas: Set<UUID> = []
    /// bridgeless are pages with no control bridge (a URL, picture, document or other file), which nothing can read
    /// an inbox from; a page a headless origin serves opens here as a URL, and its inbox is on that origin.
    private var bridgeless: Set<UUID> = []
    private var finished: [(id: UUID, outcome: ControlHtmlPageOutcome)] = []

    init() {}

    /// register waits for page `id`'s outcome; a `replica` is this Mac's id for a page another Mac or a server opened,
    /// and only a `bridged` page keeps an inbox.
    func register(_ id: UUID, replica: Bool = false, bridged: Bool = true) {
        pending.insert(id)
        if replica { replicas.insert(id) }
        if !bridged { bridgeless.insert(id) }
    }

    /// hasInbox is whether pending page `id` keeps an inbox here: neither a replica nor a page without a bridge.
    private func hasInbox(_ id: UUID) -> Bool {
        !replicas.contains(id) && !bridgeless.contains(id)
    }

    /// inboxFailure is why page `id`'s inbox cannot be used here, nil when it can or the page is not waiting.
    func inboxFailure(_ id: UUID) -> PageInboxFailure? {
        guard pending.contains(id) else { return nil }
        if replicas.contains(id) { return .replica }
        return bridgeless.contains(id) ? .noBridge : nil
    }

    /// submit answers a pending page; false when it is not waiting, so the first answer stands.
    @discardableResult func submit(_ id: UUID, value: String) -> Bool {
        finish(id, ControlHtmlPageOutcome(pageID: id.uuidString, outcome: .submitted, value: value))
    }

    /// draft keeps `value` for a pending page until it ends, so a close does not lose what was typed; an empty value
    /// drops it. False when the page is not waiting.
    @discardableResult func draft(_ id: UUID, value: String) -> Bool {
        guard pending.contains(id) else { return false }
        drafts[id] = value.isEmpty ? nil : value
        return true
    }

    /// send keeps `value` as a pending page's last sent snapshot and counts it; an empty value is a real snapshot.
    /// False when the page is not waiting.
    @discardableResult func send(_ id: UUID, value: String) -> Bool {
        guard pending.contains(id) else { return false }
        sends[id] = ((sends[id]?.count ?? 0) + 1, value)
        return true
    }

    /// push queues `value` in a pending page's inbox and answers its seq; refused when the page is not waiting.
    @discardableResult func push(_ id: UUID, value: String) -> Result<Int, PageInboxFailure> {
        guard pending.contains(id) else { return .failure(.unknownPage) }
        if let failure = inboxFailure(id) { return .failure(failure) }
        return inboxes[id, default: PageInbox()].push(value)
    }

    /// pull reads a pending page's inbox after `after`, nil when the page is not waiting or keeps no inbox here.
    func pull(_ id: UUID, after: Int) -> ControlPageInbox? {
        guard pending.contains(id), hasInbox(id) else { return nil }
        return (inboxes[id] ?? PageInbox()).pull(after: after)
    }

    /// pushResponse is the `session.overlay.push` reply for page `id`: the page and the value's seq.
    func pushResponse(for id: UUID, value: String) -> ControlResponse {
        switch push(id, value: value) {
        case .failure(let failure): return ControlResponse(ok: false, error: failure.message)
        case .success(let seq):
            var result = ControlResult(pageID: id.uuidString)
            result.seq = seq
            return ControlResponse(ok: true, result: result)
        }
    }

    /// pullResponse is the `session.overlay.pull --page` reply for page `id`.
    func pullResponse(for id: UUID, after: Int) -> ControlResponse {
        switch inboxFailure(id) {
        case .replica: return ControlResponse(ok: false, error: OverlayHtmlError.replicaPull)
        case .noBridge: return ControlResponse(ok: false, error: OverlayHtmlError.pullNoBridge)
        default: break
        }
        guard let inbox = pull(id, after: after) else { return ControlResponse(ok: false, error: OverlayHtmlError.unknownPage) }
        var result = ControlResult()
        result.pageInbox = inbox
        return ControlResponse(ok: true, result: result)
    }

    func dismiss(_ id: UUID, draft: String? = nil) {
        _ = finish(id, ControlHtmlPageOutcome(pageID: id.uuidString, outcome: .dismissed, value: draft ?? drafts[id]))
    }

    /// settle answers pending page `id` the way another Mac answered the page it shows: submitted with that value,
    /// otherwise dismissed with the draft that Mac kept.
    public func settle(_ id: UUID, like outcome: ControlHtmlPageOutcome?) {
        if outcome?.outcome == .submitted, let value = outcome?.value {
            submit(id, value: value)
        } else {
            dismiss(id, draft: outcome?.value)
        }
    }

    public func outcome(for id: UUID) -> ControlHtmlPageOutcome? {
        if pending.contains(id) {
            return ControlHtmlPageOutcome(pageID: id.uuidString, outcome: .pending, sends: sends[id]?.count, sent: sends[id]?.last)
        }
        return finished.last { $0.id == id }?.outcome
    }

    /// response is the `session.overlay.result --page` reply for page `id`.
    func response(for id: UUID) -> ControlResponse {
        guard let outcome = outcome(for: id) else { return ControlResponse(ok: false, error: OverlayHtmlError.unknownPage) }
        return ControlResponse(ok: true, result: ControlResult(pageOutcome: outcome))
    }

    private func finish(_ id: UUID, _ outcome: ControlHtmlPageOutcome) -> Bool {
        guard pending.remove(id) != nil else { return false }
        drafts[id] = nil
        sends[id] = nil
        inboxes[id] = nil
        replicas.remove(id)
        bridgeless.remove(id)
        finished.append((id, outcome))
        if finished.count > Self.retainedLimit { finished.removeFirst(finished.count - Self.retainedLimit) }
        return true
    }
}
