import Testing
@testable import agtermCore

struct AccessibilityInsertTests {
    // The regression this helper exists for: CRLF is ONE grapheme cluster, so the previous
    // `contains("\n") || contains("\r")` predicate reported false and the payload skipped the
    // bracketed-paste branch — the raw CR reached the pty and the line ran.
    @Test func crlfRoutesToPaste() {
        #expect("ls -la\r\n".contains(Character("\n")) == false, "CRLF is one cluster, equal to neither \\n nor \\r")
        #expect("ls -la\r\n".contains(Character("\r")) == false)
        #expect(AccessibilityInsert.needsPasteRouting("ls -la\r\n"))
        #expect(AccessibilityInsert.needsPasteRouting("one\r\ntwo"))
    }
}
