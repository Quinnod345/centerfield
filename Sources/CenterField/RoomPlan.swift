import CenterFieldCore
import SwiftUI

struct RoomPlan: View {
    @ObservedObject var model: CenterFieldViewModel
    @ObservedObject var editor: RoomEditor
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var drag: Drag?
    private struct Drag {
        let origin: RoomSeat
        let point: CGPoint
        let target: RoomSeat?
    }
    private var draft: RoomDraft { editor.preview ?? editor.draft }
    private var seats: [RoomSeat] { draft.seats }
    private var activeAddress: SpeakerAddress? { editor.sounding?.address ?? model.testingSpeaker }
    private var active: RoomSeat? { activeAddress.flatMap(draft.assigned).map(draft.position) }

    var body: some View {
        VStack(spacing: 0) {
            if draft.room.layout == .everywhere && !seats.isEmpty {
                GeometryReader { outer in
                    let h = max(outer.size.height, 88 * CGFloat(draft.included.count))
                    ScrollView {
                        diagram(RoomGeometry(size: CGSize(width: outer.size.width, height: h), seats: seats))
                            .frame(height: h)
                    }
                }
            } else {
                GeometryReader { proxy in
                    diagram(RoomGeometry(size: proxy.size, seats: seats))
                }
            }
            hint.frame(height: 35)
        }
        .background(DeskGrid(showGrid: model.preferences.showGrid))
        .clipped()
        .allowsHitTesting(!editor.previewing)
        .animation(reduced ? nil : DeskMotion.toggle, value: editor.previewing)
        .onDisappear { drag = nil; editor.hover = nil }
        .onChange(of: seats) { _, _ in drag = nil; editor.hover = nil }
    }

    private func diagram(_ geometry: RoomGeometry) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if geometry.zoned {
                ForEach(draft.included) { device in
                    let y = geometry.point(.init(role: .left, zone: device.id)).y
                    VStack(spacing: 6) {
                        Text(device.name).lineLimit(1).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(editor.hoverDevice == device.id ? Ink.bright : Ink.paper)
                        HStack(spacing: 7) {
                            Rectangle().fill(.white.opacity(0.095)).frame(height: 1)
                            Text(device.channels == 1 ? "MONO" : "STEREO").tracking(1.3).font(Ink.mono(10)).foregroundStyle(Ink.secondary)
                            Rectangle().fill(.white.opacity(0.095)).frame(height: 1)
                        }
                    }.frame(width: max(120, geometry.size.width - 212))
                        .position(x: geometry.center.x, y: y + 6)
                }
            } else {
                RoomFloor(geometry: geometry)
                RoomBeams(geometry: geometry, editor: editor, active: active,
                          destination: drag?.target, moving: drag?.origin)
                ZStack {
                    Circle().fill(Ink.dark).shadow(color: .black.opacity(0.46), radius: 4, y: 4)
                    Circle().strokeBorder(.white.opacity(0.16))
                    Image(systemName: editor.page == .measure ? "mic.fill" : "person.fill")
                        .font(.system(size: 19)).foregroundStyle(active == nil ? Ink.label : Ink.bright)
                    Circle().fill(Ink.accent).frame(width: 4, height: 4).offset(y: -20)
                }.frame(width: 43, height: 43).position(geometry.center)
                    .accessibilityLabel("Listening position")
            }
            if let drag {
                let origin = geometry.point(drag.origin)
                let end = drag.target.map(geometry.point) ?? drag.point
                let bend: CGFloat = (origin.y + end.y) < 2 * geometry.center.y ? 1 : -1
                Path { path in
                    path.move(to: origin)
                    path.addQuadCurve(to: end, control: CGPoint(x: (origin.x + end.x) / 2,
                                      y: (origin.y + end.y) / 2 + bend * min(86, abs(origin.x - end.x) * 0.41)))
                }.stroke(Ink.accent.opacity(0.9), style: .init(lineWidth: 1.5, dash: [4, 4]))
                    .allowsHitTesting(false)
            }
            ForEach(seats) { item in
                position(item, geometry)
            }
            if let drag {
                let end = drag.target.map(geometry.point) ?? drag.point
                RoomCabinet(angle: geometry.aim(drag.target ?? drag.origin), role: drag.origin.role,
                            assigned: true, lit: true, highlighted: true, playing: false)
                    .scaleEffect(reduced ? 1 : 1.16).shadow(color: .black.opacity(0.65), radius: 8, y: 6)
                    .position(end)
                    .animation(reduced ? nil : DeskMotion.reveal, value: drag.target)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private func position(_ item: RoomSeat, _ geometry: RoomGeometry) -> some View {
        let point = geometry.point(item)
        let speaker = draft.speaker(item)
        let test = active == item
        let selected = editor.previewing ? speaker != editor.draft.speaker(item) :
            test || (editor.seat == item && active == nil && drag == nil)
        let hover = drag?.target == item || (drag == nil && (editor.hover == item ||
            (speaker != nil && editor.hoverDevice == speaker?.output)))
        let role = item.zone.flatMap(draft.output)?.channels == 1 ? "M" : item.role.shortName
        let status = speaker.map { "\(draft.output($0.output)?.name ?? "Output"), channel \($0.channel + 1)" } ?? "Unassigned"
        Button { editor.select(item) } label: {
            ZStack {
                if drag?.target == item {
                    Circle().strokeBorder(Ink.bright, lineWidth: 2).frame(width: 50, height: 50)
                }
                RoomCabinet(angle: geometry.aim(item), role: item.role, assigned: speaker != nil,
                            lit: selected, highlighted: hover, playing: test)
                    .scaleEffect(!reduced && hover && drag == nil ? 1.105 : 1)
                    .animation(reduced ? nil : DeskMotion.reveal, value: hover)
                    .opacity(drag?.origin == item || drag?.target == item ? 0.28 : 1)
                VStack(spacing: 2) {
                    HStack(spacing: 4) {
                        Text(role).foregroundStyle(selected || hover ? Ink.bright : Ink.paper)
                        if let speaker {
                            Text("\(speaker.channel + 1)").foregroundStyle(Ink.secondary)
                        }
                    }.font(Ink.mono(11.5, .semibold))
                    if model.isRouteActive, let speaker, model.field.output(speaker.output) != nil {
                        SignalMeter(bank: model.meters, id: speaker.output, channel: speaker.channel, segments: 10)
                            .frame(width: 36, height: 3)
                    }
                }.position(x: 32, y: 60)
            }.frame(width: 64, height: 71).contentShape(.rect)
        }
        .buttonStyle(DeskPress(lightsOnHover: false))
        .overlay {
            if speaker != nil && editor.page == .layout && !editor.previewing && editor.draft.recheck == nil {
                Grip(cursor: .openHand, identifier: "Room \(item.role.rawValue) \(item.zone?.uuidString ?? "")",
                     cancelled: { drag = nil; editor.hover = nil }, click: { _ in editor.select(item) },
                     move: { contact in
                        let p = CGPoint(x: point.x + contact.translation.width, y: point.y + contact.translation.height)
                        if drag == nil { model.stopChannelTest() }
                        drag = Drag(origin: item, point: p, target: geometry.nearest(to: p, from: item))
                     }, end: { contact in
                        let p = CGPoint(x: point.x + contact.translation.width, y: point.y + contact.translation.height)
                        if let destination = geometry.nearest(to: p, from: item) { editor.swap(item, destination) }
                        drag = nil
                        editor.hover = nil
                     })
            }
        }
        .accessibilityLabel(draft.label(item)).accessibilityValue(status).accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { over in
            guard !model.measuring else { return }
            if over { editor.hover = item } else if editor.hover == item { editor.hover = nil }
        }
        .disabled(model.measuring)
        .position(point)
    }

    private var instruction: String {
        if editor.previewing && editor.draft.recheck != nil { return "Preview   ·   New channel numbers" }
        if let preview = editor.preview {
            let added = preview.room.speakers.filter { !editor.room.speakers.contains($0) }
            if let first = added.first, added.allSatisfy({ $0.output == first.output }),
               let output = preview.output(first.output) {
                return "\(output.name)   →   " + added.map { $0.role.shortName }.joined(separator: "  ·  ")
            }
            return "\(preview.room.layout.title) preview   ·   \(preview.room.speakers.count) positions"
        }
        if let drag {
            guard let target = drag.target else { return "Drop on a position to move · Esc to cancel" }
            let op = draft.speaker(target) != nil ? "Swap" : "Move"
            return "\(op) \(draft.label(drag.origin)) → \(draft.label(target))"
        }
        if let id = editor.hoverDevice, let out = draft.output(id) {
            let count = editor.room.speakers.filter { $0.output == id }.count
            return count == 0 ? "\(out.name) · No positions assigned" : "\(out.name) · \(count) assigned"
        }
        let item = active ?? editor.hover ?? editor.seat
        guard let speaker = draft.speaker(item), let out = draft.output(speaker.output) else {
            return seats.isEmpty ? "Choose outputs to map" : "\(draft.label(item)) · No channel assigned"
        }
        return "\(draft.label(item))   ·   \(out.name)   ·   Ch \(speaker.channel + 1)"
    }

    private var hint: some View {
        HStack(spacing: 6) {
            if active != nil { Image(systemName: "speaker.wave.2.fill").foregroundStyle(Ink.accent) }
            Text(instruction).lineLimit(1).truncationMode(.middle)
        }.font(.system(size: 12, weight: .medium)).foregroundStyle(drag == nil && !editor.previewing ? Ink.label : Ink.bright)
            .padding(.horizontal, 14).frame(maxWidth: .infinity)
    }
}

private struct RoomBeams: View {
    let geometry: RoomGeometry
    @ObservedObject var editor: RoomEditor
    let active: RoomSeat?
    let destination: RoomSeat?
    let moving: RoomSeat?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced || active == nil)) { time in
            Canvas { context, _ in
                let end = geometry.center
                let progress = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8
                for item in geometry.seats {
                    guard let speaker = (editor.preview ?? editor.draft).speaker(item), item != moving else { continue }
                    let start = geometry.point(item)
                    let selected = (active ?? destination ?? editor.hover ?? editor.seat) == item
                    let focus = editor.previewing ? speaker != editor.draft.speaker(item) :
                        editor.hoverDevice.map { $0 == speaker.output } ?? selected
                    let path = Path { p in p.move(to: start); p.addLine(to: end) }
                    let tint: Color = focus ? Ink.accent : .white
                    if focus {
                        let d = max(1, hypot(end.x - start.x, end.y - start.y))
                        let v = CGSize(width: -(end.y - start.y) / d * 20, height: (end.x - start.x) / d * 20)
                        let beam = Path { p in
                            p.move(to: start)
                            p.addLine(to: CGPoint(x: end.x - v.width, y: end.y - v.height))
                            p.addLine(to: CGPoint(x: end.x + v.width, y: end.y + v.height))
                            p.closeSubpath()
                        }
                        context.fill(beam, with: .linearGradient(.init(colors: [tint.opacity(0.32), tint.opacity(0.015)]),
                                                                  startPoint: start, endPoint: end))
                    }
                    context.stroke(path, with: .color(tint.opacity(focus ? 0.78 : 0.108)),
                                   style: .init(lineWidth: focus ? 1.3 : 1, dash: focus ? [] : [2, 4]))
                    if active == item && !reduced {
                        for index in 0...2 {
                            let k = (progress + Double(index)/3).truncatingRemainder(dividingBy: 1)
                            let p = CGPoint(x: start.x + (end.x - start.x) * k, y: start.y + (end.y - start.y) * k)
                            context.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)),
                                         with: .color(Ink.bright))
                        }
                    }
                }
            }
        }.allowsHitTesting(false)
    }
}
