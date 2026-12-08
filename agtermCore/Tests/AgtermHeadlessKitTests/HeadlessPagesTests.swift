import Foundation
import Testing
import agtermCore
@testable import AgtermHeadlessKit
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

@MainActor
@Suite(.serialized)
struct HeadlessPagesTests {
    @Test func rebasedOpenWithAPageIsRefusedOnTheHeadlessOrigin() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let request = HeadlessRequests.request(.sessionOverlayOpen, target: fixture.session.id.uuidString) {
            $0.rebased = true
            $0.html = "/tmp/report.html"
        }
        let response = await fixture.actions.respond(to: request)
        #expect(!response.ok)
        #expect(response.error == "session.overlay.open is not available on a headless origin: an --html page is a file on the origin; use --url")
        #expect(fixture.headless.pages.count == 0)
    }

    @Test func rebasedOpenReachesThePresenterWithTheOriginsDirectory() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let presenter = try HeadlessForwarderTests.Presenter(fixture.headless.hub, session: fixture.session.id)
        let request = HeadlessRequests.request(.sessionOverlayOpen, target: fixture.session.id.uuidString) {
            $0.rebased = true
            $0.cwd = "/home/s/repo"
            $0.diff = "main...HEAD"
        }
        let answer = Task { await fixture.actions.respond(to: request) }
        for _ in 0..<200 where presenter.forwards.isEmpty { await Task.yield() }
        let sent = try #require(presenter.forwards.first?.request)
        presenter.reply(ControlResponse(ok: true, result: ControlResult(id: fixture.session.id.uuidString)))
        #expect(await answer.value.ok)
        #expect(sent.args?.rebased == true)
        #expect(sent.args?.cwd == "/home/s/repo")
        #expect(sent.args?.diff == "main...HEAD")
    }

    final class Folder {
        let root: URL
        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("agterm-pages-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
            try "<html>report</html>".write(to: root.appendingPathComponent("report.html"), atomically: true, encoding: .utf8)
            try "body{}".write(to: root.appendingPathComponent("assets/style.css"), atomically: true, encoding: .utf8)
        }
        var path: String { HeadlessPages.realPath(root.path) ?? root.path }
        deinit { try? FileManager.default.removeItem(at: root) }
    }

    private func token(_ publication: HeadlessPages.Publication) throws -> String {
        guard case .published(let token, _) = publication else { throw Failure(publication) }
        return token
    }

    struct Failure: Error { let publication: HeadlessPages.Publication; init(_ p: HeadlessPages.Publication) { publication = p } }

    // MARK: The page table

    @Test func aPageIsServedFromItsFolderByDefault() throws {
        let folder = try Folder()
        let pages = HeadlessPages()

        let publication = pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID())

        let token = try token(publication)
        #expect(publication == .published(token: token, path: "report.html"))
        #expect(pages.file(forPath: "/\(token)/assets/style.css") == folder.path + "/assets/style.css")
    }

    @Test func cwdWidensTheServedRootAndTheURLKeepsTheSubfolder() throws {
        let folder = try Folder()
        try "<p>" .write(toFile: folder.path + "/assets/page.html", atomically: true, encoding: .utf8)
        let pages = HeadlessPages()

        let publication = pages.publish(file: folder.path + "/assets/page.html", grantRoot: folder.path, session: UUID())

        let token = try token(publication)
        #expect(publication == .published(token: token, path: "assets/page.html"))
        #expect(pages.file(forPath: "/\(token)/report.html") == folder.path + "/report.html")
    }

    @Test func unservableFilesAreRefusedWithTheMacsText() throws {
        let folder = try Folder()
        let other = try Folder()
        let pages = HeadlessPages()

        #expect(pages.publish(file: "report.html", grantRoot: nil, session: UUID()) == .refused("html file must be an absolute path"))
        #expect(pages.publish(file: folder.path + "/missing.html", grantRoot: nil, session: UUID())
            == .refused("html file not found: \(folder.path)/missing.html"))
        #expect(pages.publish(file: folder.path + "/report.html", grantRoot: other.path, session: UUID())
            == .refused("html file is outside cwd"))
        #expect(pages.count == 0)
    }

    @Test(arguments: ["/../report.html", "/assets/../../etc/passwd", "/%2e%2e/%2e%2e/etc/passwd", "/missing.css", "/", "/assets"])
    func pathsOutsideTheFolderOrNotFilesResolveToNothing(_ suffix: String) throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let token = try token(pages.publish(file: folder.path + "/assets/style.css", grantRoot: nil, session: UUID()))

        #expect(pages.file(forPath: "/\(token)\(suffix)") == nil)
    }

    @Test func aSymlinkOutOfTheFolderAndAnUnknownTokenResolveToNothing() throws {
        let folder = try Folder()
        let outside = try Folder()
        try FileManager.default.createSymbolicLink(atPath: folder.path + "/escape.html", withDestinationPath: outside.path + "/report.html")
        let pages = HeadlessPages()
        let token = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))

        #expect(pages.file(forPath: "/\(token)/escape.html") == nil)
        #expect(pages.file(forPath: "/\(UUID().uuidString.lowercased())/report.html") == nil)
        #expect(pages.file(forPath: "/\(token)/report.html?reload=1") == folder.path + "/report.html")
    }

    @Test func closingASessionAndTheLimitDropPages() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let session = UUID()
        let first = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: session))
        _ = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))

        pages.forget(session: session)

        #expect(pages.file(forPath: "/\(first)/report.html") == nil)
        #expect(pages.count == 1)
        for _ in 0..<HeadlessPages.limit { _ = pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()) }
        #expect(pages.count == HeadlessPages.limit)
    }

    // MARK: The HTTP server

    @Test func theServerAnswersGetHeadAndRefusesOtherMethods() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let server = PageServer(pages: pages, host: "127.0.0.1", port: 0)
        defer { server.stop() }
        let token = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        #expect(server.ensureListening() == nil)

        let get = try fetch(server.port, "GET /\(token)/report.html HTTP/1.1\r\nHost: x\r\n\r\n")
        let css = try fetch(server.port, "GET /\(token)/assets/style.css HTTP/1.1\r\n\r\n")
        let head = try fetch(server.port, "HEAD /\(token)/report.html HTTP/1.1\r\n\r\n")

        #expect(get.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(get.contains("Content-Type: text/html; charset=utf-8\r\n"))
        #expect(get.contains("Cache-Control: no-store\r\n"))
        #expect(get.hasSuffix("\r\n\r\n<html>report</html>"))
        #expect(css.contains("Content-Type: text/css; charset=utf-8\r\n"))
        #expect(head.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(head.contains("Content-Length: 19\r\n"))
        #expect(head.hasSuffix("\r\n\r\n"))
        #expect(try fetch(server.port, "GET /\(token)/nope.html HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        #expect(try fetch(server.port, "POST /\(token)/report.html HTTP/1.1\r\nContent-Length: 0\r\n\r\n").hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        #expect(try fetch(server.port, "DELETE /\(token)/report.html HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 405 Method Not Allowed\r\n"))
        #expect(try fetch(server.port, "nonsense\r\n\r\n").hasPrefix("HTTP/1.1 400 Bad Request\r\n"))
    }

    @Test func aSubmitIsRecordedOnceForABoundPage() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let token = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))

        #expect(pages.submit(token: token, value: "early") == .unknownPage)
        pages.bind(token: token, page: "page-1")
        #expect(pages.submit(token: token, value: "notes\n") == .recorded)
        #expect(pages.submit(token: token, value: "again") == .alreadySubmitted)
        #expect(pages.submittedValue(page: "page-1") == "notes\n")
        #expect(pages.submittedValue(page: "page-2") == nil)
        #expect(pages.submit(token: "nope", value: "x") == .unknownPage)
    }

    @Test func aDraftIsReplacedDroppedByAnEmptyOneAndEndedByTheSubmit() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let token = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))

        #expect(pages.draft(token: token, value: "early") == .unknownPage)
        pages.bind(token: token, page: "page-1")
        #expect(pages.draft(token: token, value: "one") == .recorded)
        #expect(pages.draft(token: token, value: "two") == .recorded)
        #expect(pages.draftValue(page: "page-1") == "two")
        #expect(pages.draft(token: token, value: "") == .recorded)
        #expect(pages.draftValue(page: "page-1") == nil)
        #expect(pages.draft(token: token, value: "three") == .recorded)
        #expect(pages.submit(token: token, value: "final") == .recorded)
        #expect(pages.draftValue(page: "page-1") == nil)
        #expect(pages.draft(token: token, value: "late") == .alreadySubmitted)
    }

    @Test func sendCountsByBoundToken() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let bound = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        let other = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: bound, page: "page-1")
        pages.bind(token: other, page: "page-2")

        #expect(pages.sent(page: "page-1") == nil)
        #expect(pages.send(token: bound, value: "one") == .recorded)
        #expect(pages.send(token: bound, value: "") == .recorded)
        #expect(pages.send(token: other, value: "elsewhere") == .recorded)

        #expect(pages.sent(page: "page-1")?.count == 2)
        #expect(pages.sent(page: "page-1")?.last == "")
        #expect(pages.sent(page: "page-2")?.count == 1)
        #expect(pages.sent(page: "page-2")?.last == "elsewhere")
    }

    @Test func sendsGoWithTheirPage() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let session = UUID()
        let forgotten = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        let closed = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: session))
        let evicted = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        let ended = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        for (bound, page) in [(forgotten, "forgotten"), (closed, "closed"), (evicted, "evicted"), (ended, "ended")] {
            pages.bind(token: bound, page: page)
            #expect(pages.send(token: bound, value: "notes") == .recorded)
        }

        pages.forget(token: forgotten)
        pages.forget(session: session)
        pages.markEnded(page: "ended")
        // the ended page goes first, then the oldest open one
        for _ in 0..<HeadlessPages.limit { _ = pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()) }

        #expect(pages.sent(page: "forgotten") == nil)
        #expect(pages.sent(page: "closed") == nil)
        #expect(pages.sent(page: "evicted") == nil)
        #expect(pages.sent(page: "ended") == nil)
    }

    @Test func manyOtherSendersDoNotResetAnOpenPagesCount() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let kept = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: kept, page: "kept")
        #expect(pages.send(token: kept, value: "notes") == .recorded)
        for index in 0..<HeadlessPages.limit {
            let other = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
            pages.bind(token: other, page: "page-\(index)")
            #expect(pages.send(token: other, value: "x") == .recorded)
            #expect(pages.submit(token: other, value: "done") == .recorded)
        }

        #expect(pages.sent(page: "kept")?.count == 1)
    }

    @Test func sendBeforeBindIsUnknown() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let token = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))

        #expect(pages.send(token: token, value: "early") == .unknownPage)
        #expect(pages.send(token: "nope", value: "x") == .unknownPage)
        pages.bind(token: token, page: "page-1")
        #expect(pages.sent(page: "page-1") == nil)
    }

    @Test func sendAfterSubmitIsAlreadySubmitted() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let token = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: token, page: "page-1")
        #expect(pages.send(token: token, value: "notes") == .recorded)

        #expect(pages.submit(token: token, value: "final") == .recorded)

        #expect(pages.send(token: token, value: "late") == .alreadySubmitted)
        #expect(pages.sent(page: "page-1") == nil)
    }

    @Test func pushByPageIdPullByToken() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let bound = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        let other = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        let unbound = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: bound, page: "page-1")
        pages.bind(token: other, page: "page-2")

        #expect(pages.push(page: "page-1", value: "a") == .success(1))
        #expect(pages.push(page: "page-1", value: "b") == .success(2))
        #expect(pages.push(page: "page-2", value: "c") == .success(1))
        #expect(pages.push(page: "page-3", value: "x") == .failure(.unknownPage))
        #expect(pages.push(page: "page-1", value: String(repeating: "x", count: PageInbox.valueBytes + 1)) == .failure(.tooLarge))

        #expect(pages.pull(token: bound, after: 1)
            == ControlPageInbox(messages: [ControlPageInboxMessage(seq: 2, value: "b")], last: 2, newest: 2))
        #expect(pages.pull(page: "page-2", after: 0)?.messages == [ControlPageInboxMessage(seq: 1, value: "c")])
        #expect(pages.pull(token: unbound, after: 0) == nil)
        #expect(pages.pull(token: "nope", after: 0) == nil)
        for _ in 0..<PageInbox.keptMessages { _ = pages.push(page: "page-2", value: "m") }
        #expect(pages.pull(page: "page-2", after: 0)?.messages.first?.seq == 2)

        #expect(pages.submit(token: bound, value: "done") == .recorded)
        #expect(pages.push(page: "page-1", value: "late") == .failure(.unknownPage))
        #expect(pages.pull(token: bound, after: 0) == nil)
        pages.markEnded(page: "page-2")
        #expect(pages.push(page: "page-2", value: "late") == .failure(.unknownPage))
        #expect(pages.pull(page: "page-2", after: 0) == nil)
    }

    @Test func anEndedPageIsEvictedBeforeAnOpenOne() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let open = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        let ended = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: open, page: "open")
        pages.bind(token: ended, page: "ended")
        #expect(pages.push(page: "open", value: "kept") == .success(1))
        pages.markEnded(page: "ended")
        for _ in 0..<(HeadlessPages.limit - 2) { _ = pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()) }

        _ = pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID())

        #expect(pages.count == HeadlessPages.limit)
        #expect(pages.file(forPath: "/\(ended)/report.html") == nil)
        #expect(pages.file(forPath: "/\(open)/report.html") != nil)
        #expect(pages.pull(token: open, after: 0)?.messages == [ControlPageInboxMessage(seq: 1, value: "kept")])
    }

    @Test func aSubmittedPageLeavesNoPlaceInTheDraftLimit() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let kept = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: kept, page: "kept")
        #expect(pages.draft(token: kept, value: "typed") == .recorded)

        for index in 0..<HeadlessPages.limit {
            let other = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
            pages.bind(token: other, page: "page-\(index)")
            #expect(pages.draft(token: other, value: "x") == .recorded)
            #expect(pages.submit(token: other, value: "done") == .recorded)
        }

        #expect(pages.draftValue(page: "kept") == "typed")
    }

    @Test func aSubmitOutlivesItsSessionAndItsToken() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let session = UUID()
        let token = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: session))
        pages.bind(token: token, page: "page-1")
        #expect(pages.submit(token: token, value: "notes") == .recorded)

        pages.forget(session: session)
        for _ in 0..<HeadlessPages.limit { _ = pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()) }

        #expect(pages.file(forPath: "/\(token)/report.html") == nil)
        #expect(pages.submittedValue(page: "page-1") == "notes")
    }

    @Test func theLimitDropsASubmittedPageBeforeAnOpenOne() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let waiting = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        let submitted = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: submitted, page: "page-1")
        #expect(pages.submit(token: submitted, value: "notes") == .recorded)
        for _ in 2..<HeadlessPages.limit { _ = pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()) }

        _ = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))

        #expect(pages.count == HeadlessPages.limit)
        #expect(pages.file(forPath: "/\(waiting)/report.html") != nil)
        #expect(pages.file(forPath: "/\(submitted)/report.html") == nil)
    }

    @Test func theServerTakesASubmitForAPublishedPage() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let server = PageServer(pages: pages, host: "127.0.0.1", port: 0)
        defer { server.stop() }
        let first = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        let second = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: first, page: "page-1")
        pages.bind(token: second, page: "page-2")
        #expect(server.ensureListening() == nil)
        let body = "{\"notes\": [\"ü\"]}"

        let submit = try fetch(server.port, "POST /\(first)/.agterm/submit HTTP/1.1\r\nContent-Type: text/plain\r\n"
            + "Content-Length: \(body.utf8.count)\r\n\r\n\(body)")
        let again = try fetch(server.port, "POST /\(first)/.agterm/submit HTTP/1.1\r\nContent-Length: 1\r\n\r\nx")

        #expect(submit.hasPrefix("HTTP/1.1 204 No Content\r\n"))
        #expect(again.hasPrefix("HTTP/1.1 409 Conflict\r\n"))
        #expect(pages.submittedValue(page: "page-1") == body)
        let unknown = UUID().uuidString.lowercased()
        #expect(try fetch(server.port, "POST /\(unknown)/.agterm/submit HTTP/1.1\r\nContent-Length: 1\r\n\r\nx")
            .hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        #expect(try fetch(server.port, "POST /\(second)/.agterm/close HTTP/1.1\r\nContent-Length: 0\r\n\r\n")
            .hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        #expect(try fetch(server.port, "POST /\(second)/.agterm/submit HTTP/1.1\r\nContent-Length: \(PageServer.bodyLimit + 1)\r\n\r\n")
            .hasPrefix("HTTP/1.1 413 Content Too Large\r\n"))
        #expect(try fetch(server.port, "PUT /\(second)/.agterm/submit HTTP/1.1\r\nContent-Length: 0\r\n\r\n")
            .hasPrefix("HTTP/1.1 405 Method Not Allowed\r\n"))
        #expect(pages.submittedValue(page: "page-2") == nil)
    }

    @Test func theServerTakesRepeatedDraftsUntilTheSubmit() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let server = PageServer(pages: pages, host: "127.0.0.1", port: 0)
        defer { server.stop() }
        let token = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: token, page: "page-1")
        #expect(server.ensureListening() == nil)

        for value in ["a", "ab"] {
            #expect(try fetch(server.port, "POST /\(token)/.agterm/draft HTTP/1.1\r\nContent-Length: \(value.utf8.count)\r\n\r\n\(value)")
                .hasPrefix("HTTP/1.1 204 No Content\r\n"))
        }
        #expect(pages.draftValue(page: "page-1") == "ab")
        #expect(pages.submit(token: token, value: "final") == .recorded)
        #expect(try fetch(server.port, "POST /\(token)/.agterm/draft HTTP/1.1\r\nContent-Length: 1\r\n\r\nx")
            .hasPrefix("HTTP/1.1 409 Conflict\r\n"))
    }

    @Test func postSendAnswers204() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let server = PageServer(pages: pages, host: "127.0.0.1", port: 0)
        defer { server.stop() }
        let bound = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        let unbound = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: bound, page: "page-1")
        #expect(server.ensureListening() == nil)

        for value in ["{\"notes\":[]}", ""] {
            #expect(try fetch(server.port, "POST /\(bound)/.agterm/send HTTP/1.1\r\nContent-Length: \(value.utf8.count)\r\n\r\n\(value)")
                .hasPrefix("HTTP/1.1 204 No Content\r\n"))
        }
        #expect(pages.sent(page: "page-1")?.count == 2)
        #expect(pages.sent(page: "page-1")?.last == "")
        #expect(try fetch(server.port, "POST /\(unbound)/.agterm/send HTTP/1.1\r\nContent-Length: 1\r\n\r\nx")
            .hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        #expect(pages.submit(token: bound, value: "final") == .recorded)
        #expect(try fetch(server.port, "POST /\(bound)/.agterm/send HTTP/1.1\r\nContent-Length: 1\r\n\r\nx")
            .hasPrefix("HTTP/1.1 409 Conflict\r\n"))
    }

    private func inbox(_ reply: String) throws -> ControlPageInbox? {
        let body = try #require(reply.components(separatedBy: "\r\n\r\n").last)
        return try JSONDecoder().decode(ControlResult.self, from: Data(body.utf8)).pageInbox
    }

    @Test func getPullAnswersJsonAfterTheCursor() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let server = PageServer(pages: pages, host: "127.0.0.1", port: 0)
        defer { server.stop() }
        let bound = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: bound, page: "page-1")
        _ = pages.push(page: "page-1", value: "a")
        _ = pages.push(page: "page-1", value: "b")
        #expect(server.ensureListening() == nil)

        let after = try fetch(server.port, "GET /\(bound)/.agterm/pull?after=1 HTTP/1.1\r\nHost: x\r\n\r\n")
        #expect(after.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(after.contains("Content-Type: application/json\r\n"))
        #expect(try inbox(after) == ControlPageInbox(messages: [ControlPageInboxMessage(seq: 2, value: "b")], last: 2, newest: 2))
        #expect(try inbox(try fetch(server.port, "GET /\(bound)/.agterm/pull HTTP/1.1\r\n\r\n"))?.messages.map(\.seq) == [1, 2])
        #expect(try fetch(server.port, "GET /\(bound)/.agterm/pull?after=-1 HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 400 Bad Request\r\n"))
        #expect(try fetch(server.port, "GET /\(bound)/.agterm/pull?after=x HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 400 Bad Request\r\n"))
    }

    @Test func getPullUnknownTokenIs404() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let server = PageServer(pages: pages, host: "127.0.0.1", port: 0)
        defer { server.stop() }
        let unbound = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        #expect(server.ensureListening() == nil)

        #expect(try fetch(server.port, "GET /\(unbound)/.agterm/pull HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        #expect(try fetch(server.port, "GET /nope/.agterm/pull?after=0 HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 404 Not Found\r\n"))
    }

    @Test func getPullIsMatchedBeforeFiles() throws {
        let folder = try Folder()
        try FileManager.default.createDirectory(at: folder.root.appendingPathComponent(".agterm"), withIntermediateDirectories: true)
        try "secret".write(to: folder.root.appendingPathComponent(".agterm/pull"), atomically: true, encoding: .utf8)
        let pages = HeadlessPages()
        let server = PageServer(pages: pages, host: "127.0.0.1", port: 0)
        defer { server.stop() }
        let bound = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        let unbound = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: bound, page: "page-1")
        #expect(server.ensureListening() == nil)

        let served = try fetch(server.port, "GET /\(bound)/.agterm/pull HTTP/1.1\r\n\r\n")
        #expect(served.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(!served.contains("secret"))
        #expect(try inbox(served) == ControlPageInbox(messages: [], last: 0, newest: 0))
        let refused = try fetch(server.port, "GET /\(unbound)/.agterm/pull HTTP/1.1\r\n\r\n")
        #expect(refused.hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        #expect(!refused.contains("secret"))
    }

    @Test func aPostWithoutALengthHasAnEmptyBodyAndATransferEncodingIsRefused() throws {
        let folder = try Folder()
        let pages = HeadlessPages()
        let server = PageServer(pages: pages, host: "127.0.0.1", port: 0)
        defer { server.stop() }
        let chunked = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        let bare = try token(pages.publish(file: folder.path + "/report.html", grantRoot: nil, session: UUID()))
        pages.bind(token: chunked, page: "page-1")
        pages.bind(token: bare, page: "page-2")
        #expect(server.ensureListening() == nil)

        let refused = try fetch(server.port, "POST /\(chunked)/.agterm/submit HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n")
        let empty = try fetch(server.port, "POST /\(bare)/.agterm/submit HTTP/1.1\r\n\r\n")

        #expect(refused.hasPrefix("HTTP/1.1 411 Length Required\r\n"))
        #expect(pages.submittedValue(page: "page-1") == nil)
        #expect(empty.hasPrefix("HTTP/1.1 204 No Content\r\n"))
        #expect(pages.submittedValue(page: "page-2") == "")
    }

    @Test func aHostThatDoesNotResolveIsReportedAndRetried() {
        let server = PageServer(pages: HeadlessPages(), host: "no-such-host.invalid", port: 0)

        #expect(server.ensureListening()?.hasPrefix("cannot resolve no-such-host.invalid") == true)
        #expect(server.ensureListening() != nil)
    }

    @Test func theURLEncodesThePath() {
        #expect(PageServer.url(host: "p4linux.example.ts.net", port: 19510, token: "t", path: "a b/c#d.html")
            == "http://p4linux.example.ts.net:19510/t/a%20b/c%23d.html")
    }

    // MARK: The rewrite

    @Test func anHtmlOpenReachesThePresenterAsAURLOnThisOriginsPageServer() async throws {
        let folder = try Folder()
        let fixture = try HeadlessActionFixture(pageHost: "127.0.0.1")
        defer { fixture.cleanUp() }
        let presenter = try HeadlessForwarderTests.Presenter(fixture.headless.hub, session: fixture.session.id)
        let request = HeadlessRequests.request(.sessionOverlayOpen, target: fixture.session.id.uuidString) {
            $0.html = folder.path + "/report.html"; $0.cwd = folder.path; $0.chromeless = true
            $0.javascript = true; $0.navigation = true; $0.sizePercent = 80
        }

        let answer = Task { await fixture.actions.respond(to: request) }
        for _ in 0..<200 where presenter.forwards.isEmpty { await Task.yield() }
        let sent = try #require(presenter.forwards.first?.request)
        var opened = ControlResult(id: fixture.session.id.uuidString)
        opened.pageID = "page-1"
        presenter.reply(ControlResponse(ok: true, result: opened))

        #expect(await answer.value.result?.pageID == "page-1")
        #expect(sent.args?.html == nil)
        #expect(sent.args?.cwd == nil)
        #expect(sent.args?.chromeless == nil)
        #expect(sent.args?.javascript == true)
        #expect(sent.args?.navigation == true)
        #expect(sent.args?.sizePercent == 80)
        let url = try #require(sent.args?.url)
        let port = try #require(fixture.headless.pageServer?.port)
        #expect(url.hasPrefix("http://127.0.0.1:\(port)/"))
        #expect(url.hasSuffix("/report.html"))
        let path = String(url.dropFirst("http://127.0.0.1:\(port)".count))
        #expect(try fetch(port, "GET \(path) HTTP/1.1\r\n\r\n").hasSuffix("<html>report</html>"))
    }

    @Test func aSubmittedServedPageAnswersItsResultHereWithoutAForward() async throws {
        let folder = try Folder()
        let fixture = try HeadlessActionFixture(pageHost: "127.0.0.1")
        defer { fixture.cleanUp() }
        let presenter = try HeadlessForwarderTests.Presenter(fixture.headless.hub, session: fixture.session.id)
        let target = fixture.session.id.uuidString
        let open = Task { await fixture.actions.respond(to: HeadlessRequests.request(.sessionOverlayOpen, target: target) {
            $0.html = folder.path + "/report.html"
        }) }
        for _ in 0..<200 where presenter.forwards.isEmpty { await Task.yield() }
        let url = try #require(presenter.forwards.first?.request.args?.url)
        let token = String(url.split(separator: "/")[2])
        #expect(fixture.headless.pages.submit(token: token, value: "early") == .unknownPage)
        var opened = ControlResult(id: target)
        opened.pageID = "page-1"
        presenter.reply(ControlResponse(ok: true, result: opened))
        #expect(await open.value.ok)

        #expect(fixture.headless.pages.submit(token: token, value: "notes") == .recorded)
        let result = await fixture.actions.respond(to: ControlRequest(cmd: .sessionOverlayResult, args: ControlArgs(page: "page-1")))

        #expect(result.result?.pageOutcome == ControlHtmlPageOutcome(pageID: "page-1", outcome: .submitted, value: "notes"))
        #expect(presenter.forwards.count == 1)
    }

    /// The Mac's dismissed may carry a draft a caller set there; a submit that crossed the poll still wins.
    @Test(arguments: [(false, nil), (true, nil), (true, "old")] as [(Bool, String?)])
    func aServedPageTheMacDismissedAnswersWithItsDraftOrASubmitThatCrossedThePoll(_ submitDuringPoll: Bool, _ macDraft: String?) async throws {
        let folder = try Folder()
        let fixture = try HeadlessActionFixture(pageHost: "127.0.0.1")
        defer { fixture.cleanUp() }
        let presenter = try HeadlessForwarderTests.Presenter(fixture.headless.hub, session: fixture.session.id)
        let target = fixture.session.id.uuidString
        let open = Task { await fixture.actions.respond(to: HeadlessRequests.request(.sessionOverlayOpen, target: target) {
            $0.html = folder.path + "/report.html"
        }) }
        for _ in 0..<200 where presenter.forwards.isEmpty { await Task.yield() }
        let url = try #require(presenter.forwards.first?.request.args?.url)
        let token = String(url.split(separator: "/")[2])
        var opened = ControlResult(id: target)
        opened.pageID = "page-1"
        presenter.reply(ControlResponse(ok: true, result: opened))
        #expect(await open.value.ok)
        #expect(fixture.headless.pages.draft(token: token, value: "typed") == .recorded)

        let result = Task { await fixture.actions.respond(to: ControlRequest(cmd: .sessionOverlayResult, args: ControlArgs(page: "page-1"))) }
        for _ in 0..<200 where presenter.forwards.count < 2 { await Task.yield() }
        if submitDuringPoll { #expect(fixture.headless.pages.submit(token: token, value: "final") == .recorded) }
        presenter.reply(ControlResponse(ok: true, result: ControlResult(pageOutcome: ControlHtmlPageOutcome(pageID: "page-1", outcome: .dismissed,
                                                                                                           value: macDraft))), to: 1)

        let expected = submitDuringPoll ? ControlHtmlPageOutcome(pageID: "page-1", outcome: .submitted, value: "final")
            : ControlHtmlPageOutcome(pageID: "page-1", outcome: .dismissed, value: "typed")
        #expect(await result.value.result?.pageOutcome == expected)
    }

    @Test func aFailedForwardUnpublishesThePage() async throws {
        let folder = try Folder()
        let fixture = try HeadlessActionFixture(pageHost: "127.0.0.1")
        defer { fixture.cleanUp() }
        let request = HeadlessRequests.request(.sessionOverlayOpen, target: fixture.session.id.uuidString) {
            $0.html = folder.path + "/report.html"
        }

        let response = await fixture.actions.respond(to: request)

        #expect(response.error == "session.overlay.open cannot be forwarded: no Mac is presenting this session")
        #expect(fixture.headless.pages.count == 0)
    }

    @Test func withoutAPageHostAnHtmlOpenIsRefusedByName() async throws {
        let folder = try Folder()
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let request = HeadlessRequests.request(.sessionOverlayOpen, target: fixture.session.id.uuidString) {
            $0.html = folder.path + "/report.html"
        }

        #expect(await fixture.actions.respond(to: request).error
            == "session.overlay.open is not available on a headless origin: an --html page needs AGTERM_HEADLESS_PAGE_HOST")
    }

    @Test func aBadFileAndAMissingTargetAreRefusedBeforeAnythingIsPublished() async throws {
        let fixture = try HeadlessActionFixture(pageHost: "127.0.0.1")
        defer { fixture.cleanUp() }

        let bad = await fixture.actions.respond(to: HeadlessRequests.request(.sessionOverlayOpen,
                                                                             target: fixture.session.id.uuidString) { $0.html = "/no/such/page.html" })
        let untargeted = await fixture.actions.respond(to: ControlRequest(cmd: .sessionOverlayOpen,
                                                                          args: ControlArgs(html: "/no/such/page.html")))

        #expect(bad.error == "html file not found: /no/such/page.html")
        #expect(untargeted.error == "session.overlay.open cannot be forwarded: it needs --target naming a session on this origin")
        #expect(fixture.headless.pages.count == 0)
    }

    @Test func closingTheSessionUnpublishesItsPages() throws {
        let folder = try Folder()
        let fixture = try HeadlessActionFixture(pageHost: "127.0.0.1")
        defer { fixture.cleanUp() }
        guard case .published = fixture.headless.servePage(folder.path + "/report.html", grantRoot: nil,
                                                           session: fixture.session.id) else { throw Failure(.refused("not published")) }

        fixture.headless.closeSession(fixture.session, in: fixture.store)

        #expect(fixture.headless.pages.count == 0)
    }

    /// One request on a fresh connection to 127.0.0.1, read to the end.
    private func fetch(_ port: UInt16, _ request: String) throws -> String {
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        try #require(connected == 0)
        PageServer.sendAll(fd, Data(request.utf8))
        var reply = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &buffer, buffer.count)
            guard count > 0 else { break }
            reply.append(contentsOf: buffer[0..<count])
        }
        return String(decoding: reply, as: UTF8.self)
    }
}
