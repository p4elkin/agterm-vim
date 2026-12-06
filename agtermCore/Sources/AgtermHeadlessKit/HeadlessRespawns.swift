import agtermCore
import Foundation

/// The program overlays opened with `--respawn`, which open again for the next presenter when their link drops.
///
/// A sleeping Mac loses both its presentation stream and the job's ssh; the helper sees the hangup and cancels the
/// program. A close on the Mac also ends in a cancel, but that Mac reports its close with `overlayClosed` under the
/// generation the job was handed to, which a lost link cannot: the hub drops that generation once it goes stale, and
/// a reconnect gets a new one. So a cancel is a lost link unless the job's own presenter reported the close, in either
/// order. A close this origin sent to a presenter giving up the role hands the job on, its echo notwithstanding.
/// A program's own exit or a close asked of this origin ends it for good.
struct OverlayRespawns {
    struct Slot: Hashable {
        let session: UUID
        let pane: OverlayPane?
    }

    struct Entry: Equatable {
        let job: String
        var options: ControlSessionOverlayOpenOptions
        /// The presenter the job was handed to, recorded when it ends.
        var owner: Int?
        var viewerClosed = false
        /// This origin closed it on a presenter giving up the role, so that presenter's `overlayClosed` is an echo.
        var handedOn = false
    }

    private var armed: [String: (slot: Slot, entry: Entry)] = [:]
    private var lost: [Slot: Entry] = [:]

    mutating func arm(job: String, session: UUID, options: ControlSessionOverlayOpenOptions) {
        armed[job] = (Slot(session: session, pane: options.pane), Entry(job: job, options: options))
    }

    mutating func handOn(job: String) { armed[job]?.entry.handedOn = true }

    /// The presenter `sender` closed its surface for `job`, whose live slot was handed to `owner` (nil once it ended).
    mutating func viewerClosed(job: String, sender: Int, owner: Int?) {
        if owner == sender, armed[job]?.entry.handedOn == false { armed[job]?.entry.viewerClosed = true }
        if let found = lost.first(where: { $0.value.job == job && $0.value.owner == sender && !$0.value.handedOn }) {
            lost[found.key] = nil
        }
    }

    /// A close on the slot: nothing kept for it opens again.
    mutating func forget(session: UUID, pane: OverlayPane?) {
        let slot = Slot(session: session, pane: pane)
        armed = armed.filter { $0.value.slot != slot }
        lost[slot] = nil
    }

    /// The armed jobs on `slot`.
    func armedJobs(on slot: Slot) -> Set<String> { Set(armed.filter { $0.value.slot == slot }.keys) }

    mutating func disarm(_ jobs: Set<String>) {
        for job in jobs { armed[job] = nil }
    }

    /// Drops every job of a closed session, armed or waiting.
    mutating func forget(session: UUID) {
        armed = armed.filter { $0.value.slot.session != session }
        lost = lost.filter { $0.key.session != session }
    }

    /// The primary pane closed and the split took its place.
    mutating func promoteRight(session: UUID) {
        forget(session: session, pane: .left)
        movePanes(of: session) { _ in .left }
    }

    mutating func swapPanes(session: UUID) {
        movePanes(of: session) { $0 == .left ? .right : .left }
    }

    private mutating func movePanes(of session: UUID, _ move: (OverlayPane) -> OverlayPane) {
        for (job, value) in armed where value.slot.session == session {
            guard let pane = value.slot.pane.map(move) else { continue }
            var entry = value.entry
            entry.options.pane = pane
            armed[job] = (Slot(session: session, pane: pane), entry)
        }
        let moving = lost.filter { $0.key.session == session && $0.key.pane != nil }
        for slot in moving.keys { lost[slot] = nil }
        for (slot, var entry) in moving {
            guard let pane = slot.pane.map(move) else { continue }
            entry.options.pane = pane
            lost[Slot(session: session, pane: pane)] = entry
        }
    }

    var isEmpty: Bool { armed.isEmpty && lost.isEmpty }

    /// Records how an armed job ended; its slot, which a swap may have moved, when it lost its link and waits to open
    /// again, and whether this origin had handed it on.
    mutating func finished(_ job: OverlayJob) -> (slot: Slot, handedOn: Bool)? {
        guard var (slot, entry) = armed.removeValue(forKey: job.id), !entry.viewerClosed,
              case .finished(let outcome) = job.state else { return nil }
        switch outcome {
        case .canceled, .unknown:
            entry.owner = job.owner
            lost[slot] = entry
            return (slot, entry.handedOn)
        case .exited, .launchFailed:
            return nil
        }
    }

    /// Takes the jobs of `session` that wait to open again out of the book.
    mutating func take(session: UUID) -> [Entry] {
        let slots = lost.keys.filter { $0.session == session }.sorted { ($0.pane?.rawValue ?? "") < ($1.pane?.rawValue ?? "") }
        return slots.compactMap { lost.removeValue(forKey: $0) }
    }

    mutating func take(_ slot: Slot) -> [Entry] { lost.removeValue(forKey: slot).map { [$0] } ?? [] }

    /// Puts a waiting job back after an open that did not happen; a job that came to wait on the slot meanwhile stays.
    mutating func park(_ entry: Entry, session: UUID) {
        let slot = Slot(session: session, pane: entry.options.pane)
        if lost[slot] == nil { lost[slot] = entry }
    }

    func isWaiting(session: UUID, pane: OverlayPane?) -> Bool { lost[Slot(session: session, pane: pane)] != nil }
}

extension Headless {
    /// Opens a program overlay on `session`, armed to open again after a lost link when `options.respawn` says so.
    func openProgramOverlay(_ session: Session, in store: AppStore, options: ControlSessionOverlayOpenOptions) -> RemoteOverlayOpen {
        let stored = session.effectiveCwd
        let context = OverlayLaunchContext(command: options.command,
                                           cwd: options.cwd ?? (stored.isEmpty ? NSHomeDirectory() : stored),
                                           sessionEnvironment: overlayEnvironment(for: session, in: store))
        // the open replaces what waits on the slot before its request goes out: a presenter that request stalls hands
        // the role on, and the next one would otherwise reopen the replaced job
        let slot = OverlayRespawns.Slot(session: session.id, pane: options.pane)
        let waiting = respawns.take(slot)
        let replaced = respawns.armedJobs(on: slot)
        let result = store.openRemoteOverlay(session.id, options: options, context: context, requireFollower: false)
        guard case .opened(let job) = result else {
            for entry in waiting { respawns.park(entry, session: session.id) }
            return result
        }
        scheduleOverlayJobExpiry(after: OverlayJobs.launchWindow)
        // a job armed while the request went out is not one this open replaced
        respawns.disarm(replaced)
        guard options.respawn else { return result }
        respawns.arm(job: job, session: session.id, options: options)
        // the request can drop a stalled presenter, which cancels the job before it was armed
        if let ended = overlayJobs.job(job), case .finished = ended.state { overlayJobFinished(ended) }
        return result
    }

    /// A job that lost its link opens again at once when a newer presenter holds the session. While the one it was
    /// handed to still holds it, that presenter's own close may be on its way, so the job waits for the next one; a job
    /// this origin closed on that presenter has no close to wait for, so it opens on it once it holds the role again.
    /// Only its own slot opens: a job waiting on another slot may still be waiting for the current presenter's close.
    func overlayJobFinished(_ job: OverlayJob) {
        guard let (slot, handedOn) = respawns.finished(job), let presenter = hub.presenter(of: job.session),
              handedOn || presenter != job.owner else { return }
        reopen(respawns.take(slot), session: job.session)
    }

    /// Whether this origin holds a program overlay job on the slot: one with a slot, or a `--respawn` job waiting there.
    func holdsOverlayJob(session: Session, pane: OverlayPane?) -> Bool {
        session.remoteOverlays.slot(pane) != nil || respawns.isWaiting(session: session.id, pane: pane)
    }

    /// A page or a Rebased view opened on the slot replaces the job waiting there, taken before the forward as a program
    /// open's is and put back when the open fails.
    func replacingWaitingJob(session: UUID?, pane: OverlayPane?, _ open: () async -> ControlResponse) async -> ControlResponse {
        guard let session else { return await open() }
        let waiting = respawns.take(OverlayRespawns.Slot(session: session, pane: pane))
        let response = await open()
        // a session closed during the forward keeps nothing
        if !response.ok, resolve(session.uuidString) != nil {
            for entry in waiting { respawns.park(entry, session: session) }
        }
        return response
    }

    func reopenLostOverlays(session id: UUID) {
        reopen(respawns.take(session: id), session: id)
    }

    private func reopen(_ entries: [OverlayRespawns.Entry], session id: UUID) {
        guard !entries.isEmpty, let (store, session) = resolve(id.uuidString) else { return }
        for entry in entries where openProgramOverlay(session, in: store, options: entry.options) == .notPresented {
            respawns.park(entry, session: id)
        }
    }

    /// The presenter `sender` reported closing its surface for `job`.
    func overlaySurfaceClosed(_ job: String, session: Session, from sender: Int) {
        respawns.viewerClosed(job: job, sender: sender, owner: session.remoteOverlays.slot(job: job)?.owner)
    }
}
