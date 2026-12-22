import Foundation
import Testing
@testable import agtermCore

struct CustomCommandEngineTests {
    private let g = Chord(mods: [], key: "g")
    private let ctrlA = Chord(mods: .control, key: "a")

    @Test func builtinSequenceRearmsOnFreshLeader() {
        var engine = CustomCommandEngine(commands: [], builtinSequences: [.toggleSplit: [[ctrlA, g]]])

        #expect(engine.advance(ctrlA) == .armed)
        #expect(engine.advance(ctrlA) == .armed)
        #expect(engine.advance(g) == .firedBuiltin(.toggleSplit))
    }

    @Test func resetAbandonsBuiltinSequence() {
        var engine = CustomCommandEngine(commands: [], builtinSequences: [.toggleSplit: [[ctrlA, g]]])

        #expect(engine.advance(ctrlA) == .armed)
        engine.reset()
        #expect(!engine.isArmed)
        #expect(engine.advance(g) == .unmatched)
    }
}
