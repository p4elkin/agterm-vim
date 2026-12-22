/// Where a request made on a headless origin is answered. The origin routes by it and a Mac re-checks it before
/// running a forwarded request, so it is the one allowlist. No `default`: a new command fails the build until classified.
public enum ForwardPolicy {
    public enum Kind: Equatable, Sendable {
        case served
        case forwarded
        /// Decided per request by `route(_:holdsJob:)`: the overlay family.
        case routed
        case refused(String)
    }

    public enum Route: Equatable, Sendable {
        case served
        /// A program overlay the origin books and the presenter runs over ssh.
        case job
        case forwarded
        case refused(String)
    }

    public static func kind(of command: Command) -> Kind {
        switch command {
        case .tree, .eventsRead, .version, .windowList, .zmxTree, .zmxPresent, .zmxList,
             .notify, .sessionStatus, .sessionContext, .sessionSeen, .sessionNew, .sessionMark,
             .sessionClose, .sessionRename, .zmxKill, .sessionSplit, .sessionSplitClose, .sessionSwap, .sessionText, .sessionType,
             .sessionHudOpen, .sessionHudUpdate, .sessionHudClose, .askOpen, .askResult, .askCancel, .zmxNew,
             .sessionOverlayJobRun, .sessionTerminate,
             // the origin keeps a served page's inbox: webrev on a headless row only pushes to a page it serves, and the
             // Mac shows it as a --url page, which keeps no inbox
             .sessionOverlayPush, .sessionOverlayPull:
            return .served
        case .sessionOverlayReload, .sessionOverlayNavigate, .sessionOverlaySubmit, .sessionOverlayDraft, .sessionOverlaySend,
             .sessionOverlayCopy, .sessionOverlayText,
             .pickOpen, .pickResult, .pickCancel,
             .sessionFlag, .sessionTint, .sessionInfo, .sessionProgress, .sessionSelect, .sessionReveal, .sessionFocus, .sessionBackground,
             .sessionCopy, .sessionPaste, .sessionPasteText, .sessionSelectAll, .sessionSearch,
             .sessionBookmarkAdd, .sessionBookmarkList, .sessionBookmarkGo, .sessionBookmarkRemove,
             .sessionRebasedShow, .sessionRebasedToggle,
             .sessionOverlayHide, .sessionOverlayShow, .sessionOverlayToggle, .sessionOverlayFollow, .sessionOverlaySearch,
             .sessionOverlayChanges, .sessionOverlayWrap, .sessionOverlayFiles, .sessionOverlayExpand:
            return .forwarded
        case .sessionOverlayOpen, .sessionOverlayClose, .sessionOverlayResize, .sessionOverlayResult, .zmxAttach:
            return .routed
        case .windowNew, .windowSelect, .windowGo, .windowClose, .windowRename, .windowDelete,
             .windowResize, .windowMove, .windowZoom, .windowFullscreen, .windowMinimize,
             .workspaceNew, .workspaceRename, .workspaceDelete, .workspaceSelect, .workspaceGo,
             .workspaceMove, .workspaceFocus, .workspaceFilter, .workspaceCollapse, .workspaceExpand, .workspaceFlag,
             .sidebar, .sidebarMode, .sidebarFlaggedLayout, .sidebarDensity, .sidebarWorkspaceWeight, .sidebarExpand, .sidebarCollapse,
             .sidebarPanelOpen, .sidebarPanelClose, .sidebarPanelReload, .sidebarPanelCollapse, .sidebarPanelExpand,
             .sidebarProjectionSet, .sidebarProjectionShow, .sidebarProjectionDelete,
             .sidebarParked, .sidebarWidth, .normalMode, .themeSet, .themeList,
             .fontInc, .fontDec, .fontReset, .keymapReload, .keymapList, .keymapRun, .keymapRunPane, .configReload,
             .quick, .quickType, .quickText, .dashboard, .debugAppearance,
             .sessionGo, .sessionMove, .sessionDuplicate, .sessionPark, .sessionSnooze, .sessionUnsnooze, .sessionSleep, .sessionWake, .sessionResize, .workspaceTint,
             .sessionCollapse, .sessionExpand, .sessionCompanionNew, .sessionCompanionPage, .sessionPage, .sessionCompanionDuplicate,
             .sessionCompanionConvert, .recentList, .recentOpen, .recentClear,
             .windowRemoteOpen, .windowRemoteDismiss, .windowRemoteReconnect, .sessionReconnect, .sessionDetach, .sessionReattach, .workspaceDetach, .workspaceReattach,
             .sessionUndo, .sessionCompanionMove, .sessionCompanionPromote, .updateCheck:
            return .refused("no windows or UI")
        // agterm-server's catalog stream; this origin has no catalog, so no phone lists its sessions or answers its questions
        case .catalogSubscribe, .catalogOp, .sessionCloseChecked, .askAgent, .questionAnswer, .questionPresence:
            return .refused("an agterm-server feature")
        // a forwarded scratch would open a login shell on the Mac; the message bus addresses realized surfaces
        case .surfaceZoom, .surfaceCursor, .sessionScratch, .sessionLead, .msgSend, .msgRead, .msgAck:
            return .refused("no terminal surface")
        case .sessionPairing, .overlayRedirectToggle, .hooksReload, .hooksList, .sessionRestore, .sessionRestart,
             .restoreClear, .restoreCapture, .restoreMode, .zmxPrune, .zmxReset, .zmxScreen, .browserClear, .browserLinks,
             .rebasedMirrorList, .rebasedMirrorPrune, .sessionOverlayPageServe, .sessionCompanionPageAttach,
             .zmxAttachGroup, .zmxKillPane, .sessionRemoteNew, .remoteList, .insert, .sessionOverlayPage:
            return .refused("a Mac feature")
        }
    }

    /// `holdsJob` says whether the origin holds a program overlay job on the addressed pane; a Mac passes false.
    public static func route(_ request: ControlRequest, holdsJob: Bool) -> Route {
        switch kind(of: request.cmd) {
        case .served where request.cmd == .sessionType && request.args?.select == true:
            return .refused("it has no selection")
        case .served: return .served
        case .forwarded: return .forwarded
        case .refused(let reason): return .refused(reason)
        case .routed:
            switch request.cmd {
            // the page is a file the Mac would read from its own disk
            case .sessionOverlayOpen where request.args?.html != nil:
                return .refused("an --html page is a file on the origin; use --url")
            // the presenting Mac mirrors the origin's repository (`RebasedMirror`)
            case .sessionOverlayOpen where request.args?.rebased == true: return .forwarded
            case .sessionOverlayOpen: return request.args?.url == nil ? .job : .forwarded
            // the Mac would answer a program poll with its ssh helper's status
            case .sessionOverlayResult: return request.args?.page == nil ? .served : .forwarded
            case .sessionOverlayClose where request.args?.overlay != nil: return .forwarded
            case .sessionOverlayClose, .sessionOverlayResize: return holdsJob ? .served : .forwarded
            // `--beside`: the Mac presenting the target row attaches the session after it; no Mac call from the origin
            case .zmxAttach: return request.args?.attach == nil ? .refused("a Mac feature") : .forwarded
            default: return .refused("not routed")
            }
        }
    }
}
