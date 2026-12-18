import SwiftUI
import CenterFieldCore

struct GroupRouteSuggestion: Identifiable {
    let id: String
    let title: String
    let sources: [Int]
    let destinations: [Int]
    let highPassHz: Float

    var connections: [ChannelConnection] {
        ChannelAutoMapping.sourceMappings(sourceChannels: sources, destinationChannels: destinations)
    }

    func offer(in existing: ChannelSendSet) -> (detail: String, enabled: Bool) {
        let pairs = Set(existing.sends.map {
            ChannelConnection(sourceChannel: $0.sourceChannel, destinationChannel: $0.destinationChannel)
        })
        let fresh = Set(connections.filter { $0.sourceChannel != $0.destinationChannel }).subtracting(pairs).count
        if fresh == 0 { return ("Already added", false) }
        if existing.sends.count + fresh > ChannelSendSet.maxSendCount { return ("Needs \(fresh) free slots", false) }
        let filter = highPassHz > 0 ? "\(Ink.hz(highPassHz)) high-pass" : "Full range"
        return ("\(fresh) new \(fresh == 1 ? "send" : "sends") · \(filter)", true)
    }
}

struct GroupRoutingMenu: View {
    @ObservedObject var model: CenterFieldViewModel
    var body: some View {
        let choices = model.groupRouteSuggestions
        DeskPicker(label: "Quick route", symbol: "arrow.triangle.branch", width: 290,
                   note: choices.isEmpty ? "Choose an output with mapped front, center or surround speakers." :
                       "Adds copies at −18 dB. Existing sends keep their levels and filters.",
                   choices: choices.map { suggestion in
            let offer = suggestion.offer(in: model.settings.channelSends)
            return DeskChoice(id: suggestion.id, title: suggestion.title, detail: offer.detail, enabled: offer.enabled) {
                model.addGroupRoute(suggestion)
            }
        }).frame(width: 144)
    }
}
