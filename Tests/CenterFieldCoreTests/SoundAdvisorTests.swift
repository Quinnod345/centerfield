import XCTest
@testable import CenterFieldCore

final class SoundAdvisorTests: XCTestCase {
    func testCatalogContainsDistinctValidAudibleCurvesWithHeadroom() {
        XCTAssertEqual(SoundPreset.all.count, 49)
        XCTAssertEqual(Set(SoundPreset.all.map(\.id)).count, SoundPreset.all.count)
        XCTAssertEqual(Set(SoundPreset.all.map(\.eq)).count, SoundPreset.all.count)
        var bounds = 0.0
        for preset in SoundPreset.all {
            let response = preset.eq.response()
            XCTAssertTrue(preset.eq.active && preset.eq.valid, preset.id)
            var changes = 0
            for i in 0...1440 {
                let db = response.decibels(at: 20 * pow(1000, Double(i)/1440))
                XCTAssertTrue(db.isFinite)
                bounds = max(db,bounds)
                if abs(db) > 0.5 { changes += 1 }
            }
            XCTAssertGreaterThan(changes, 10)
        }
        XCTAssertLessThan(bounds, 0.05)
        print("Curves \(SoundPreset.all.count), maximum positive overshoot \(bounds) dB")
    }

    func testHeldOutContextNames() {
        let targets: [(String, String)] = [
            ("Studio B • USB vocal chain", "spoken"), ("Taylor narration track", "proximity"),
            ("Shure MV7 Plus", "spoken"), ("2026 Zoom Webinar", "conference"),
            ("Discord Guest 4", "remote"), ("Microsoft Teams classic", "conference"),
            ("Personal FaceTime audio", "speakerphone"), ("Spotify Premium", "full-range"),
            ("Tidal Hi-Fi", "kick"), ("Sunday vinyl session", "acoustic"),
            ("Acoustic guitar DI", "acoustic"), ("IINA nightly", "screen"),
            ("Plex media server", "score"), ("Basement Cinema · 7ch", "screen"),
            ("Denon X3800H", "apartment"), ("Ceiling west", "height"),
            ("7.1 rear pair", "side"), ("Surrounds B", "diffuse"),
            ("Midnight audiobook", "whisper"), ("Front centre speaker", "dialog"),
            ("Quinn’s AirPods Pro", "phones"), ("Bose QC45 headphones", "sealed"),
            ("Kitchen HomePod mini", "small"), ("Work MacBook speakers", "laptop"),
            ("Under couch sub", "sub80"), ("Theater subwoofer", "sub100"),
            ("Overhead height channels", "satellite"), ("Stage left buzz", "hum60"),
            ("HVAC noise", "rumble"), ("Ableton Suite", "smooth")
        ]
        var hits = 0
        for (name, expected) in targets {
            let track = FieldSource(name: name, kind: .application("dev.test.source"))
            let context = SoundContext(target: .source(track.id), field: .init(sources: [track]), inventory: Inventory())
            let ids = context.suggestions().map(\.id)
            if ids.contains(expected) { hits += 1 } else { print("No top-three match for \(name): \(expected), \(ids)") }
        }
        print("Held-out context recommendations \(hits)/\(targets.count)")
        XCTAssertGreaterThanOrEqual(Double(hits) / Double(targets.count), 0.9)
    }

    func testRolesTakePriorityAndSpeakerSuggestionsLearnOnlyTheirContext() throws {
        let output = Destination(name: "Soundbar", deviceUID: "receiver", map: .fallback(channelCount: 6))
        let input = FieldSource(name: "Music", kind: .application("test.player"))
        var field = Field(sources: [input], outputs: [output])
        field.connect(input.id, to: output.id)
        let bass = SoundContext(target: .channel(output, 2), field: field, inventory: Inventory())
        let center = SoundContext(target: .channel(output, 3), field: field, inventory: Inventory())
        XCTAssertEqual(bass.family, .sub)
        XCTAssertTrue(bass.suggestions().allSatisfy { $0.family == .sub })
        XCTAssertEqual(center.family, .dialogue)
        let pick = try XCTUnwrap(SoundPreset.named("news"))
        var library = ToneLibrary()
        for _ in 0..<60 { library.learn(SoundChoice(pick, for: center)) }
        XCTAssertEqual(library.choices.count, 48)
        XCTAssertEqual(center.suggestions(history: library.choices).first, pick)
        XCTAssertFalse(bass.suggestions(history: library.choices).contains(pick))
        let encoded = try JSONEncoder().encode(library)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(input.name))
        XCTAssertEqual(try JSONDecoder().decode(ToneLibrary.self, from: encoded), library)
    }
}
