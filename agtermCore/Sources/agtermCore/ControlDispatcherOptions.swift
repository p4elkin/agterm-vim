public struct ControlSessionTypeOptions: Equatable, Sendable {
    public let text: String
    public let select: Bool
    /// The parsed pane, nil for the main one. The dispatcher owns the spelling, so the role and position
    /// aliases the CLI accepts resolve here rather than being matched again in the host.
    public let pane: StatusPane?
    public let paneID: String?

    public init(text: String, select: Bool, pane: StatusPane?, paneID: String? = nil) {
        self.text = text
        self.select = select
        self.pane = pane
        self.paneID = paneID
    }
}

public struct ControlSessionOverlayOpenOptions: Equatable, Sendable {
    public let command: String
    public let cwd: String?
    public let wait: Bool
    /// respawn opens the program again for the next presenter after its link drops; only a headless origin acts on it.
    public var respawn = false
    public let sizePercent: Int?
    /// points overrides `sizePercent` per axis; the dispatcher refuses it without a percent.
    public let points: OverlayPointSize
    public let backgroundColor: String?
    public let follow: Bool
    /// The pane to cover, nil for the session-wide overlay. A pane overlay is always full, so this and
    /// `sizePercent` are mutually exclusive (rejected in the dispatcher).
    public var pane: OverlayPane?
    /// The two-phase resolved re-send (see `ControlArgs.resolved`): true only on `agtermctl`'s second,
    /// already-wrapped request. The host must skip the redirect decision and open plainly when this is true.
    public let resolved: Bool
    /// page is the file or web page to show instead of running `command`, which is then empty, as is `cwd`.
    public let page: HtmlSource?
    public let navigation: Bool
    public let javascript: Bool
    public let acceptFiles: Bool
    public let fileDrops: Bool
    public let chromeless: Bool
    public let persistent: Bool
    public let browse: Bool
    public let rebased: Bool
    public let rebasedDiff: RebasedDiff?
    public let rebasedView: RebasedView?
    public let rebasedProject: String?
    public let rebasedOnClose: String?
    public let esc: PageEscape?
    /// clicked marks a page opened by a terminal click (`HtmlOverlay.clicked`); the dispatcher never sets it.
    public let clicked: Bool
    /// imagePixels is the probed size of an image page, which travels with it when the presenting Mac shows it.
    /// The app sets it from its probe and the dispatcher never does; an image page without it is never handed over.
    public let imagePixels: ImagePixels?
    /// textLog makes a text page a log page (`--tail`, `--follow-file`).
    public let textLog: TextLog?
    /// forwardedTo is the token of the viewer whose click asked for this page: it opens on that Mac or not at all, and
    /// replaces a hidden clicked page there. The app sets it and the dispatcher never does.
    public let forwardedTo: Int?
    public var forwarded: Bool { forwardedTo != nil }
    /// markdownLinks is a markdown page's link grant, computed by the app from the file; the dispatcher never sets it.
    public let markdownLinks: MarkdownLinkGrant?

    public init(command: String, cwd: String?, wait: Bool, sizePercent: Int?, backgroundColor: String?,
                follow: Bool = false, pane: OverlayPane? = nil, resolved: Bool = false, page: HtmlSource? = nil,
                navigation: Bool = false, javascript: Bool = false, acceptFiles: Bool = false, fileDrops: Bool = false,
                chromeless: Bool = false, persistent: Bool = false, browse: Bool = false, esc: PageEscape? = nil, rebased: Bool = false, rebasedDiff: RebasedDiff? = nil,
                rebasedView: RebasedView? = nil, rebasedProject: String? = nil, rebasedOnClose: String? = nil,
                points: OverlayPointSize = OverlayPointSize(), clicked: Bool = false, imagePixels: ImagePixels? = nil,
                textLog: TextLog? = nil, forwardedTo: Int? = nil, markdownLinks: MarkdownLinkGrant? = nil) {
        self.markdownLinks = markdownLinks
        self.textLog = textLog
        self.forwardedTo = forwardedTo
        self.clicked = clicked
        self.imagePixels = imagePixels
        self.command = command
        self.cwd = cwd
        self.wait = wait
        self.sizePercent = sizePercent
        self.points = points
        self.backgroundColor = backgroundColor
        self.follow = follow
        self.pane = pane
        self.resolved = resolved
        self.page = page
        self.navigation = navigation
        self.javascript = javascript
        self.acceptFiles = acceptFiles
        self.fileDrops = fileDrops
        self.chromeless = chromeless
        self.persistent = persistent
        self.browse = browse
        self.rebased = rebased
        self.rebasedDiff = rebasedDiff
        self.rebasedView = rebasedView
        self.rebasedProject = rebasedProject
        self.rebasedOnClose = rebasedOnClose
        self.esc = esc
    }

    /// with returns these options carrying an image page's probed size.
    public func with(imagePixels: ImagePixels) -> ControlSessionOverlayOpenOptions {
        ControlSessionOverlayOpenOptions(command: command, cwd: cwd, wait: wait, sizePercent: sizePercent,
                                         backgroundColor: backgroundColor, follow: follow, pane: pane, resolved: resolved,
                                         page: page, navigation: navigation, javascript: javascript, acceptFiles: acceptFiles,
                                         chromeless: chromeless, persistent: persistent, browse: browse, rebased: rebased,
                                         rebasedDiff: rebasedDiff, rebasedView: rebasedView, rebasedProject: rebasedProject,
                                         rebasedOnClose: rebasedOnClose, points: points, clicked: clicked,
                                         imagePixels: imagePixels, textLog: textLog, forwardedTo: forwardedTo,
                                         markdownLinks: markdownLinks)
    }

    /// with returns these options carrying a markdown page's link grant, nil when its links stay text.
    public func with(markdownLinks: MarkdownLinkGrant?) -> ControlSessionOverlayOpenOptions {
        ControlSessionOverlayOpenOptions(command: command, cwd: cwd, wait: wait, sizePercent: sizePercent,
                                         backgroundColor: backgroundColor, follow: follow, pane: pane, resolved: resolved,
                                         page: page, navigation: navigation, javascript: javascript, acceptFiles: acceptFiles,
                                         chromeless: chromeless, persistent: persistent, browse: browse, rebased: rebased,
                                         rebasedDiff: rebasedDiff, rebasedView: rebasedView, rebasedProject: rebasedProject,
                                         rebasedOnClose: rebasedOnClose, points: points, clicked: clicked,
                                         imagePixels: imagePixels, textLog: textLog, forwardedTo: forwardedTo,
                                         markdownLinks: markdownLinks)
    }
}

public struct ControlSessionBackgroundOptions: Equatable, Sendable {
    public let watermark: BackgroundWatermark?
    /// pane selects the override to write; nil writes the session default.
    public let pane: StatusPane?

    public init(watermark: BackgroundWatermark?, pane: StatusPane? = nil) {
        self.watermark = watermark
        self.pane = pane
    }
}

public struct ControlSessionTextOptions: Equatable, Sendable {
    /// The parsed pane, nil for the on-screen one. `paneID` still overrides it when the token resolves.
    public let pane: StatusPane?
    public let paneID: String?
    public let all: Bool
    public let lines: Int?

    public init(pane: StatusPane?, paneID: String? = nil, all: Bool, lines: Int?) {
        self.pane = pane
        self.paneID = paneID
        self.all = all
        self.lines = lines
    }
}

/// `session.overlay.text`'s inputs. `pane` is an `OverlayPane` rather than `ControlSessionTextOptions`'
/// `StatusPane`: the overlay family takes only `left`/`right`, `scratch` having no pane to cover. Both are
/// parsed by the dispatcher, so the host never re-parses a vocabulary it could widen by accident.
public struct ControlSessionOverlayTextOptions: Equatable, Sendable {
    public let pane: OverlayPane?
    public let all: Bool
    public let lines: Int?

    public init(pane: OverlayPane?, all: Bool, lines: Int?) {
        self.pane = pane
        self.all = all
        self.lines = lines
    }
}

/// `session.split --command`'s inputs: the command the new pane runs and whether the pane holds on the
/// press-any-key prompt after it exits. One value rather than two parameters, which would take the
/// command-carrying overload over the five-parameter convention; a wait without a command is rejected
/// before this value exists, so a present value always carries one.
public struct ControlSplitCommand: Equatable, Sendable {
    public let command: String
    public let wait: Bool

    public init(command: String, wait: Bool = false) {
        self.command = command
        self.wait = wait
    }
}

/// ControlSessionRestartOptions is the parsed `session.restart` payload. At least one of `pane` and
/// `paneID` is set; the host resolves them against the live slots.
public struct ControlSessionRestartOptions: Equatable, Sendable {
    /// maxCommandBytes bounds the shell line in UTF-8 bytes. It travels in the new shell's argv, inside
    /// the session host's 64 KiB creation frame beside the pane's environment.
    public static let maxCommandBytes = 4096

    /// command is the shell line to run; nil replays the pane's foreground program instead.
    public let command: String?
    public let pane: StatusPane?
    public let paneID: String?

    public init(command: String?, pane: StatusPane?, paneID: String? = nil) {
        self.command = command
        self.pane = pane
        self.paneID = paneID
    }
}

/// ControlRestartReceipt is what a successful `session.restart` proves: the pane's shell was replaced.
/// The pids are the daemon leaders, the pane's root shells, not the program the caller's line starts.
public struct ControlRestartReceipt: Codable, Equatable, Sendable {
    public let paneID: String
    /// oldPid is nil when the pane had no shell to replace: an ended agterm-server row started again.
    public let oldPid: Int32?
    public let newPid: Int32
    /// replayedArgv is the foreground program a restart without a command asked the new shell to run;
    /// nil when the caller supplied the line. It is what was requested, not proof the program started.
    public let replayedArgv: [String]?

    public init(paneID: String, oldPid: Int32?, newPid: Int32, replayedArgv: [String]? = nil) {
        self.paneID = paneID
        self.oldPid = oldPid
        self.newPid = newPid
        self.replayedArgv = replayedArgv
    }
}
