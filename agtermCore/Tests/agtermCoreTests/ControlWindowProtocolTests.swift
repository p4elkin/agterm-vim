import Foundation
import Testing
@testable import agtermCore

/// Wire format for the window commands and `ControlWindowNode`: what each field round-trips as and which
/// ones are omitted when nil. Split out of `ControlProtocolTests` for the swiftlint file limit.
/// Wire format for the window commands and `ControlWindowNode`: what each field round-trips as and which
/// ones are omitted when nil. Split out of `ControlProtocolTests` for the swiftlint file limit.
struct ControlWindowProtocolTests {
    private func roundTrip(_ response: ControlResponse) throws -> ControlResponse {
        let data = try JSONEncoder().encode(response)
        return try JSONDecoder().decode(ControlResponse.self, from: data)
    }

    private func roundTrip(_ request: ControlRequest) throws -> ControlRequest {
        let data = try JSONEncoder().encode(request)
        return try JSONDecoder().decode(ControlRequest.self, from: data)
    }

    @Test func windowNodeRoundTripsWithPerWindowFields() throws {
        let node = ControlWindowNode(id: "w1", name: "work", open: true, active: true, autoFollowMs: 5000,
                                     recencyDwellMs: 10_000, sidebarVisible: true)
        let response = ControlResponse(ok: true, result: ControlResult(windows: [node]))
        let decoded = try roundTrip(response)
        #expect(decoded == response)
        #expect(decoded.result?.windows?.first?.autoFollowMs == 5000)
        #expect(decoded.result?.windows?.first?.recencyDwellMs == 10_000)
        #expect(decoded.result?.windows?.first?.sidebarVisible == true)
    }

    @Test func windowNodeOmitsPerWindowFieldsWhenNil() throws {
        let node = ControlWindowNode(id: "w1", name: "work", open: true, active: false)
        let json = String(data: try JSONEncoder().encode(node), encoding: .utf8) ?? ""
        #expect(!json.contains("autoFollowMs"), "a nil autoFollowMs must be omitted from the JSON; got \(json)")
        #expect(!json.contains("recencyDwellMs"),
                "a nil recencyDwellMs must be omitted from the JSON; got \(json)")
        #expect(!json.contains("sidebarVisible"), "a nil sidebarVisible must be omitted from the JSON; got \(json)")
        let decoded = try JSONDecoder().decode(ControlWindowNode.self, from: Data(json.utf8))
        #expect(decoded.autoFollowMs == nil)
        #expect(decoded.recencyDwellMs == nil)
        #expect(decoded.sidebarVisible == nil)
    }

    @Test func windowNodeRoundTripsWithParkedHidden() throws {
        let node = ControlWindowNode(id: "w1", name: "work", open: true, active: true, parkedHidden: true)
        let response = ControlResponse(ok: true, result: ControlResult(windows: [node]))
        let decoded = try roundTrip(response)
        #expect(decoded == response)
        #expect(decoded.result?.windows?.first?.parkedHidden == true)
    }

    @Test func windowNodeOmitsParkedHiddenWhenNil() throws {
        let node = ControlWindowNode(id: "w1", name: "work", open: false, active: false)
        let json = String(data: try JSONEncoder().encode(node), encoding: .utf8) ?? ""
        #expect(!json.contains("parkedHidden"), "a nil parkedHidden must be omitted from the JSON; got \(json)")
        let decoded = try JSONDecoder().decode(ControlWindowNode.self, from: Data(json.utf8))
        #expect(decoded.parkedHidden == nil)
    }
}
