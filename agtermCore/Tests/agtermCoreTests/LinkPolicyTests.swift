import Foundation
import Testing

@testable import agtermCore

struct LinkPolicyTests {
    // MARK: disposition (open / reveal / ignore)

    /// A fixed injected set so host matching is deterministic in tests (independent of the real machine).
    static let localHosts: Set<String> = ["myhost", "localhost"]

    /// A local `file://` reveals the HOST-STRIPPED, dot-normalized path — Finder never sees the original
    /// authority — so every host form of `/tmp/x.bin` resolves to the same plain `file:///tmp/x.bin`.
    @Test(arguments: [
        ("file:///tmp/x.bin", "file:///tmp/x.bin"),            // empty host
        ("file:/tmp/x.bin", "file:///tmp/x.bin"),              // authority-less (single-slash) form → no host
        ("file://localhost/tmp/x.bin", "file:///tmp/x.bin"),   // localhost — host stripped
        ("file://myhost/tmp/x.bin", "file:///tmp/x.bin"),      // this machine's own name (GNU ls) — host stripped
        ("file://MYHOST/tmp/x.bin", "file:///tmp/x.bin"),      // host match is case-insensitive
        ("file://myhost./tmp/x.bin", "file:///tmp/x.bin"),     // trailing FQDN dot is stripped
        ("FILE:///tmp/x.bin", "file:///tmp/x.bin"),            // scheme match is case-insensitive
        ("file:///tmp/../tmp/x.bin", "file:///tmp/x.bin"),     // dot segments normalized away
        ("file://myhost/tmp/a%20b.bin", "file:///tmp/a%20b.bin"),  // percent-encoded space survives the round-trip
        ("file:///Applications/Some.app", "file:///Applications/Some.app"),  // revealed in Finder, NOT launched
    ])
    func localFileReveals(_ raw: String, _ expected: String) {
        guard case let .reveal(url) = LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) else {
            Issue.record("expected .reveal for \(raw)"); return
        }
        #expect(url.absoluteString == expected)
    }

    @Test(arguments: [
        "file:///net/server/share/x.bin",         // /net (-hosts) auto-mount root
        "file:///Network/Servers/host/share",     // /Network auto-mount root
        "file://localhost/net/server/share",      // local host but an auto-mount path
        "file:///tmp/../net/server/share",        // dot segments resolve INTO /net — must still ignore
        "file:///tmp/%2E%2E/net/server/share",    // percent-encoded `..` decodes BEFORE normalization — still ignore
        "file:///NET/server/share",               // auto-mount match is case-insensitive
        "file:///net",                            // bare root (no child) — exercises the `lower == root` branch
        "file:///network",                        // bare root
        "file:///System/Volumes/Data/home/someone/x.bin",     // canonical Data path where auto_home really mounts
        "file:///System/Volumes/Data/net/server/share",      // canonical Data /net
        "file:///System/Volumes/Data/Network/Servers/host",  // canonical Data /Network/Servers
    ])
    func autoMountPathsIgnored(_ raw: String) {
        #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) == .ignore)
    }

    @Test(arguments: [
        "file://otherhost/tmp/x.txt",             // non-local host → ignore (would trip a Finder network mount)
        "file://remote.example.com/share/x.txt",
    ])
    func nonLocalFileIgnored(_ raw: String) {
        #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) == .ignore)
    }

    // a decoded NUL made open() read the name before it while eligibility judged the suffix after it
    @Test(arguments: ["file:///tmp/id_rsa%00.go", "file:///tmp/id_rsa%00.md", "file://localhost/tmp/a%0A.txt",
                      "file:///tmp/a%00.go:3"])
    func aFileLinkDecodingToAControlCharacterIsIgnoredAndOffersNothing(_ raw: String) {
        #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) == .ignore)
        #expect(LinkPolicy.locations(for: raw, origin: .pane(Self.session), cwd: "/w", localHosts: Self.localHosts).isEmpty)
    }

    @Test(arguments: [
        "javascript:alert(1)",
        "vscode://file/x",
        "tel:+15550100",
        "example.com",
        "",
        "   ",
    ])
    func otherSchemesIgnore(_ raw: String) {
        #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) == .ignore)
    }

    @Test(arguments: [
        "file:////server/share/x.txt",          // empty host, UNC-style path — remote target hidden in the path
        "file://localhost//server/share/x.txt",  // local host but UNC path — still a network target
        "file://localhost/%2Fserver/share",     // encoded slash decodes to a leading // — still a UNC target
    ])
    func uncPathsIgnored(_ raw: String) {
        #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) == .ignore)
    }

    // MARK: bare paths and images

    static let home = "/Users/me"

    @Test(arguments: [
        "//server/share/x.png",
        "/net/host/x.png",
        "/tmp/../net/x.png",
        "~",
        "~user/x.png",
        "src/x.png",
        "./x.png",
        "/tmp/x.png\u{00}/etc/other",
        "/tmp/x\ny.png",
    ])
    func unsafeOrRelativeBarePathsIgnored(_ raw: String) {
        #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts, home: Self.home) == .ignore)
    }

    // regression: a pane attached from another Mac revealed this Mac's same-named file for a local-host file:// link
    @Test(arguments: ["/tmp/shot.png", "~/notes.txt", "/tmp/notes.md", "/tmp/pr.html", "/tmp/x.bin", "./report.html",
                      "src/main.py:42", "file:///tmp/shot.png", "file://localhost/tmp/notes.md", "file://myhost/tmp/pr.html",
                      "file://buildbox/tmp/a.go", "file:///tmp/x.bin"])
    func remotePaneForwardsEveryFilePathAsTyped(_ raw: String) {
        let route = LinkPolicy.route(for: raw, mode: .overlay, origin: .remotePane(Self.session), localHosts: Self.localHosts,
                                     home: Self.home)
        #expect(route == .forwardRemote(raw, session: Self.session))
        #expect(route.localFile == nil)
    }

    // MARK: agterm-xchat:// — agterm's own scheme for a parked cross-agent message

    /// The one shape that resolves. Case-insensitive on the scheme and the host, like every other branch.
    @Test(arguments: [
        "agterm-xchat://msg/msg-133434-cad8",
        "AGTERM-XCHAT://MSG/msg-133434-cad8",
        "agterm-xchat://msg/msg-000000-0000",
        "agterm-xchat://msg/msg-999999-ffff",
    ])
    func xchatMessageIDResolves(_ raw: String) {
        guard case let .xchat(id) = LinkPolicy.helperLink(for: raw) else {
            Issue.record("expected .xchat for \(raw)")
            return
        }
        #expect(id.range(of: LinkPolicy.xchatIDPattern, options: .regularExpression) != nil)
    }

    /// The id is the whole boundary on what can leave this classifier, so anything that is not exactly a
    /// message id is refused rather than trimmed, resolved or passed along. A traversal is refused as a
    /// MALFORMED ID — it is never treated as a path in the first place.
    @Test(arguments: [
        "agterm-xchat://msg/../../etc/passwd",            // traversal, plain
        "agterm-xchat://msg/%2e%2e%2f%2e%2e%2fetc/passwd", // traversal, percent-encoded
        "agterm-xchat://msg/msg-133434-cad8/../../etc",   // valid id then a traversal
        "agterm-xchat://msg/msg-133434-cad8/extra",       // more than one path component
        "agterm-xchat://msg/msg-13343-cad8",              // five digits
        "agterm-xchat://msg/msg-1334345-cad8",            // seven digits
        "agterm-xchat://msg/msg-133434-CAD8",             // hex must be lowercase
        "agterm-xchat://msg/msg-133434-cadg",             // 'g' is not hex
        "agterm-xchat://msg/msg-133434-cad8.md",          // the `.md` suffix is the file, not the id
        "agterm-xchat://msg/xmsg-133434-cad8",            // prefix junk
        "agterm-xchat://msg/",                            // no id at all
        "agterm-xchat://msg",                             // no path at all
        "agterm-xchat:///msg-133434-cad8",                // no host, so no route
        "agterm-xchat://open/msg-133434-cad8",            // wrong route
        "agterm-xchat://msg/msg-133434-cad8?run=x",       // a query is refused, not dropped
        "agterm-xchat://msg/msg-133434-cad8#frag",        // a fragment is refused, not dropped
        "agterm-xchat://msg/msg-133434-cad8%0A",          // trailing newline the anchored `$` could allow
        "agterm-xchat://msg/msg-133434-cad8%0Arm%20-rf",  // newline plus a second line
        "agterm-xchat-evil://msg/msg-133434-cad8",        // a scheme that merely starts the same
        "agterm-xchat:msg/msg-133434-cad8",               // authority-less form has no route
    ])
    func xchatRefusesAnythingButAWholeID(_ raw: String) {
        #expect(LinkPolicy.helperLink(for: raw) == nil)
        #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) == .ignore)
    }

    /// The scheme must never reach `NSWorkspace`. That is enforced by it being absent from
    /// `permittedSchemes` (the only set the app-side glue hands to the system opener) and by resolving to its
    /// own case, which the glue answers in-process.
    @Test func xchatSchemeIsNotSystemOpenable() {
        #expect(!LinkPolicy.permittedSchemes.contains(LinkPolicy.xchatScheme))
        let decision = LinkPolicy.disposition(for: "agterm-xchat://msg/msg-133434-cad8",
                                              localHosts: Self.localHosts)
        #expect(decision != .open(URL(string: "agterm-xchat://msg/msg-133434-cad8")!))
        #expect(LinkPolicy.helperLink(for: "agterm-xchat://msg/msg-133434-cad8") == .xchat(id: "msg-133434-cad8"))
    }

    // MARK: schemeless file paths — what ghostty's built-in link delivers for a path match

    @Test(arguments: [
        ("docs/plans/x-spec.md", "docs/plans/x-spec.md", nil),
        ("agterm/Ghostty/GhosttySurfaceView+Input.swift:566", "agterm/Ghostty/GhosttySurfaceView+Input.swift", 566),
        ("src/a.ts:10-20", "src/a.ts", 10),
        ("src/a.go:10:4", "src/a.go", 10),
        ("../sibling/README.md", "../sibling/README.md", nil),
        ("~/notes.md", "~/notes.md", nil),
        ("~/dev/x/plan.md", "~/dev/x/plan.md", nil),
        ("/x.md", "/x.md", nil),
        ("/Users/me/dev/x/y.py", "/Users/me/dev/x/y.py", nil),
        ("/Users/me/Library/Application Support/x/y.json", "/Users/me/Library/Application Support/x/y.json", nil),
        ("docs/x.md.", "docs/x.md", nil),
        ("docs/x.md**", "docs/x.md", nil),
        ("src/x.swift:12;", "src/x.swift", 12),
        ("docs/x.md?", "docs/x.md", nil),
        ("web/app.tsx", "web/app.tsx", nil),
        ("config/app.json", "config/app.json", nil),
        ("Docs/X.MD", "Docs/X.MD", nil),
    ] as [(String, String, Int?)])
    func pathOpens(_ raw: String, _ path: String, _ line: Int?) {
        #expect(LinkPolicy.helperLink(for: raw) == .openPath(path: path, line: line))
    }

    @Test(arguments: [
        "README.md",                     // bare name, no `/`
        "x.md:12",                       // bare name with a line
        "-rf/x.md",                      // leading `-` would read as an option
        "docs/my plan.md",               // a relative path with a space
        "docs/x.md\nrm -rf ~",           // newline
        "docs/$HOME/x.md",               // `$` outside the class
        "docs/x%0A.md",                  // `%` outside the class
        "docs/x.md#frag",                // `#` outside the class
        "bin/tool.exe",                  // extension outside the allowlist
        "../../etc/passwd",              // no extension
        "docs/.md",                      // no stem
        "//server/share/x.md",           // UNC-style
        "src/x.swift:0",                 // line 0
    ])
    func pathRefused(_ raw: String) {
        #expect(LinkPolicy.helperLink(for: raw) == nil)
        #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) == .ignore)
    }

    @Test func overlongPathRefused() {
        let raw = "docs/" + String(repeating: "a", count: 1020) + ".md"
        #expect(LinkPolicy.helperLink(for: raw) == nil)
        #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) == .ignore)
    }

    // MARK: agterm-path (bare file names minted by the link rule)

    @Test(arguments: [
        ("links.conf", "links.conf", nil),
        ("README.md:12", "README.md", 12),
        ("a.swift:3-9", "a.swift", 3),
        ("a.swift:3:9", "a.swift", 3),
        ("README.MD", "README.MD", nil),
        ("notes.md).", "notes.md", nil),
        ("@types.ts", "@types.ts", nil),
        ("Заметки.md", "Заметки.md", nil),
        ("résumé.md", "résumé.md", nil),
    ] as [(String, String, Int?)])
    func bareNameOpens(_ payload: String, _ path: String, _ line: Int?) {
        #expect(LinkPolicy.helperLink(for: "agterm-path:" + payload) == .openPath(path: path, line: line))
    }

    @Test(arguments: [
        "agterm-path:", "agterm-path:docs/x.md", "agterm-path:-x.md", "agterm-path:x.exe", "agterm-path:Makefile",
        "agterm-path:.md", "agterm-path:x.md\n", "agterm-path:x.swift:0", "agterm-path:~x.md", "agterm-path:x y.md",
        "agterm-path:" + String(repeating: "a", count: 253) + ".md", "AGTERM-PATH:x.md", "agterm-path:x\u{200D}.md",
        "agterm-path:x\u{202E}dm.md",
    ])
    func malformedBareNamesAreIgnored(_ raw: String) {
        #expect(LinkPolicy.helperLink(for: raw) == nil)
        #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) == .ignore)
    }

    @Test func pathSchemeIsNotSystemOpenable() {
        #expect(!LinkPolicy.permittedSchemes.contains(LinkPolicy.pathScheme))
    }

    // MARK: agterm-ref (forge references minted by the link rules)

    @Test(arguments: ["!12", "#34", "c865bc6c", "group/sub/proj#34", "owner/repo@c865bc6c"])
    func refPayloadsAreAccepted(_ payload: String) {
        #expect(LinkPolicy.helperLink(for: "agterm-ref:" + payload) == .ref(payload))
    }

    @Test(arguments: [
        "agterm-ref:", "agterm-ref:!12a", "agterm-ref:#0x1", "agterm-ref:c865bc", "agterm-ref:" + String(repeating: "a", count: 41),
        "agterm-ref:C865BC6C", "agterm-ref:../x!1", "agterm-ref:.x/y!1", "agterm-ref:!1\n", "agterm-ref:!1%0A",
        "agterm-ref:" + String(repeating: "a/", count: 150) + "p!1", "AGTERM-REF:!1", "agterm-ref:!1?x",
    ])
    func malformedRefsAreIgnored(_ raw: String) {
        #expect(LinkPolicy.helperLink(for: raw) == nil)
        #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) == .ignore)
    }

    @Test func refSchemeIsNotSystemOpenable() {
        #expect(!LinkPolicy.permittedSchemes.contains(LinkPolicy.refScheme))
    }

    @Test(arguments: [("group/my.proj!12", "group/my.proj!12"), ("group/proj!12.", "group/proj!12"),
                      ("owner/repo@c865bc6c),", "owner/repo@c865bc6c"), ("group/my.proj!12?", "group/my.proj!12"),
                      ("group/proj!12**.", "group/proj!12"), ("group/proj#3!=&", "group/proj#3")])
    func dottedCrossProjectRefsAreReclaimedFromThePathLink(_ raw: String, _ payload: String) {
        #expect(LinkPolicy.helperLink(for: raw) == .ref(payload))
    }

    @Test func reclaimLeavesPathsAndShortRefsAlone() {
        #expect(LinkPolicy.helperLink(for: "src/a.swift") == .openPath(path: "src/a.swift", line: nil))
        for raw in ["a/b.c#x", "!12", "c865bc6c"] {
            #expect(LinkPolicy.helperLink(for: raw) == nil)
            #expect(LinkPolicy.disposition(for: raw, localHosts: Self.localHosts) == .ignore)
        }
    }

    // MARK: route (browser / overlay / reveal / ignore)

    static let session = UUID()

    // MARK: text pages and line locations

    private static func loc(_ path: String, _ line: Int? = nil) -> LinkPolicy.LinkLocation {
        LinkPolicy.LinkLocation(path: path, line: line)
    }

    private static func locations(_ raw: String, cwd: String? = nil,
                                  origin: LinkPolicy.ClickOrigin = .pane(session)) -> [LinkPolicy.LinkLocation] {
        LinkPolicy.locations(for: raw, origin: origin, cwd: cwd, localHosts: localHosts, home: home)
    }

    // regression: a path printed at the end of a sentence kept the period and never opened
    @Test func sentencePunctuationAfterAPathNamesTheLiteralThenEachShorterSpelling() {
        #expect(Self.locations("/tmp/review.md.") == [Self.loc("/tmp/review.md."), Self.loc("/tmp/review.md")])
        #expect(Self.locations("/tmp/a.md?") == [Self.loc("/tmp/a.md?"), Self.loc("/tmp/a.md")])
        #expect(Self.locations("/tmp/a.md;") == [Self.loc("/tmp/a.md;"), Self.loc("/tmp/a.md")])
        #expect(Self.locations("/tmp/a.md?!") == [Self.loc("/tmp/a.md?!"), Self.loc("/tmp/a.md?"), Self.loc("/tmp/a.md")])
        #expect(Self.locations("~/a.md.") == [Self.loc(Self.home + "/a.md."), Self.loc(Self.home + "/a.md")])
        #expect(Self.locations("src/a.md.", cwd: "/w") == [Self.loc("/w/src/a.md."), Self.loc("/w/src/a.md")])
        #expect(Self.locations("file:///tmp/a.md.") == [Self.loc("/tmp/a.md."), Self.loc("/tmp/a.md")])
    }

    @Test(arguments: ["/net.", "/net/host/a.md.", "/Network.", "//host/share/a.md.", "/tmp/../net/a.md."])
    func aTrimmedSpellingInsideARefusedRootIsNeverOffered(_ raw: String) {
        #expect(!Self.locations(raw).contains { LinkPolicy.isAutomountPath($0.path) || $0.path.hasPrefix("//") })
    }

    @Test(arguments: ["/net/x/a.go:3", "/Network/a.go:3", "/tmp/../net/x/a.go:3",
                      "//host/share/a.go:3", "/System/Volumes/Data/home/me/a.go:3"])
    func refusedAbsolutePathsOfferNothingToStat(_ raw: String) {
        #expect(Self.locations(raw, cwd: "/w").isEmpty)
    }

    @Test(arguments: [("./notes.md:12", ["/w/notes.md"], 12),
                      ("./a.go:42", ["/w/a.go", "/w/a.go:42"], nil)] as [(String, Set<String>, Int?)])
    func aClickNamesItsLineUnlessAFileIsSpelledThatWay(_ raw: String, _ files: Set<String>, _ line: Int?) {
        let resolved = LinkPolicy.resolvedLink(for: raw, candidates: Self.locations(raw, cwd: "/w"), mode: .overlay,
                                               origin: .pane(Self.session)) { files.contains($0) }
        #expect(resolved.line == line)
        #expect(resolved.route.localFile != nil)
    }

    #if os(macOS)

    #else

    // regression: the macOS auto_home root refused every Linux user's files, so a click in agterm-server's panes opened nothing
    @Test func aHomePathIsAnOrdinaryFileOnLinux() {
        #expect(Self.locations("./notes.md:3", cwd: "/home/agterm").contains { $0.path == "/home/agterm/notes.md" })
        #expect(LinkPolicy.disposition(for: "file:///home/agterm/x.bin", localHosts: Self.localHosts)
            == .reveal(URL(fileURLWithPath: "/home/agterm/x.bin", isDirectory: false)))
    }

    #endif

    // MARK: click intent

    @Test func openerFileTakesOnlyAPlainClickOnADetectedLinkToAPreviewRoute() {
        let file = URL(fileURLWithPath: "/tmp/a.md", isDirectory: false)
        let session = UUID()
        let previews: [LinkPolicy.Route] = [
            .image(file, session: session), .markdown(file, session: session, sizePercent: nil),
            .document(file, session: session, sizePercent: 95), .pdf(file, session: session, sizePercent: 95),
            .text(LinkPolicy.TextLink(url: file, line: 3, session: session, sizePercent: nil)),
        ]
        for route in previews {
            #expect(LinkPolicy.openerFile(for: route, source: .detected, intent: .normal) == file)
            for source in [LinkPolicy.ClickSource.osc8, .other] {
                #expect(LinkPolicy.openerFile(for: route, source: source, intent: .normal) == nil)
            }
            for intent in [LinkPolicy.ClickIntent.browser, .reveal] {
                #expect(LinkPolicy.openerFile(for: route, source: .detected, intent: intent) == nil)
            }
        }
        let others: [LinkPolicy.Route] = [
            .reveal(file), .browser(URL(string: "https://example.com")!),
            .overlay(URL(string: "https://example.com")!, session: session, sizePercent: nil),
            .forwardRemote("/tmp/a.md", session: session), .selectSession(session), .ignore,
        ]
        for route in others {
            #expect(LinkPolicy.openerFile(for: route, source: .detected, intent: .normal) == nil)
        }
    }
}
