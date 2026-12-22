import Foundation
import Testing

@testable import agtermCore

struct AppSettingsTests {
    @Test func rebasedAppPathRoundTripsAndDefaultsForOlderSettings() throws {
        let settings = AppSettings(rebasedAppPath: "/Applications/Rebased Custom.app")
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.rebasedAppPath == settings.rebasedAppPath)
        #expect(decoded.effectiveRebasedAppPath == "/Applications/Rebased Custom.app")
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).effectiveRebasedAppPath == "/Applications/Rebased.app")
    }

    @Test func rebasedMirrorMaxAgeDaysRoundTrips() throws {
        let settings = AppSettings(rebasedMirrorMaxAgeDays: 30)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.rebasedMirrorMaxAgeDays == 30)
        #expect(decoded.effectiveRebasedMirrorMaxAgeDays == 30)
    }

    @Test(arguments: [("{}", 14), (#"{"rebasedMirrorMaxAgeDays":-3}"#, 14), (#"{"rebasedMirrorMaxAgeDays":0}"#, 0),
                      (#"{"rebasedMirrorMaxAgeDays":1}"#, 1)])
    func rebasedMirrorMaxAgeDaysDefaultsTo14AndKeepsZeroAsNever(_ json: String, _ days: Int) throws {
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)).effectiveRebasedMirrorMaxAgeDays == days)
    }

    @Test func remoteSleepAfterMinutesRoundTrips() throws {
        let settings = AppSettings(remoteSleepAfterMinutes: 45)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.remoteSleepAfterMinutes == 45)
        #expect(decoded.effectiveRemoteSleepAfterMinutes == 45)
    }

    @Test(arguments: [("{}", 30), (#"{"remoteSleepAfterMinutes":-5}"#, 30), (#"{"remoteSleepAfterMinutes":0}"#, 0),
                      (#"{"remoteSleepAfterMinutes":1}"#, 1)])
    func remoteSleepAfterMinutesDefaultsTo30AndKeepsZeroAsNever(_ json: String, _ minutes: Int) throws {
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)).effectiveRemoteSleepAfterMinutes == minutes)
    }

    @Test func recencyDwellTolerantInitFallsBackToTwentySeconds() {
        #expect(AppSettings.RecencyDwell(tolerant: "s5") == .s5)
        #expect(AppSettings.RecencyDwell(tolerant: "immediate") == .immediate)
        #expect(AppSettings.RecencyDwell(tolerant: nil) == .s20)
        #expect(AppSettings.RecencyDwell(tolerant: "") == .s20)
        #expect(AppSettings.RecencyDwell(tolerant: "future") == .s20)
    }

    @Test func recencyDwellMapping() {
        #expect(AppSettings.RecencyDwell.immediate.dwell == nil)
        #expect(AppSettings.RecencyDwell.s5.dwell == 5)
        #expect(AppSettings.RecencyDwell.s10.dwell == 10)
        #expect(AppSettings.RecencyDwell.s20.dwell == 20)
        #expect(AppSettings.RecencyDwell.s30.dwell == 30)
        #expect(AppSettings.RecencyDwell.s60.dwell == 60)
        #expect(AppSettings.RecencyDwell.allCases.filter { $0.dwell == nil } == [.immediate])
    }

    @Test func recencyDwellDefaultsNilAndOmitsFromJSON() throws {
        #expect(AppSettings().recencyDwell == nil)
        let json = String(decoding: try JSONEncoder().encode(AppSettings()), as: UTF8.self)
        #expect(!json.contains("recencyDwell"))
    }

    @Test func recencyDwellRoundTrips() throws {
        let original = AppSettings(recencyDwell: "s60")
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
        #expect(decoded.recencyDwell == "s60")
    }

    /// The one fallback that is not the zero-wait case: an existing settings file predates the key.
    @Test func settingsJSONWithoutRecencyDwellKeyResolvesToTwentySeconds() throws {
        let legacy = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"theme":"Nord"}"#.utf8))
        #expect(legacy.recencyDwell == nil)
        #expect(AppSettings.RecencyDwell(tolerant: legacy.recencyDwell) == .s20)
        #expect(AppSettings.RecencyDwell(tolerant: legacy.recencyDwell).dwell == 20)
    }

    @Test func unknownInterfaceElementDecodesTolerantly() throws {
        // forward-compat rule: an unknown name is dropped from the resolved set and must not fail the
        // whole decode.
        let decoded = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{ "hiddenInterfaceElements": ["scratch", "teleporter"], "fontSize": 16 }"#.utf8))
        #expect(decoded.fontSize == 16)
        #expect(decoded.isInterfaceElementHidden(.scratch))
    }
}
