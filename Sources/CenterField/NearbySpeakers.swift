import CenterFieldCore
import SwiftUI

struct FindSpeakersButton: View {
    @ObservedObject var search: AirPlaySearch
    let review: Bool

    private var title: String { search.active ? "Stop search" : "Find speakers" }

    var body: some View {
        Button {
            if search.active { search.stop(); return }
            if review {
                #if STUDIO_QA
                    search.preview()
                #endif
                return
            }
            search.start(localOnly: false)
        } label: {
            HStack(spacing: 7) {
                if search.active { SwitchingIndicator().foregroundStyle(Ink.accent) }
                else { Image(systemName: "airplayaudio") }
                Text(title)
            }.lineLimit(1)
        }.buttonStyle(TactileButton(quiet: true)).accessibilityLabel(title)
            .help(search.active ? "Stop looking for AirPlay speakers. Your audio outputs stay connected." :
                  "Look for AirPlay speakers on the local network for one minute. No audio will play.")
    }
}

struct NearbySpeakers: View {
    @ObservedObject var search: AirPlaySearch
    let inventory: Inventory
    let review: Bool
    let compact: Bool

    static func openSound(review: Bool) {
        guard !review, let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }

    var body: some View {
        if search.phase != .idle {
            VStack(alignment: .leading, spacing: 6) {
                switch search.phase {
                case .searching:
                    let names = search.names(in: inventory)
                    if names.isEmpty {
                        note("Looking for nearby speakers. Make sure they’re awake and on this network.")
                    } else {
                        LabelPlate("Nearby").padding(.leading, 5)
                        ForEach(names, id: \.self) { name in
                            Button { Self.openSound(review: review) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "airplayaudio").foregroundStyle(Ink.label)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(name).font(.system(size: 12.5, weight: .semibold)).lineLimit(2)
                                        Text("Choose in Sound").font(.system(size: 11.5)).foregroundStyle(Ink.label)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(Ink.secondary)
                                }.padding(8).contentShape(.rect)
                            }.buttonStyle(DeskPress()).accessibilityLabel("Choose \(name) in Sound")
                                .help("Choose \(name) in Sound. When it connects, select its audio output here.")
                        }
                    }
                case .denied:
                    note("Allow CenterField in Privacy & Security → Local Network and try again. You can still use Sound.")
                case .unavailable:
                    note("Couldn’t search this network. You can still connect in Sound.")
                case .idle: EmptyView()
                }
            }.padding(.vertical, 6)
        }
    }

    private func note(_ message: String) -> some View {
        Text(message).font(.system(size: compact ? 11.5 : 12)).foregroundStyle(Ink.label)
            .lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, compact ? 8 : 0)
    }
}
