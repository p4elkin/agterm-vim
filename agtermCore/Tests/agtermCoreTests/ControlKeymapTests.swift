import Foundation
import Testing
@testable import agtermCore

@Suite struct ControlKeymapTests {
    // the opt-in guarantee the whole feature rests on: an untouched keymap.conf must project exactly what
    // `BuiltinAction.defaultChord` gives, for every case, so nothing changes for a caller who never used `map`.
    @Test func untouchedKeymapProjectsExactlyTheShippedDefaultForEveryAction() throws {
        let payload = ControlKeymap.project(keymap: Keymap(builtinOverrides: [:], commands: []),
                                            diagnostics: [], path: "/tmp/keymap.conf")

        for action in BuiltinAction.allCases {
            let row = try #require(payload.actions.first { $0.action == action.rawValue })
            #expect(row.chord == action.defaultChord?.displayString)
            #expect(row.overridden == nil)
        }
    }

    @Test func sequenceBoundActionReportsItsSequenceAndIsOverridden() throws {
        let sequence: Keybind = [Chord(mods: [.control], key: "space"), Chord(mods: [], key: "s")]
        let keymap = Keymap(builtinOverrides: [:], commands: [],
                            builtinSequences: [.closeSession: [sequence]], builtinUnbound: [.closeSession])
        let payload = ControlKeymap.project(keymap: keymap, diagnostics: [], path: "/tmp/keymap.conf")
        let close = try #require(payload.actions.first { $0.action == "close_session" })

        #expect(close.chord == nil, "the sequence took the action over, so no menu chord is left")
        #expect(close.alternates == ["ctrl+space>s"])
        #expect(close.overridden == true)
    }

    // a keyless action given a sequence has no single-chord default to compare against, but it is an
    // override all the same.
    @Test func sequenceOnAKeylessActionIsAnOverride() throws {
        let keyless = try #require(BuiltinAction.allCases.first { $0.defaultChord == nil })
        let sequence: Keybind = [Chord(mods: [.control], key: "space"), Chord(mods: [], key: "s")]
        let keymap = Keymap(builtinOverrides: [:], commands: [], builtinSequences: [keyless: [sequence]])
        let payload = ControlKeymap.project(keymap: keymap, diagnostics: [], path: "/tmp/keymap.conf")
        let row = try #require(payload.actions.first { $0.action == keyless.rawValue })

        #expect(row.chord == nil)
        #expect(row.alternates == ["ctrl+space>s"])
        #expect(row.overridden == true)
    }

    // an `nmap` bind appears in no other section, so a mode reporting nothing here cannot be diagnosed at all.
    @Test func carriesNormalModeBindsInFileOrder() throws {
        let parsed = parseKeymap("nmap s toggle_split\nnmap space>n new_session\n")
        try #require(parsed.diagnostics.isEmpty, "both nmap lines are clean")
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")

        #expect(payload.normalMode == [ControlKeymapNormalBind(bind: "s", action: "toggle_split"),
                                       ControlKeymapNormalBind(bind: "space>n", action: "new_session")])
    }

    // the same action can hold a global chord AND a bare normal-mode key; the two sections must not merge.
    @Test func normalModeBindDoesNotChangeTheActionRow() throws {
        let parsed = parseKeymap("nmap s toggle_split\n")
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")
        let split = try #require(payload.actions.first { $0.action == "toggle_split" })

        #expect(split.chord == BuiltinAction.toggleSplit.defaultChord?.displayString)
        #expect(split.overridden == nil, "an nmap bind is its own namespace, not an override of the chord")
    }

    @Test func normalModeCommandBindReportsItsNameInsteadOfAnAction() throws {
        let parsed = parseKeymap("""
        command "Annotate" cmd+shift+e echo hi
        nmap e "Annotate"
        """)
        try #require(parsed.diagnostics.isEmpty, "both lines are clean")
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")
        let bind = try #require(payload.normalMode?.first)

        #expect(bind == ControlKeymapNormalBind(bind: "e", command: "Annotate"))
        #expect(bind.action == nil, "exactly one of action and command is set")

        let json = String(decoding: try JSONEncoder().encode(bind), as: UTF8.self)
        #expect(!json.contains(#""action""#), "a command bind carries no action key at all")
    }

    // the compatibility half: nothing about a built-in bind's JSON may change now that `action` is optional.
    @Test func normalModeBuiltinBindJSONCarriesNoCommandKey() throws {
        let parsed = parseKeymap("nmap s toggle_split\n")
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")

        let bind = try #require(payload.normalMode?.first)
        #expect(bind == ControlKeymapNormalBind(bind: "s", action: "toggle_split"))

        let json = String(decoding: try JSONEncoder().encode(bind), as: UTF8.self)
        #expect(json.contains(#""action":"toggle_split""#))
        #expect(!json.contains(#""command""#), "the nil half is omitted, not encoded as null")
    }

    @Test func normalModeReportsAWordThatOverridesTheActionDefault() throws {
        let parsed = parseKeymap("nmap s toggle_scratch insert\nnmap space>n new_session normal\n")
        try #require(parsed.diagnostics.isEmpty, "both nmap lines are clean")
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")

        #expect(payload.normalMode == [ControlKeymapNormalBind(bind: "s", action: "toggle_scratch",
                                                              mode: "insert"),
                                       ControlKeymapNormalBind(bind: "space>n", action: "new_session",
                                                              mode: "normal")])
    }

    // a command target has no hand-over default, so `insert` on one always changes the outcome.
    @Test func normalModeReportsAWordOnACommandBind() throws {
        let parsed = parseKeymap("""
        command "Annotate" cmd+shift+e echo hi
        nmap e "Annotate" insert
        """)
        try #require(parsed.diagnostics.isEmpty, "both lines are clean")
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")

        #expect(payload.normalMode == [ControlKeymapNormalBind(bind: "e", command: "Annotate", mode: "insert")])
    }

    @Test func normalModeOmitsTheWordWhenTheLineCarriedNone() throws {
        let parsed = parseKeymap("nmap s toggle_scratch\nnmap space>n new_session\n")
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")

        #expect(payload.normalMode?.allSatisfy { $0.mode == nil } == true)
        let json = String(decoding: try JSONEncoder().encode(try #require(payload.normalMode?.first)),
                          as: UTF8.self)
        #expect(!json.contains(#""mode""#), "the nil field is omitted, so a wordless bind's JSON is unchanged")
    }

    // the field answers "does this line change the outcome", not "did this line spell a word".
    @Test func normalModeOmitsAWordThatMatchesTheDefaultItRestates() throws {
        let parsed = parseKeymap("""
        command "Annotate" cmd+shift+e echo hi
        nmap space>n new_session insert
        nmap j next_session normal
        nmap e "Annotate" normal
        """)
        try #require(parsed.diagnostics.isEmpty, "every line is clean")
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")

        #expect(payload.normalMode?.map(\.mode) == [nil, nil, nil])
    }

    @Test func normalModeIsOmittedWhenTheKeymapDeclaresNone() {
        let payload = ControlKeymap.project(keymap: Keymap(builtinOverrides: [:], commands: []),
                                            diagnostics: [], path: "/tmp/keymap.conf")
        #expect(payload.normalMode == nil, "an empty section is omitted, so an untouched keymap reports as before")
    }

    @Test func normalModeSurvivesTheWire() throws {
        let binds = [NormalModeBind(keybind: [Chord(mods: [], key: "s")], target: .builtin(.toggleSplit))]
        let keymap = Keymap(builtinOverrides: [:], normalModeBinds: binds, commands: [])
        let payload = ControlKeymap.project(keymap: keymap, diagnostics: [], path: "/tmp/keymap.conf")

        let encoded = try JSONEncoder().encode(ControlResponse(ok: true, result: ControlResult(keymap: payload)))
        let decoded = try JSONDecoder().decode(ControlResponse.self, from: encoded)

        #expect(decoded.result?.keymap == payload)
        #expect(decoded.result?.keymap?.normalMode?.first?.bind == "s")
        #expect(decoded.result?.keymap?.normalMode?.first?.action == "toggle_split")
    }
}
