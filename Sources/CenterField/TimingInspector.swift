import CenterFieldCore
import SwiftUI

struct TimingInspector: View {
    @ObservedObject var model: CenterFieldViewModel
    @ObservedObject var editor: RoomEditor
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LabelPlate("Correction")
                if let speaker = editor.speaker {
                    let time = editor.displayTiming(speaker.address)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(editor.draft.label(editor.seat)).font(.system(size: 18, weight: .semibold))
                        Text("\(editor.draft.output(speaker.output)?.name ?? "Output") · Ch \(speaker.channel + 1)")
                            .font(.system(size: 12)).foregroundStyle(Ink.label)
                    }
                    HStack(spacing: 8) {
                        NumberWell(title: "Delay", value: binding(speaker, \.delayMS), range: 0...SpeakerTiming.maximumMS,
                                   step: 1.0/48, reset: 0, digits: 2, unit: "ms", roomEditor: editor, scrub: 0.5)
                        NumberWell(title: "Trim", value: binding(speaker, \.trimDB), range: -24...12,
                                   step: 0.1, reset: 0, digits: 1, unit: "dB", roomEditor: editor)
                    }.id(speaker.address)
                    DividerLine()
                    VStack(alignment: .leading, spacing: 12) {
                        LabelPlate(editor.verification == nil ? basis(time) : "Sync check")
                        if let arrival = time.arrivalMS {
                            row(editor.verification == nil ? "Arrival" : "Before delay", String(format: "%.2f ms", arrival))
                            row(editor.verification == nil ? "With delay" : "Measured", String(format: "%.2f ms", arrival + time.delayMS), lit: true)
                        }
                        if let level = time.levelDB { row("Level", String(format: "%.1f dB", level)) }
                        if let score = time.confidence { row("Confidence", String(format: "%.0f%%", score*100)) }
                        if time.arrivalMS == nil {
                            Text("Auto sync uses device latency. Measure from your seat to include the room and wireless delay.")
                                .font(.system(size: 12)).lineSpacing(3).foregroundStyle(Ink.label)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if time.delayMS >= 150 {
                        Text("This speaker waits for a slower output. Video may play ahead of the sound.")
                            .font(.system(size: 11.5)).foregroundStyle(Ink.bright).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Button("Clear") { editor.edit { $0.setTiming(.init(), at: speaker.address) } }
                            .buttonStyle(TactileButton()).disabled(editor.draft.timing(speaker.address) == .init())
                        Spacer()
                        if let output = model.field.output(speaker.output) {
                            EQLauncher(model: model, target: .channel(output, speaker.channel))
                        }
                    }
                } else {
                    Text("Select a speaker to adjust its timing and level.").foregroundStyle(Ink.label)
                }
            }.padding(17).frame(maxWidth: .infinity, alignment: .leading)
        }.background(Ink.dark.opacity(0.19))
        .onAppear {
            if editor.speaker == nil, let item = editor.room.speakers.first { editor.select(editor.draft.position(item)) }
        }
    }

    private func binding(_ item: RoomSpeaker, _ key: WritableKeyPath<SpeakerTiming, Double>) -> Binding<Double> {
        Binding(get: { editor.draft.timing(item.address)[keyPath: key] },
                set: { editor.adjust(item.address, key, value: $0) })
    }

    private func row(_ title: String, _ value: String, lit: Bool = false) -> some View {
        HStack {
            Text(title).font(.system(size: 12)).foregroundStyle(Ink.label)
            Spacer()
            Text(value).font(Ink.mono(12)).foregroundStyle(lit ? Ink.bright : Ink.paper)
        }
    }

    private func basis(_ time: SpeakerTiming) -> String {
        switch time.basis {
        case .device: "Device estimate"
        case .microphone: "Microphone"
        case .manual: time.arrivalMS == nil ? "Manual" : "Manual override"
        }
    }
}
