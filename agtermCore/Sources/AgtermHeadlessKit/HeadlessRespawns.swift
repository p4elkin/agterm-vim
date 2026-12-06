import agtermCore
import Foundation

/// The program overlays opened with `--respawn`, which open again for the next presenter when their link drops.
///
/// A sleeping Mac loses both its presentation stream and the job's ssh; the helper sees the hangup and cancels the
/// program. A close on the Mac also ends in a cancel, but that Mac reports its close with `overlayClosed` under the
/// generation the job was handed to, which a lost link cannot: the hub drops that generation once it goes stale, and
/// a reconnect gets a new one. So a cancel is a lost link unless the job's own presenter reported the close, in either
/// order. A program's own exit or a close asked of this origin ends it for good.
struct OverlayRespawns {
    struct Slot: Hashable {
        let session: UUID
        let pane: OverlayPane?
    }

    struct Entry: Equatable {
        let job: String
        let options: ControlSessionOverlayOpenOptions
        /// The presenter the job was handed to, recorded when it ends.
        var owner: Int?
        var viewerClosed = false
    }

    private var armed: [String: (slot: Slot, entry: Entry)] = [:]
    private var lost: [Slot: Entry] = [:]

    mutating func arm(job: String, session: UUID, options: ControlSessionOverlayOpenOptions) {
        let slot = Slot(session: session, pane: options.pane)
        lost[slot] = nil
        armed[job] = (slot, Entry(job: job, options: options))
    }

    /// The presenter `sender` closed its surface for `job`, whose live slot was handed to `owner` (nil once it ended).
    mutating func viewerClosed(job: String, sender: Int, owner: Int?) {
        if owner == sender, armed[job] != nil { armed[job]?.entry.viewerClosed = true }
        if let found = lost.first(where: { $0.value.job == job && $0.value.owner == sender }) { lost[found.key] = nil }
    }

    /// A close asked of this origin: nothing on the slot opens again.
    mutating func forget(session: UUID, pane: OverlayPane?) {
        let slot = Slot(session: session, pane: pane)
        armed = armed.filter { $0.value.slot != slot }
        lost[slot] = nil
    }

    /// Drops every job of a closed session, armed or waiting.
    mutating func forget(session: UUID) {
        armed = armed.filter { $0.value.slot.session != session }
        lost = lost.filter { $0.key.session != session }
    }

    var isEmpty: Bool { armed.isEmpty && lost.isEmpty }

    /// Records how an armed job ended; true when it lost its link and waits to open again.
    mutating func finished(_ job: OverlayJob) -> Bool {
        guard var (slot, entry) = armed.removeValue(forKey: job.id), !entry.viewerClosed,
              case .finished(let outcome) = job.state else { return false }
        switch outcome {
        case .canceled, .unknown:
            entry.owner = job.owner
            lost[slot] = entry
            return true
        case .exited, .launchFailed:
            return false
        }
    }

    /// Takes the jobs of `session` that wait to open again out of the book.
    mutating func take(session: UUID) -> [Entry] {
        let slots = lost.keys.filter { $0.session == session }.sorted { ($0.pane?.rawValue ?? "") < ($1.pane?.rawValue ?? "") }
        return slots.compactMap { lost.removeValue(forKey: $0) }
    }

    /// Puts back a job that could not open again for want of a presenter.
    mutating func park(_ entry: Entry, session: UUID) {
        lost[Slot(session: session, pane: entry.options.pane)] = entry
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
        let result = store.openRemoteOverlay(session.id, options: options, context: context, requireFollower: false)
        guard case .opened(let job) = result else { return result }
        scheduleOverlayJobExpiry(after: OverlayJobs.launchWindow)
        if options.respawn { respawns.arm(job: job, session: session.id, options: options) }
        return result
    }

    /// A job that lost its link opens again at once when a newer presenter holds the session. While the one it was
    /// handed to still holds it, that presenter's own close may be on its way, so the job waits for the next one.
    func overlayJobFinished(_ job: OverlayJob) {
        guard respawns.finished(job), let presenter = hub.presenter(of: job.session), presenter != job.owner else { return }
        reopenLostOverlays(session: job.session)
    }

    func reopenLostOverlays(session id: UUID) {
        let entries = respawns.take(session: id)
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
