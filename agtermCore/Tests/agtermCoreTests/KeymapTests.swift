import Foundation
import Testing

@testable import agtermCore

/// A realistic `keymap.conf` holding no `|` and no multi-chord `map` — the exact shape the compatibility
/// invariant covers. It carries the paths that could drift: a bare non-arrow map, a modified arrow, keyed and
/// palette-only commands, and three conflicts whose diagnostics quote non-canonical raw spellings.
let pipeFreeKeymapFixture = """
# regression fixture: no `|` anywhere, no multi-chord map
map cmd+shift+e toggle_split
map t toggle_sidebar
map ctrl+cmd+left focus_left_pane
map cmd+w new_session

command "Deploy" cmd+shift+y ./deploy.sh
command "Open Notes" vim {AGT_SESSION_PWD}/notes.md
command "Clash" command+shift+e echo clash
command "First" control+shift+g echo one
command "Second" ctrl+shift+g echo two
"""

struct KeymapTests {
    @Test func rebasedToggleBindsThroughAMapLine() {
        let (keymap, diagnostics) = parseKeymap("map ctrl+shift+r rebased_toggle")
        #expect(diagnostics.isEmpty)
        #expect(keymap.equivalent(for: .rebasedToggle) == Chord(mods: [.control, .shift], key: "r"))
        #expect(BuiltinAction.rebasedToggle.defaultChord == nil)
    }

    @Test(arguments: ["x", "left", "space"])
    func ordinaryBareFirstChordsStillRejected(_ key: String) {
        let (commands, commandDiagnostics) = parseKeymap("command \"Run\" \(key)>x echo hello")
        #expect(commands.commands.first?.shortcut == "")
        #expect(!commandDiagnostics.isEmpty)
        let (maps, mapDiagnostics) = parseKeymap("map \(key)>x toggle_sidebar")
        #expect(maps.builtinSequences.isEmpty)
        #expect(!mapDiagnostics.isEmpty)
        let (global, globalDiagnostics) = parseKeymap("global-hotkey \(key)")
        #expect(global.globalHotkey == nil)
        #expect(!globalDiagnostics.isEmpty)
    }

    // MARK: glyphHint — the shortcut shown in the palette and toolbar tooltips

    // MARK: builtinSequences — a built-in bound to a leader sequence instead of a single menu chord

    // `equivalent` is gated on `builtinUnbound`, not on whether the action has a sequence: a `map` line
    // can carry a menu chord ALONGSIDE a sequence (`mapAlternativesSplitBetweenMenuAndMonitor`). It only
    // goes nil when the line left the action with no menu-bindable alternative at all.
    @Test func equivalentReturnsNilForASequenceOnlyBindAndLeavesOtherActionsUntouched() {
        let (keymap, diagnostics) = parseKeymap("map ctrl+space>s toggle_split")
        #expect(diagnostics.isEmpty)
        #expect(keymap.equivalent(for: .toggleSplit) == nil)
        #expect(keymap.sequences(for: .toggleSplit) == [[Chord(mods: .control, key: "space"), Chord(mods: [], key: "s")]])
        // every OTHER action still resolves normally: a sequence-only map on one action doesn't disturb the rest.
        #expect(keymap.equivalent(for: .newSession) == BuiltinAction.newSession.defaultChord)
        #expect(keymap.equivalent(for: .toggleSidebar) == BuiltinAction.toggleSidebar.defaultChord)
    }

    @Test func parseCommandPaletteOnlyShellTokenNotSwallowed() {
        // the trap: a shell line starting with a single-char token (`[`, `:`, a one-letter alias) must
        // not have that token silently bound as a shortcut.
        let (keymap, diagnostics) = parseKeymap("command \"Check\" [ -f /tmp ] && echo ok")
        #expect(keymap.commands.count == 1)
        #expect(keymap.commands[0].shortcut.isEmpty)
        #expect(keymap.commands[0].command == "[ -f /tmp ] && echo ok")
        #expect(diagnostics.count == 1)
    }

    @Test func aFileWithBadLinesKeepsTheGoodOnesAndNamesTheBad() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("keymap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try """
        global-hotkey ctrl+cmd+space
        map cmd+shift+e|ctrl+x>e toggle_split
        map cmd+k no_such_action
        command "Deploy" cmd+shift+y --error-hud --error-position top-right ./deploy.sh
        open *.log,*.txt less "$AGT_PATH"
        nonsense
        """.write(to: directory.appendingPathComponent("keymap.conf"), atomically: true, encoding: .utf8)

        let (keymap, diagnostics) = KeymapStore(configDirectory: directory).load()
        let listed = ControlKeymap.project(keymap: keymap, diagnostics: diagnostics, path: "keymap.conf")
        let read = try JSONDecoder().decode(ControlKeymap.self, from: JSONEncoder().encode(listed))

        #expect(keymap.globalHotkey != nil)
        let split = try #require(read.actions.first { $0.action == "toggle_split" })
        #expect(split.chord == "cmd+shift+e")
        #expect(split.alternates == ["ctrl+x>e"])
        #expect(read.commands.map(\.name) == ["Deploy"])
        #expect(read.openers?.count == 1)
        #expect(read.diagnostics.map(\.line) == [3, 6])
    }

    @Test func hashInsideSingleQuotedShellArgIsKept() {
        let (keymap, diagnostics) = parseKeymap("command \"Commit\" cmd+shift+c git commit -m 'fix #42'")
        #expect(diagnostics.isEmpty)
        #expect(keymap.commands.count == 1)
        #expect(keymap.commands[0].command == "git commit -m 'fix #42'")
    }

    // MARK: `map` with a leader sequence

    @Test func parseTwoChordSequenceMapBindsTheActionAndClearsItsMenuChord() {
        let (keymap, diagnostics) = parseKeymap("map ctrl+space>s toggle_split")
        #expect(diagnostics.isEmpty)
        #expect(keymap.sequences(for: .toggleSplit) == [[Chord(mods: .control, key: "space"),
                                                          Chord(mods: [], key: "s")]])
        #expect(keymap.builtinOverrides.isEmpty)
        #expect(keymap.equivalent(for: .toggleSplit) == nil)
    }

    @Test func parseThreeChordSequenceMapIsAccepted() {
        let (keymap, diagnostics) = parseKeymap("map ctrl+a>g>h new_session")
        #expect(diagnostics.isEmpty)
        #expect(keymap.sequences(for: .newSession) == [[Chord(mods: .control, key: "a"),
                                                         Chord(mods: [], key: "g"),
                                                         Chord(mods: [], key: "h")]])
    }

    @Test func parseSequenceMapWithBareArrowTailIsAccepted() {
        // the bare-arrow ban exists for always-on menu key-equivalents; a sequence installs none.
        let (keymap, diagnostics) = parseKeymap("map ctrl+a>left previous_session")
        #expect(diagnostics.isEmpty)
        #expect(keymap.sequences(for: .previousSession) == [[Chord(mods: .control, key: "a"),
                                                              Chord(mods: [], key: "left")]])
    }

    @Test func parseSequenceMapWithBareLetterTailIsAccepted() {
        let (keymap, diagnostics) = parseKeymap("map cmd+shift+e>b toggle_sidebar")
        #expect(diagnostics.isEmpty)
        #expect(keymap.sequences(for: .toggleSidebar) == [[Chord(mods: [.command, .shift], key: "e"),
                                                            Chord(mods: [], key: "b")]])
    }

    @Test func parseSequenceMapWithBareFirstChordIsRejected() {
        let (keymap, diagnostics) = parseKeymap("map space>s toggle_split")
        #expect(keymap.sequences(for: .toggleSplit).isEmpty)
        #expect(keymap.equivalent(for: .toggleSplit) == Chord(mods: [.command], key: "d"))
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].line == 1)
        #expect(diagnostics[0].message == "chord 'space>s' needs a modifier on its first key; map skipped")
    }

    @Test func parseSequenceMapWithReservedChordInTheTailIsRejected() {
        // the pane monitor consumes ctrl+1 wherever it lands, so the sequence could never complete.
        let (keymap, diagnostics) = parseKeymap("map ctrl+a>ctrl+1 toggle_split")
        #expect(keymap.sequences(for: .toggleSplit).isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].message.contains("reserved"))
    }

    @Test func parseSequenceMapStartingOnALiveMenuChordIsRejected() {
        // cmd+d is toggle_split's unmoved default: the menu would eat the key before the monitor saw it.
        // The shadowing pass only has the live chord SET, not an owner map, so it names the generic
        // "a built-in" rather than toggle_split specifically — `dropConflictingAlternatives` is the pass
        // that names the other side of a pair, and this rejection never reaches it.
        let (keymap, diagnostics) = parseKeymap("map cmd+d>s new_session")
        #expect(keymap.sequences(for: .newSession).isEmpty)
        #expect(keymap.equivalent(for: .newSession) == Chord(mods: [.command], key: "n"))
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].line == 1)
        #expect(diagnostics[0].message == "built-in 'new_session' chord 'cmd+d>s' conflicts with a built-in; keybind dropped")
    }

    @Test func parseSequenceMapMayStartOnItsOwnFreedDefaultChord() {
        // the sequence replaces toggle_split's menu equivalent, so cmd+d is free for its own leader.
        let (keymap, diagnostics) = parseKeymap("map cmd+d>s toggle_split")
        #expect(diagnostics.isEmpty)
        #expect(keymap.sequences(for: .toggleSplit) == [[Chord(mods: [.command], key: "d"),
                                                          Chord(mods: [], key: "s")]])
    }

    @Test func sequenceFreesTheChordItMovedTheActionOff() {
        let text = """
        map ctrl+space>s toggle_split
        map cmd+d new_session
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.builtinOverrides == [.newSession: Chord(mods: [.command], key: "d")])
        #expect(keymap.equivalent(for: .newSession) == Chord(mods: [.command], key: "d"))
    }

    @Test func laterSequenceReplacesAnEarlierSingleChordMapForTheSameAction() {
        let text = """
        map cmd+shift+e toggle_split
        map ctrl+space>s toggle_split
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.builtinOverrides.isEmpty)
        #expect(keymap.sequences(for: .toggleSplit) == [[Chord(mods: .control, key: "space"),
                                                          Chord(mods: [], key: "s")]])
    }

    @Test func laterSingleChordMapReplacesAnEarlierSequenceForTheSameAction() {
        let text = """
        map ctrl+space>s toggle_split
        map cmd+shift+e toggle_split
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.sequences(for: .toggleSplit).isEmpty)
        #expect(keymap.equivalent(for: .toggleSplit) == Chord(mods: [.command, .shift], key: "e"))
    }

    // the whole-conflict rule drops BOTH sides of a cross-target prefix pair, not just the later line —
    // see `aBindConflictingWithTwoOthersDropsBothOfThemInEitherLineOrder`, which pins the same rule for
    // custom commands. Neither line here offers a sibling alternative, so both binds end up fully empty.
    @Test func twoBuiltinSequencesInAPrefixRelationDropBothSides() {
        let text = """
        map ctrl+a>g toggle_split
        map ctrl+a>g>h new_session
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(keymap.sequences(for: .toggleSplit).isEmpty)
        #expect(keymap.sequences(for: .newSession).isEmpty)
        #expect(diagnostics.count == 2)
        #expect(diagnostics.contains { $0.line == 1 && $0.message.contains("built-in 'toggle_split'")
            && $0.message.contains("built-in 'new_session'") })
        #expect(diagnostics.contains { $0.line == 2 && $0.message.contains("built-in 'new_session'")
            && $0.message.contains("built-in 'toggle_split'") })
    }

    @Test func customKeybindPrefixedByABuiltinSequenceDropsBothSides() {
        let text = """
        map ctrl+a>g toggle_split
        command "Boom" ctrl+a>g>h echo boom
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(keymap.sequences(for: .toggleSplit).isEmpty)
        #expect(keymap.commands.count == 1)
        #expect(keymap.commands[0].shortcut.isEmpty)
        #expect(diagnostics.count == 2)
        #expect(diagnostics.contains { $0.message.contains("built-in 'toggle_split'") })
        #expect(diagnostics.contains { $0.message.contains("custom command 'Boom'") })
    }

    @Test func customKeybindThatIsAPrefixOfABuiltinSequenceDropsBothSides() {
        let text = """
        command "Boom" ctrl+a>g echo boom
        map ctrl+a>g>h toggle_split
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(keymap.sequences(for: .toggleSplit).isEmpty)
        #expect(keymap.commands.count == 1)
        #expect(keymap.commands[0].shortcut.isEmpty)
        #expect(diagnostics.count == 2)
        #expect(diagnostics.contains { $0.message.contains("built-in 'toggle_split'") })
        #expect(diagnostics.contains { $0.message.contains("custom command 'Boom'") })
    }

    @Test func customKeybindDisjointFromABuiltinSequenceSurvives() {
        let text = """
        map ctrl+a>g toggle_split
        command "Lazygit" ctrl+a>k lazygit
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.commands[0].shortcut == "ctrl+a>k")
    }

    // MARK: `nmap` — normal-mode binds

    @Test func nmapBareLetterParses() {
        let (keymap, diagnostics) = parseKeymap("nmap j next_session")
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds == [NormalModeBind(keybind: [Chord(mods: [], key: "j")],
                                                          target: .builtin(.nextSession))])
        #expect(keymap.builtinOverrides.isEmpty)
        #expect(keymap.equivalent(for: .nextSession) == BuiltinAction.nextSession.defaultChord)
    }

    @Test func nmapBareArrowParses() {
        let (keymap, diagnostics) = parseKeymap("nmap left focus_left_pane")
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds == [NormalModeBind(keybind: [Chord(mods: [], key: "left")],
                                                          target: .builtin(.focusLeftPane))])
    }

    @Test func nmapBareSequenceParses() {
        let (keymap, diagnostics) = parseKeymap("nmap space>s toggle_split")
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds == [NormalModeBind(keybind: [Chord(mods: [], key: "space"),
                                                                    Chord(mods: [], key: "s")],
                                                          target: .builtin(.toggleSplit))])
    }

    @Test func nmapLeaderSequenceParsesTheKeylessWorkspacePicker() {
        let (keymap, diagnostics) = parseKeymap("nmap space>n>w new_session_in_workspace")
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds == [NormalModeBind(keybind: [Chord(mods: [], key: "space"),
                                                                    Chord(mods: [], key: "n"),
                                                                    Chord(mods: [], key: "w")],
                                                          target: .builtin(.newSessionInWorkspace))])
        #expect(keymap.equivalent(for: .newSessionInWorkspace) == nil)
    }

    @Test func nmapModifiedChordParses() {
        let (keymap, diagnostics) = parseKeymap("nmap ctrl+g dashboard")
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds == [NormalModeBind(keybind: [Chord(mods: .control, key: "g")],
                                                          target: .builtin(.dashboard))])
    }

    /// The monitor hands every Command chord to the GLOBAL matcher so ⌘Q reaches the menu bar, so the mode
    /// can never take one: `nmap cmd+d new_session` would silently run whatever `cmd+d` already owns.
    @Test func nmapWithACommandChordIsRejected() {
        let (keymap, diagnostics) = parseKeymap("nmap cmd+d new_session")
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].line == 1)
        #expect(diagnostics[0].message.contains("cmd"))
    }

    @Test func nmapWithACommandChordInTheTailIsRejected() {
        let (keymap, diagnostics) = parseKeymap("nmap g>cmd+s toggle_split")
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].message.contains("cmd"))
    }

    @Test func nmapMayRepeatAGlobalMapChordForTheSameAction() {
        let text = """
        map ctrl+shift+e toggle_split
        nmap ctrl+shift+e toggle_split
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.equivalent(for: .toggleSplit) == Chord(mods: [.control, .shift], key: "e"))
        #expect(keymap.normalModeBinds.count == 1)
    }

    @Test func nmapMayRepeatABuiltinLeaderSequence() {
        let text = """
        map ctrl+a>g toggle_split
        nmap ctrl+a>g new_session
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.sequences(for: .toggleSplit) == [[Chord(mods: .control, key: "a"),
                                                        Chord(mods: [], key: "g")]])
        #expect(keymap.normalModeBinds.first?.target == .builtin(.newSession))
    }

    @Test func nmapMayRepeatACustomCommandShortcut() {
        let text = """
        command "Lazygit" ctrl+a>k lazygit
        nmap ctrl+a>k toggle_split
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.commands[0].shortcut == "ctrl+a>k")
        #expect(keymap.normalModeBinds.count == 1)
    }

    @Test func nmapWithReservedChordIsRejected() {
        let (keymap, diagnostics) = parseKeymap("nmap ctrl+1 toggle_split")
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].line == 1)
        #expect(diagnostics[0].message.contains("reserved"))
    }

    @Test func nmapWithReservedChordInTheTailIsRejected() {
        let (keymap, diagnostics) = parseKeymap("nmap space>ctrl+tab toggle_split")
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].message.contains("reserved"))
    }

    @Test func nmapOnTheExitKeyIsRejected() {
        let (keymap, diagnostics) = parseKeymap("nmap i toggle_split")
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].message.contains("leaves normal mode"))
    }

    @Test func nmapOnTheExitKeyWithAModifierIsAccepted() {
        let (keymap, diagnostics) = parseKeymap("nmap ctrl+i show_attention")
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds.first?.keybind == [Chord(mods: .control, key: "i")])
    }

    @Test func nmapOnTheExitKeyAsASequenceTailIsAccepted() {
        let (keymap, diagnostics) = parseKeymap("nmap space>i toggle_split")
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds.first?.keybind == [Chord(mods: [], key: "space"),
                                                          Chord(mods: [], key: "i")])
    }

    @Test func nmapOnEscIsRejectedAsAnInvalidChord() {
        let (keymap, diagnostics) = parseKeymap("nmap esc toggle_split")
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].message.contains("invalid chord"))
    }

    @Test func nmapWithUnknownActionIsRejected() {
        let (keymap, diagnostics) = parseKeymap("nmap j teleport")
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].message.contains("unknown action 'teleport'"))
    }

    @Test func nmapMissingActionIsRejected() {
        let (_, diagnostics) = parseKeymap("nmap j")
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].message.contains("nmap requires"))
    }

    @Test func nmapPrefixConflictDropsTheLaterLine() {
        let text = """
        nmap space toggle_split
        nmap space>s new_session
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(keymap.normalModeBinds == [NormalModeBind(keybind: [Chord(mods: [], key: "space")],
                                                          target: .builtin(.toggleSplit))])
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].line == 2)
        #expect(diagnostics[0].message.contains("'toggle_split'"))
    }

    @Test func nmapDuplicateKeybindDropsTheLaterLine() {
        let text = """
        nmap j next_session
        nmap j previous_session
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(keymap.normalModeBinds.map(\.target) == [.builtin(.nextSession)])
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].line == 2)
    }

    @Test func nmapDisjointBindsAllSurviveInFileOrder() {
        let text = """
        nmap j next_session
        nmap k previous_session
        nmap space>s toggle_split
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds.map(\.target)
            == [.builtin(.nextSession), .builtin(.previousSession), .builtin(.toggleSplit)])
    }

    @Test func nmapCommandTargetResolvesWhenTheCommandIsDeclaredAbove() {
        let text = """
        command "Annotate last response" echo hi
        nmap e "Annotate last response"
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds == [NormalModeBind(keybind: [Chord(mods: [], key: "e")],
                                                          target: .command(keymap.commands[0].id))])
    }

    @Test func nmapCommandTargetResolvesWhenTheCommandIsDeclaredBelow() {
        let text = """
        nmap e "Annotate last response"
        command "Annotate last response" echo hi
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds == [NormalModeBind(keybind: [Chord(mods: [], key: "e")],
                                                          target: .command(keymap.commands[0].id))])
    }

    @Test func nmapCommandTargetMayBeASequence() {
        let text = """
        command "Lazygit" echo hi
        nmap space>g "Lazygit"
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds == [NormalModeBind(keybind: [Chord(mods: [], key: "space"),
                                                                    Chord(mods: [], key: "g")],
                                                          target: .command(keymap.commands[0].id))])
    }

    @Test func nmapUnknownCommandNameDropsOnlyThatBind() {
        let text = """
        command "Lazygit" echo hi
        nmap e "Annotate last response"
        nmap g "Lazygit"
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(keymap.normalModeBinds == [NormalModeBind(keybind: [Chord(mods: [], key: "g")],
                                                          target: .command(keymap.commands[0].id))])
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].line == 2)
        #expect(diagnostics[0].message.contains("unknown command 'Annotate last response'"))
    }

    @Test func nmapUnterminatedCommandNameIsNotReadAsAnAction() {
        let (keymap, diagnostics) = parseKeymap("nmap e \"Annotate last response")
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].line == 1)
        #expect(diagnostics[0].message.contains("unterminated command name"))
    }

    @Test func nmapCommandTargetStillObeysTheChordRules() {
        let text = """
        command "Lazygit" echo hi
        nmap ctrl+1 "Lazygit"
        nmap i "Lazygit"
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 2)
        #expect(diagnostics[0].message.contains("reserved"))
        #expect(diagnostics[1].message.contains("leaves normal mode"))
    }

    @Test func keymapWithNoQuotedNmapTargetParsesUnchanged() {
        let text = """
        map cmd+shift+e toggle_split
        command "Lazygit" ctrl+a>k lazygit
        nmap j next_session
        nmap space>s toggle_sidebar
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.equivalent(for: .toggleSplit) == Chord(mods: [.command, .shift], key: "e"))
        #expect(keymap.commands[0].shortcut == "ctrl+a>k")
        #expect(keymap.normalModeBinds == [
            NormalModeBind(keybind: [Chord(mods: [], key: "j")], target: .builtin(.nextSession)),
            NormalModeBind(keybind: [Chord(mods: [], key: "space"), Chord(mods: [], key: "s")],
                           target: .builtin(.toggleSidebar))
        ])
    }

    // MARK: `nmap` — the trailing mode word

    @Test func nmapModeWordsParseOnABuiltinTarget() {
        let text = """
        nmap s toggle_scratch insert
        nmap space>n new_session normal
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds == [
            NormalModeBind(keybind: [Chord(mods: [], key: "s")], target: .builtin(.toggleScratch),
                           mode: .insert),
            NormalModeBind(keybind: [Chord(mods: [], key: "space"), Chord(mods: [], key: "n")],
                           target: .builtin(.newSession), mode: .normal)
        ])
        #expect(keymap.normalModeBinds[0].leavesNormalMode)
        #expect(!keymap.normalModeBinds[1].leavesNormalMode)
    }

    @Test func nmapModeWordsParseOnACommandTarget() {
        let text = """
        command "FZF Files" fzf
        nmap f "FZF Files" insert
        nmap g "FZF Files" normal
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        let id = keymap.commands[0].id
        #expect(keymap.normalModeBinds == [
            NormalModeBind(keybind: [Chord(mods: [], key: "f")], target: .command(id), mode: .insert),
            NormalModeBind(keybind: [Chord(mods: [], key: "g")], target: .command(id), mode: .normal)
        ])
        #expect(keymap.normalModeBinds[0].leavesNormalMode)
        #expect(!keymap.normalModeBinds[1].leavesNormalMode)
    }

    @Test func nmapWithNoModeWordLeavesTheActionInCharge() {
        let text = """
        command "FZF Files" fzf
        nmap n new_session
        nmap s toggle_scratch
        nmap f "FZF Files"
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds.allSatisfy { $0.mode == nil })
        #expect(keymap.normalModeBinds[0].leavesNormalMode == BuiltinAction.newSession.leavesNormalMode)
        #expect(keymap.normalModeBinds[1].leavesNormalMode == BuiltinAction.toggleScratch.leavesNormalMode)
        #expect(!keymap.normalModeBinds[2].leavesNormalMode)
    }

    @Test func nmapUnknownModeWordDropsTheLine() {
        let (keymap, diagnostics) = parseKeymap("nmap s toggle_scratch sometimes")
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].line == 1)
        #expect(diagnostics[0].message.contains("unknown mode 'sometimes'"))
    }

    @Test func nmapUnknownModeWordAfterACommandNameDropsTheLine() {
        let text = """
        command "FZF Files" fzf
        nmap f "FZF Files" sometimes
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].line == 2)
        #expect(diagnostics[0].message.contains("unknown mode 'sometimes'"))
    }

    /// Only the quoted form can run a word up against its target, since a bare name ends at the first
    /// whitespace. Without the separator rule this bound and handed the keyboard over.
    @Test func nmapModeWordTouchingAClosingQuoteDropsTheLine() {
        let text = """
        command "FZF Files" fzf
        nmap f "FZF Files"insert
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].line == 2)
        #expect(diagnostics[0].message.contains("must be separated"))
    }

    @Test func nmapModeWordRunTogetherWithABareActionIsAnUnknownAction() {
        let (keymap, diagnostics) = parseKeymap("nmap s toggle_scratchinsert")
        #expect(keymap.normalModeBinds.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].message.contains("unknown action 'toggle_scratchinsert'"))
    }

    /// The word belongs to the mode, and a `map` chord fires where there is no mode to leave.
    @Test func mapLineWithAModeWordIsStillRejected() {
        let (keymap, diagnostics) = parseKeymap("map ctrl+shift+g dashboard insert")
        #expect(keymap.builtinOverrides.isEmpty)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].message.contains("unknown action"))
    }

    @Test func keymapWithNoModeWordResolvesExactlyAsItDidBeforeTheWord() {
        let text = """
        command "Lazygit" ctrl+a>k lazygit
        nmap j next_session
        nmap n new_session
        nmap space>g "Lazygit"
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(diagnostics.isEmpty)
        #expect(keymap.normalModeBinds == [
            NormalModeBind(keybind: [Chord(mods: [], key: "j")], target: .builtin(.nextSession)),
            NormalModeBind(keybind: [Chord(mods: [], key: "n")], target: .builtin(.newSession)),
            NormalModeBind(keybind: [Chord(mods: [], key: "space"), Chord(mods: [], key: "g")],
                           target: .command(keymap.commands[0].id))
        ])
        #expect(keymap.normalModeBinds.map(\.leavesNormalMode) == [false, true, false])
    }

    // MARK: map alternatives — `|` splits a binding into a menu-bound chord and monitor-bound rest

    @Test func collidingBuiltinLineOrderCannotSilentlyChangeACustomShortcut() {
        let forward = parseKeymap("""
        map cmd+shift+x toggle_split
        map cmd+shift+x new_session
        command "C" cmd+d echo c
        """)
        let reversed = parseKeymap("""
        map cmd+shift+x new_session
        map cmd+shift+x toggle_split
        command "C" cmd+d echo c
        """)

        for result in [forward, reversed] {
            #expect(result.keymap.builtinOverrides.isEmpty)
            #expect(result.keymap.equivalent(for: .toggleSplit) == BuiltinAction.toggleSplit.defaultChord)
            #expect(result.keymap.equivalent(for: .newSession) == BuiltinAction.newSession.defaultChord)
            #expect(result.keymap.commands.map(\.shortcut) == [""])
            #expect(result.diagnostics.count == 3)
            #expect(result.diagnostics.last == KeymapDiagnostic(
                line: 0,
                message: "custom command 'C' shortcut 'cmd+d' conflicts with built-in 'toggle_split'; keybind dropped"))
        }
        #expect(bindingSummary(reversed.keymap) == bindingSummary(forward.keymap))
    }

    @Test func mapCascadingCollisionDropsBothRevertsToDefaults() {
        // cascade: toggle_split's cmd+o override loses to open_directory's UNMOVED default, reverts to
        // its own cmd+d default, and that then collides with new_session's accepted cmd+d — so
        // resolution must iterate to a fixpoint and drop BOTH.
        let text = """
        map cmd+o toggle_split
        map cmd+d new_session
        """
        let (keymap, diagnostics) = parseKeymap(text)
        #expect(keymap.builtinOverrides.isEmpty)
        #expect(keymap.equivalent(for: .toggleSplit) == BuiltinAction.toggleSplit.defaultChord)
        #expect(keymap.equivalent(for: .newSession) == BuiltinAction.newSession.defaultChord)
        #expect(keymap.equivalent(for: .openDirectory) == BuiltinAction.openDirectory.defaultChord)
        // the final state is collision-free: no two distinct actions resolve to the same chord.
        let chords = BuiltinAction.allCases.compactMap { keymap.equivalent(for: $0) }
        #expect(chords.count == Set(chords).count)
        #expect(diagnostics.count == 2)
        #expect(diagnostics[0].line == 1)
        #expect(diagnostics[1].line == 2)
        #expect(diagnostics.allSatisfy { $0.message.contains("conflicts with built-in") })
    }

    // MARK: cross-section validation — per alternative, across both verbs

    // the whole file, not one binding: the same lines in any order must bind the same keys.
    @Test func lineOrderDoesNotDecideWhichBindingsSurvive() {
        let lines = [
            "map cmd+t|ctrl+a>t toggle_split",
            #"command "Boom" ctrl+a>t|ctrl+b>t echo boom"#,
            #"command "Lead" ctrl+c echo lead"#,
            #"command "Seq" ctrl+c>s echo seq"#,
            "map cmd+y|ctrl+d>n new_session",
        ]
        let forward = bindingSummary(parseKeymap(lines.joined(separator: "\n")).keymap)

        #expect(forward.contains("toggle_split=cmd+t"))
        #expect(forward.contains("new_session=cmd+y|ctrl+d>n"))
        #expect(forward.contains("Boom=ctrl+b>t"))
        #expect(forward.contains("Lead="))
        #expect(forward.contains("Seq="))
        #expect(bindingSummary(parseKeymap(lines.reversed().joined(separator: "\n")).keymap) == forward)
        #expect(bindingSummary(parseKeymap(([lines[2], lines[4], lines[0], lines[3], lines[1]])
            .joined(separator: "\n")).keymap) == forward)
    }

    /// Every binding the keymap ended up with, in an order derived from the model rather than from the file, so
    /// two spellings of the same set compare equal.
    private func bindingSummary(_ keymap: Keymap) -> [String] {
        let builtins = BuiltinAction.allCases.compactMap { action -> String? in
            let binds = (keymap.equivalent(for: action).map { [$0.displayString] } ?? [])
                + keymap.sequences(for: action).map(\.displayString)
            return binds.isEmpty ? nil : "\(action.rawValue)=\(binds.joined(separator: "|"))"
        }
        return builtins + keymap.commands.map { "\($0.name)=\($0.shortcut)" }.sorted()
    }

    // the compatibility invariant: values below are the pre-alternatives parser's output, captured from it.
    @Test func pipeFreeKeymapParsesExactlyAsItDidBeforeAlternatives() {
        let (keymap, diagnostics) = parseKeymap(pipeFreeKeymapFixture)

        #expect(keymap.builtinOverrides == [.toggleSplit: Chord(mods: [.command, .shift], key: "e"),
                                            .toggleSidebar: Chord(mods: [], key: "t"),
                                            .focusLeftPane: Chord(mods: [.control, .command], key: "left")])
        #expect(keymap.builtinSequences.isEmpty)
        #expect(keymap.builtinUnbound.isEmpty)

        #expect(keymap.commands.map(\.name) == ["Deploy", "Open Notes", "Clash", "First", "Second"])
        #expect(keymap.commands.map(\.shortcut) == ["cmd+shift+y", "", "", "", ""])
        #expect(keymap.commands.map(\.command) == ["./deploy.sh", "vim {AGT_SESSION_PWD}/notes.md",
                                                   "echo clash", "echo one", "echo two"])

        #expect(diagnostics == [
            KeymapDiagnostic(line: 5, message: "chord conflicts with built-in 'close_session'; map skipped"),
            KeymapDiagnostic(line: 0,
                             message: "custom command 'Clash' shortcut 'command+shift+e' conflicts with a built-in; keybind dropped"),
            KeymapDiagnostic(line: 0,
                             message: "custom command 'First' shortcut 'control+shift+g' conflicts with custom command 'Second'; keybind dropped"),
            KeymapDiagnostic(line: 0,
                             message: "custom command 'Second' shortcut 'ctrl+shift+g' conflicts with custom command 'First'; keybind dropped"),
        ])
    }

    @Test func existingCustomCommandsAreNotBrokenByLaterDefaults() {
        let (keymap, diagnostics) = parseKeymap("""
            command "Prev" cmd+[ echo prev
            command "Next" cmd+] echo next
            command "Rerun" cmd+r>t make test
            """)
        #expect(diagnostics.isEmpty)
        #expect(keymap.commands.map(\.shortcut) == ["cmd+[", "cmd+]", "cmd+r>t"])
        #expect(keymap.equivalent(for: .sessionBack) == nil)
        #expect(keymap.equivalent(for: .sessionForward) == nil)
        #expect(keymap.equivalent(for: .reloadPage) == nil)
    }
}
