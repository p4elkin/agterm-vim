import Foundation

// MARK: - The fork's session.new, session.split and session.pairing argument checks

extension ControlDispatcher {
    /// The `session.new` argument guards, as the error text or nil when the combination is accepted. Separate
    /// from the command arm so the mutually exclusive pairs do not push `dispatchSessionCommand` over the
    /// cyclomatic-complexity limit.
    func sessionNewGuardError(_ args: ControlArgs?) -> String? {
        if args?.after != nil, args?.before != nil {
            return "use either --after or --before, not both"
        }
        // The anchor sid carries its own workspace, so placement can't also name one.
        if args?.after != nil || args?.before != nil, args?.workspace != nil || args?.workspaceName != nil {
            return "session.new takes --after/--before or a workspace, not both"
        }
        if args?.workspace != nil, args?.workspaceName != nil {
            return "use either --workspace or --workspace-name, not both"
        }
        if args?.createWorkspace == true, args?.workspaceName == nil {
            return "--create-workspace requires --workspace-name"
        }
        // --wait holds the surface after the command exits, so it is meaningless without a command.
        if args?.wait == true, args?.command == nil {
            return "--wait requires --command"
        }
        return nil
    }

    /// `session.split`, with the `--command` seed of the new pane.
    func dispatchSessionSplit(_ request: ControlRequest) -> ControlResponse {
        let args = request.args
        // The CLI enforces the same pair, but a raw socket client bypasses it, and a wait that no
        // command can answer would hold nothing.
        if args?.wait == true, args?.command == nil {
            return ControlResponse(ok: false, error: "--wait needs --command")
        }
        let axis = args?.axis.flatMap(SplitAxis.init(rawValue:))
        if let raw = args?.axis, axis == nil {
            return ControlResponse(ok: false, error: "invalid split axis: \(raw) (vertical|horizontal)")
        }
        let command = args?.command.map { ControlSplitCommand(command: $0, wait: args?.wait ?? false) }
        return actions.splitSession(request.target, window: args?.window, mode: args?.mode, axis: axis,
                                    command: command)
    }

    /// `session.pairing`: parse `mode` (`mirrors`|`viewer`) plus `host`/`name` into a
    /// `ControlOverlayPairingUpdate`. `host` missing is always rejected — there being nothing to pair or
    /// clear; an EMPTY `host` clears the field `mode` names (ignoring `name`); a non-empty `host` requires a
    /// non-empty `name` (the mirrored session's key, or the watching row's), or the request is rejected —
    /// a pairing naming a host but no session/row could never be read back into a working redirect.
    ///
    /// `cwd` is `mirrors` only and stays optional, never rejected: it is the remote session's directory, and
    /// an older mirror job sends none. Trimmed to nil like `host`, since a whitespace-only path could only
    /// ever fail later, inside the redirected `cd`, on a machine nobody is watching.
    func dispatchSessionPairing(_ request: ControlRequest) -> ControlResponse {
        let args = request.args
        guard let rawHost = args?.host else {
            return ControlResponse(ok: false, error: "session.pairing requires --host (or --clear)")
        }
        // trimmed like `name` below: a whitespace-only host would otherwise be stored and could only ever
        // fail later, at ssh time, on a machine nobody is watching.
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        switch args?.mode {
        case "mirrors":
            guard !host.isEmpty else {
                return actions.setOverlayPairing(request.target, window: args?.window, update: .clearMirrors)
            }
            guard let session = args?.name?.trimmedOrNil else {
                return ControlResponse(ok: false, error: "session.pairing mirrors requires --session")
            }
            let source = OverlayMirrorSource(host: host, session: session, cwd: args?.cwd?.trimmedOrNil)
            return actions.setOverlayPairing(request.target, window: args?.window, update: .setMirrors(source))
        case "viewer":
            guard !host.isEmpty else {
                return actions.setOverlayPairing(request.target, window: args?.window, update: .clearViewer)
            }
            guard let row = args?.name?.trimmedOrNil else {
                return ControlResponse(ok: false, error: "session.pairing viewer requires --row")
            }
            return actions.setOverlayPairing(request.target, window: args?.window,
                                             update: .setViewer(host: host, row: row))
        default:
            return ControlResponse(ok: false,
                                   error: "invalid session.pairing mode: \(args?.mode ?? "") (mirrors|viewer)")
        }
    }
}
