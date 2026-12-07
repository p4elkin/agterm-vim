import agtermCore
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// The headless origin's model: its window library, its daemons, and the presentation hub its stores feed.
@MainActor
public final class Headless {
    let config: HeadlessConfig
    let library: WindowLibrary
    let runner: any ZmxRunning
    static let programVersion = "headless"
    static let commandTimeout: TimeInterval = 5
    let hub = PresentationHub(staleTimeout: 30)
    lazy var forwarder = HeadlessForwarder(hub: hub)
    let pages = HeadlessPages()
    lazy var pageServer: PageServer? = config.pageHost.map { PageServer(pages: pages, host: $0, port: config.pagePort) }
    let overlayJobs: OverlayJobs
    let shellLookup: () -> String?
    let streams: any HeadlessStreams
    var jobLinks: [String: OverlayJobLink] = [:]
    /// Cancels that reached a claimed job before its connection was adopted.
    var pendingJobCancels: Set<String> = []
    var respawns = OverlayRespawns()
    /// Each daemon's login shell, by daemon name, from `DaemonWatcher`'s last listing.
    var daemonLeaders: [String: Int32] = [:]
    let procRoot: String
    /// Read on every use, so an edited `statusReset` or `badgeReset` applies without a restart; nothing else in it is used.
    let settings: SettingsStore

    public init(config: HeadlessConfig, runner: (any ZmxRunning)? = nil, shellLookup: (() -> String?)? = nil,
                overlayClock: @escaping () -> Date = Date.init, procRoot: String = "/proc",
                streams makeStreams: (WindowLibrary, PresentationHub) -> any HeadlessStreams) {
        self.config = config
        self.procRoot = procRoot
        settings = SettingsStore(directory: URL(fileURLWithPath: config.stateDirectory))
        overlayJobs = OverlayJobs(now: overlayClock)
        self.shellLookup = shellLookup ?? { Self.passwordDatabaseShell() }
        self.runner = runner ?? ProcessZmxRunner(executable: config.zmxExecutable, zmxDirectory: config.zmxDirectory)
        try? FileManager.default.createDirectory(atPath: config.zmxDirectory, withIntermediateDirectories: true)
        library = WindowLibrary(directory: URL(fileURLWithPath: config.stateDirectory))
        streams = makeStreams(library, hub)
        for entry in library.windows {
            guard let store = library.store(for: entry.id) else { continue }
            store.presentationHub = hub
            store.overlayJobs = overlayJobs
            store.workspaces.flatMap(\.sessions).forEach(attachSurfaces)
        }
        overlayJobs.onFinished = { [weak self] job in
            self?.pendingJobCancels.remove(job.id)
            self?.library.store(forSession: job.session)?.finishRemoteOverlay(job)
            self?.overlayJobFinished(job)
        }
        attachAskPresentation()
        attachSeenPresentation()
        attachRenamePresentation()
    }

    /// A viewer that sends `status.clear` sends `seen` on every pane focus too, so only an older one's `seen` also
    /// runs the selection reset.
    private func attachSeenPresentation() {
        hub.onSeen = { [weak self] id, sender in
            guard let self, let store = library.store(forSession: id) else { return }
            store.clearUnseen(id)
            guard !hub.supports(PresentationHub.statusClearKind, owner: sender) else { return }
            store.applyPresenterClear(PresentationStatusClear(reason: .select), forSession: id,
                                      reset: settings.load().effectiveStatusReset)
        }
    }

    private func attachRenamePresentation() {
        hub.onRename = { [weak self] id, name in
            guard let self, let (store, session) = resolve(id.uuidString),
                  store.renameFromViewer(session.id, to: name) else { return }
            persist(store)
        }
    }

    private func attachAskPresentation() {
        let library = library
        let settings = settings
        // chained, as agterm-server's own is: the registry is process-wide and another owner may resolve first
        let earlier = AskRegistry.shared.resolveOwner
        AskRegistry.shared.resolveOwner = { [weak library] owner in
            guard case .session(let id, let window) = owner, let store = library?.store(for: window) else { return earlier(owner) }
            return store.session(withID: id)?.askPending
        }
        hub.onPresenterChanged = { [weak self] id in
            guard let store = self?.library.store(forSession: id) else { return }
            store.reofferRemoteAsk(forSession: id, includeWaiting: true)
            store.remoteOverlayPresenterLost(forSession: id)
            self?.reopenLostOverlays(session: id)
        }
        hub.onPresenterWillChange = { [weak self] id in
            self?.forwarder.presenterGone(session: id)
            guard let self, let session = self.library.store(forSession: id)?.session(withID: id),
                  let departing = hub.presenter(of: id) else { return }
            // each send names the departing presenter: one that stalls hands the role on before the loop ends. Every slot
            // is closed there, since a slot keeps the generation it was handed to and the same Mac may have reconnected
            // since; a job of the departing or a gone generation is handed on
            for slot in session.remoteOverlays.slots {
                if slot.owner.map({ $0 == departing || !hub.isConnected(owner: $0) }) == true { respawns.handOn(job: slot.job) }
                hub.send(.overlayClose(PresentationOverlayChange(job: slot.job)), toOwner: departing)
            }
            guard let ask = session.askPending, let owner = session.askRemoteOwner else { return }
            hub.send(.askDismiss(PresentationAskRef(id: ask.id, owner: owner)), toOwner: departing)
        }
        hub.onPresenterLost = { [weak self] id in
            self?.forwarder.presenterGone(session: id)
            guard let store = self?.library.store(forSession: id) else { return }
            store.session(withID: id)?.takeAskBack()
            store.remoteOverlayPresenterLost(forSession: id)
        }
        hub.onPresenterFrame = { [weak self] id, sender, body in
            if case .controlForwarded(let reply) = body { return self?.forwarder.receive(reply) ?? () }
            guard let store = self?.library.store(forSession: id) else { return }
            switch body {
            case .askResolve(let answer): store.resolveRemoteAsk(answer, forSession: id)
            case .askRejected(let ref) where store.isPresentingRemotely(ref, forSession: id):
                store.failHandback(forSession: id)
            case .overlayRejected(let change): store.rejectRemoteOverlay(change.job, forSession: id, from: sender)
            case .overlayClosed(let change):
                if let session = store.session(withID: id) { self?.overlaySurfaceClosed(change.job, session: session, from: sender) }
                store.remoteOverlaySurfaceClosed(change.job, forSession: id, from: sender)
            case .statusClear(let clear):
                store.applyPresenterClear(clear, forSession: id, reset: settings.load().effectiveStatusReset)
            case .statusSeen(let seen):
                store.applyPresenterSeen(seen, forSession: id, badgeReset: settings.load().effectiveBadgeReset)
            default: break
            }
        }
    }

    private static func passwordDatabaseShell() -> String? {
        guard let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell else { return nil }
        return String(cString: shell)
    }

    private func attachSurfaces(_ session: Session) {
        session.surface = DaemonSurface(paneIdentity: session.paneIdentity)
        if session.hasSplit, let split = session.splitPaneIdentity {
            session.splitSurface = DaemonSurface(paneIdentity: split)
        }
    }

    func notFound(_ target: String?) -> ControlResponse {
        guard let target, target != "active" else {
            return ControlResponse(ok: false, error: "a headless origin has no active session; pass --target \"$AGTERM_SESSION_ID\"")
        }
        return ControlResponse(ok: false, error: "no such session: \(target)")
    }

    /// By full id only: the spike has no `active` session to fall back on.
    func resolve(_ target: String?) -> (AppStore, Session)? {
        guard let id = target.flatMap(UUID.init(uuidString:)), let store = library.store(forSession: id),
              let session = store.session(withID: id) else { return nil }
        return (store, session)
    }

    func presentationResponse(_ target: String?) -> ControlResponse {
        guard let (_, session) = resolve(target) else { return notFound(target) }
        guard session.allPanesBackedByZmx else {
            return ControlResponse(ok: false, error: "session is not live-backed, so nothing can be attached to it")
        }
        return ControlResponse(ok: true, result: ControlResult(id: session.id.uuidString))
    }

    /// The adapter writes the ok reply before starting the presentation stream.
    func openPresentation(_ target: String?, fd: Int32) -> ControlResponse? {
        let response = presentationResponse(target)
        guard response.ok, let id = response.result?.id.flatMap(UUID.init(uuidString:)) else { return response }
        return streams.adopt(session: id, fd: fd)
    }

    var primaryStore: AppStore? { library.windows.first.flatMap { library.store(for: $0.id) } }

    func inventory(observed: [ZmxSessionRecord]) -> ControlZmxInventory {
        let walk = library.paneClaims()
        return ControlZmxInventory(
            restore: ControlRestoreStatus(configured: .live, requestedAtLaunch: .live, active: .live, unavailableReason: nil),
            result: ZmxInventory.join(observed: observed, claims: walk.claims, inventoryComplete: walk.complete),
            socketDirectory: config.zmxDirectory, endpoint: config.endpoint)
    }

    /// The same join the Mac's `localAttachableSessions` does, over a library whose panes are all daemons.
    func attachableSessions(inventory: ControlZmxInventory) -> ControlResponse {
        let windows = library.windows.compactMap { entry in
            library.store(for: entry.id).map {
                RemoteWindowProjection(id: entry.id.uuidString, name: entry.name,
                                       tree: $0.controlTree(paneForeground: { self.paneForeground($0.paneIdentity) },
                                                            splitPaneForeground: {
                                                                $0.hasSplit ? self.paneForeground($0.splitPaneIdentity) : nil
                                                            }))
            }
        }
        do {
            return ControlResponse(ok: true, result: ControlResult(
                remote: try RemoteTreeMerger.candidates(windows: windows, inventory: inventory)))
        } catch {
            return ControlResponse(ok: false, error: "the session list could not be built: \(error)")
        }
    }

    /// A session whose left pane is a fresh daemon; zmx types `/bin/sh -c command` into its login shell.
    func newSession(name: String?, command: String?, cwd: String?) -> ControlResponse {
        let requestedDirectory = cwd ?? NSHomeDirectory()
        guard !requestedDirectory.isEmpty, TerminalText.sanitized(requestedDirectory) == requestedDirectory else {
            return ControlResponse(ok: false, error: "session.new requires an existing working directory")
        }
        let directory = URL(fileURLWithPath: requestedDirectory).standardizedFileURL.path
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue else {
            return ControlResponse(ok: false, error: "session.new requires an existing working directory")
        }
        let command = command ?? "true"
        guard let store = primaryStore, let workspace = store.currentWorkspaceID ?? store.workspaces.first?.id else {
            return ControlResponse(ok: false, error: "no window")
        }
        guard let session = store.addSession(toWorkspace: workspace, cwd: directory, name: name) else {
            return ControlResponse(ok: false, error: "could not create the session")
        }
        let daemon = ZmxSupport.daemonName(for: session.paneIdentity)
        let environment = paneEnvironment(for: session, in: store, pane: .left, identity: session.paneIdentity)
        guard createDaemon(daemon, ["-d", "sh", "-c", command], environment: environment, workingDirectory: directory) else {
            // zmx may have created the daemon before failing; an unclaimed one would outlive the session
            _ = zmx(["kill", daemon, "--force"])
            store.closeSession(session.id)
            return ControlResponse(ok: false, error: "zmx could not create \(daemon)")
        }
        attachSurfaces(session)
        store.presentationHub = hub
        store.overlayJobs = overlayJobs
        store.save()
        library.saveIndex()
        return ControlResponse(ok: true, result: ControlResult(id: session.id.uuidString))
    }

    /// A program overlay's environment: the session's, with no pane, since it covers none of the daemons.
    func overlayEnvironment(for session: Session, in store: AppStore) -> [String: String] {
        config.locale.merging(paneEnvironment(for: session, in: store, pane: nil, identity: nil)) { $1 }
    }

    /// Runs the job table's expiry once `seconds` have passed, which ends whatever deadline fell in between.
    func scheduleOverlayJobExpiry(after seconds: TimeInterval) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((seconds + 0.1) * 1_000_000_000))
            self?.overlayJobs.expire()
        }
    }

    private func paneEnvironment(for session: Session, in store: AppStore, pane: StatusPane?, identity: UUID?) -> [String: String] {
        var environment = SurfaceEnvironment.session(sessionID: session.id, windowID: library.windowID(for: store),
                                                     workspaceID: store.workspace(forSession: session.id)?.id, socketPath: config.socketPath,
                                                     programVersion: Self.programVersion, pane: pane, paneToken: identity?.uuidString)
        environment["AGTERM_STATE_DIR"] = config.stateDirectory
        let shell = shellLookup()
        environment["SHELL"] = shell?.isEmpty == false ? shell : "/bin/sh"
        return environment
    }

    func splitSession(_ session: Session, in store: AppStore, mode: String?, axis: SplitAxis?, command: ControlSplitCommand?) -> ControlResponse {
        guard let mode = ControlToggleMode.parse(mode) else {
            return ControlResponse(ok: false, error: "invalid split mode: \(mode ?? "toggle")")
        }
        if command != nil {
            guard mode == .on else { return ControlResponse(ok: false, error: "--command needs mode on") }
            guard !session.hasSplit else {
                return ControlResponse(ok: false, error: "split already running; session split close first")
            }
        }
        let shown: Bool
        switch mode {
        case .on: shown = true
        case .off: shown = false
        case .toggle: shown = axis.map { !session.isSplit || session.splitAxis != $0 } ?? !session.isSplit
        }
        if shown, !session.hasSplit {
            let identity = UUID()
            let daemon = ZmxSupport.daemonName(for: identity)
            let directory = session.effectiveCwd
            let environment = paneEnvironment(for: session, in: store, pane: .right, identity: identity)
            guard createDaemon(daemon, ["-d", "sh", "-c", command?.command ?? "true"],
                                environment: environment, workingDirectory: directory) else {
                _ = zmx(["kill", daemon, "--force"])
                return ControlResponse(ok: false, error: "zmx could not create \(daemon)")
            }
            // Publish only after spawn; setSplitVisibility must keep the identity handed to the daemon.
            session.hasSplit = true
            session.splitPaneIdentity = identity
            session.splitSurface = DaemonSurface(paneIdentity: identity)
            session.initialSplitCwd = directory
            session.splitInitialCommand = command?.command
            session.splitCommandWait = command?.wait ?? false
            session.splitFocused = true
        }
        store.setSplitVisibility(session.id, shown: shown, axis: axis)
        persist(store)
        return ControlResponse(ok: true, result: ControlResult(id: session.id.uuidString))
    }

    /// Kills every pane's daemon, then closes the session. A failed kill does not keep the session: the model is
    /// the only claim on the daemon, so a survivor shows in `zmx list` as unclaimed.
    func closeSession(_ session: Session, in store: AppStore) {
        for pane in [session.paneIdentity] + [session.splitPaneIdentity].compactMap({ $0 }) {
            _ = zmx(["kill", ZmxSupport.daemonName(for: pane), "--force"])
        }
        dropSession(session.id, in: store)
        persist(store)
    }

    /// Closes the session in its store and drops what this origin keeps for it beside the store. Its respawns go
    /// first: the store's close cancels its jobs.
    private func dropSession(_ id: UUID, in store: AppStore) {
        respawns.forget(session: id)
        store.closeSession(id)
        streams.closeStreams(session: id)
        forwarder.forget(session: id)
        pages.forget(session: id)
    }

    enum PageServing: Equatable {
        case published(url: String, token: String)
        /// The file cannot be shown; the reason is the Mac's own text for a local page.
        case invalid(String)
        /// This origin cannot serve pages at all.
        case unavailable(String)
    }

    /// Publishes an `--html` page for the presenting Mac to load from this origin's page server.
    func servePage(_ file: String, grantRoot: String?, session: UUID) -> PageServing {
        guard let host = config.pageHost, let server = pageServer else {
            return .unavailable("an --html page needs AGTERM_HEADLESS_PAGE_HOST")
        }
        switch pages.publish(file: file, grantRoot: grantRoot, session: session) {
        case .refused(let reason): return .invalid(reason)
        case .published(let token, let path):
            if let failure = server.ensureListening() {
                pages.forget(token: token)
                return .unavailable("the page server is down: \(failure)")
            }
            return .published(url: PageServer.url(host: host, port: server.port, token: token, path: path), token: token)
        }
    }

    /// Kills one pane's daemon and closes that pane as its exit would; a failed kill changes nothing.
    func killPane(_ pane: ZmxPaneRole, of session: Session, in store: AppStore) -> ControlResponse {
        // a headless origin has no scratch daemon
        let identity: UUID? = switch pane {
        case .left: session.paneIdentity
        case .right: session.hasSplit ? session.splitPaneIdentity : nil
        case .scratch: nil
        }
        guard let identity else {
            return ControlResponse(ok: false, error: "no \(pane.rawValue) pane daemon for session \(session.id.uuidString)")
        }
        let daemon = ZmxSupport.daemonName(for: identity)
        guard zmx(["kill", daemon, "--force"]) != nil else {
            return ControlResponse(ok: false, error: "could not kill \(daemon)")
        }
        paneExited(pane, of: session, in: store)
        return ControlResponse(ok: true, result: ControlResult(id: session.id.uuidString, text: "killed \(daemon)",
                                                               pane: pane.rawValue))
    }

    /// Closes one pane whose daemon is gone: the split collapses, a primary with a split promotes it, and a lone
    /// primary closes the session.
    func paneExited(_ pane: ZmxPaneRole, of session: Session, in store: AppStore) {
        // the respawns move first: the store's close cancels the pane's job
        switch pane {
        case .right:
            respawns.forget(session: session.id, pane: .right)
            store.closeSplit(session.id)
        case .left where session.hasSplit:
            respawns.promoteRight(session: session.id)
            store.closePrimaryPane(session.id)
        case .left:
            dropSession(session.id, in: store)
        case .scratch:
            return
        }
        persist(store)
    }

    func persist(_ store: AppStore) {
        store.save()
        library.saveIndex()
    }

    /// One zmx invocation against this origin's own socket directory; nil when it failed.
    func createDaemon(_ name: String, _ arguments: [String], environment: [String: String], workingDirectory: String?) -> Bool {
        guard case .ok = runner.createDaemon(name, arguments: arguments, environment: environment,
                                             workingDirectory: workingDirectory, timeout: Self.commandTimeout) else { return false }
        return true
    }

    func zmx(_ arguments: [String], environment: [String: String] = [:], workingDirectory: String? = nil) -> String? {
        guard case .ok(let output) = runner.run(arguments, environment: environment, workingDirectory: workingDirectory,
                                               timeout: Self.commandTimeout) else { return nil }
        return output
    }
}
