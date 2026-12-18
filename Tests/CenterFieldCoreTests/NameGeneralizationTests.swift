import XCTest
@testable import CenterFieldCore

/// A third list, written after the generic identifier fix. Keep the names,
/// expected uses and denominators separate from the two tuning lists.
final class NameGeneralizationTests: XCTestCase {
    func testOtherNamesLocalizationsAndMissingSignals() {
        let controls: [(String, String, SoundFamily)] = [
            ("Pat’s AirPods Max", "audio.guests", .headphones),
            ("Movies for Monday", "com.io.player", .theater),
            ("Early morning Meet", "net.generic.video", .meeting),
            ("SFX 321", "local.pro.audio", .reference),
            ("Petite", "de.box.player", .reference),
            ("Réunion", "us.zoom.xos", .meeting),
            ("Télé", "com.apple.TV", .theater),
            ("曲库", "com.apple.Music", .music),
            ("Genelec 8030", "desktop.app", .reference),
            ("New SM7B take", "org.booth.player", .speech),
            ("AUX Record 2", "io.example.rec", .reference),
            ("Small speaker 2", "com.shell", .compact),
            ("Wireless cans", "au.wf", .headphones),
            ("Index overhead", "io.player", .surround),
            ("Dolby Dialogue Enhancer", "org.theater", .dialogue),
            ("Cubase Pro 14", "dev.tools", .reference),
            ("My hiss removal", "org.cut", .repair),
            ("Podcast guest 42", "org.video", .speech),
            ("20Hz LFE demo", "local.sound", .sub),
            ("Call backup", "org.storage", .meeting),
            ("Plexamp", "tv.plex.plexamp", .music),
            ("Grundig kitchen speaker", "air.sample", .compact),
            ("128kHz mastering suite", "dev.tools", .reference),
            ("Sofa sub bass", "com.audio.link", .sub),
            ("New Beats headphones", "test.sink", .headphones),
            ("Winamp", "app.amp.winamp", .music),
            ("E-mail conference", "demo.web", .meeting),
            ("Rear speakers B", "usb.multi", .surround),
            ("Sunday news reader", "pk.feed", .dialogue),
            ("Ground loop hum", "com.power", .repair)
        ]
        var correct = 0
        for (name, id, expected) in controls {
            let signal = FieldSource(name: name, kind: .application(id))
            let context = SoundContext(target: .source(signal.id), field: Field(sources: [signal]), inventory: Inventory())
            if context.suggestions().contains(where: { $0.family == expected }) { correct += 1 }
            else { print("No expected family for \(name): expected \(expected), got \(context.family)") }
        }
        print("Alternate name top-three families \(correct)/\(controls.count)")
        XCTAssertGreaterThanOrEqual(Double(correct)/Double(controls.count), 0.90)
    }
}
