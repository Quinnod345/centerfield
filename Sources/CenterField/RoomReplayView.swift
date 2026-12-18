import CenterFieldCore
import SwiftUI

extension RoomReplay.Take: DeskTab {
    var title: String { self == .measured ? "Original" : "With delay" }
    var symbol: String { self == .measured ? "mic" : "equal" }
}

/// The room's arrivals, played back on the floor plan. Each speaker sends one
/// ring to the seat and it lands when that speaker was measured to land. Time
/// is the only thing stretched, and nothing here moves unless a take is playing.
struct RoomReplayView: View {
    @ObservedObject var model: CenterFieldViewModel
    @ObservedObject var editor: RoomEditor
    @ObservedObject var stage: CableStage
    let replay: RoomReplay
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var reduced: Bool { DeskMotion.still(reduceMotion) }
    private var draft: RoomDraft { editor.draft }

    var body: some View {
        // A stepped clock has to reach the drawing as a value, or a paused timeline keeps its last frame.
        let frozen = stage.manual
        VStack(spacing: 0) {
            header
            DividerLine()
            TimelineView(.animation(paused: !editor.playing || editor.run == nil || frozen != nil)) { _ in
                let time = frozen ?? stage.now
                VStack(spacing: 0) {
                    GeometryReader { proxy in
                        if draft.room.layout == .everywhere {
                            let height = max(proxy.size.height, 88 * CGFloat(draft.included.count))
                            ScrollView {
                                floor(RoomGeometry(size: CGSize(width: proxy.size.width, height: height), seats: draft.seats), time)
                                    .frame(height: height)
                            }
                        } else {
                            floor(RoomGeometry(size: proxy.size, seats: draft.seats), time)
                        }
                    }
                    DividerLine()
                    ReplayStrip(replay: replay, take: editor.take, run: editor.run, time: time,
                                names: replay.voices.map { name($0) }, reduced: reduced)
                        .frame(height: min(118, 34 + 13 * CGFloat(replay.voices.count)))
                }
            }
        }
        .background(DeskGrid(showGrid: model.preferences.showGrid))
        .clipped()
    }

    private func seat(_ voice: RoomReplay.Voice) -> RoomSeat? { draft.assigned(voice.address).map(draft.position) }

    private func name(_ voice: RoomReplay.Voice) -> String {
        guard let seat = seat(voice) else { return "" }
        return seat.zone.flatMap(draft.output)?.channels == 1 ? "M" : seat.role.shortName
    }

    private var header: some View {
        ZStack {
            HStack(spacing: 10) {
                Button { editor.endReplay() } label: { Label("Timing", systemImage: "chevron.left") }
                    .buttonStyle(TactileButton(quiet: true)).accessibilityLabel("Back to timing")
                    .help("Back to the timing list  Esc")
                Spacer()
                HStack(spacing: 7) {
                    if editor.locked {
                        Image(systemName: "lock.fill").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Ink.bright)
                            .accessibilityLabel("In sync")
                    }
                    Text(String(format: "%.2f ms", replay.spreadMS(editor.take))).font(Ink.mono(12, .semibold))
                        .foregroundStyle(editor.locked ? Ink.bright : Ink.paper)
                    if replay.slow > 1 {
                        Text("\(Int(replay.slow))× slower").font(Ink.mono(11.5)).foregroundStyle(Ink.label)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(editor.locked ? "In sync" : "Arrival spread")
                .accessibilityValue(String(format: "%.2f milliseconds between the first and last speaker", replay.spreadMS(editor.take))
                                    + (replay.slow > 1 ? ", slowed \(Int(replay.slow)) times" : ""))
                .help("Time between the first and last speaker at your seat")
                ToolButton("arrow.counterclockwise", "Play again") { editor.play(editor.take) }
            }
            DeskTabs(name: "Replay take", selection: Binding(get: { editor.take }, set: { editor.play($0) }))
                .frame(width: 236)
        }.padding(.horizontal, 19).frame(height: 58)
    }

    /// Where a seat's speaker is heard. A zoned room has one listener per row.
    private func ear(_ seat: RoomSeat, _ geometry: RoomGeometry) -> CGPoint {
        geometry.zoned ? CGPoint(x: geometry.center.x, y: geometry.point(seat).y) : geometry.center
    }

    private func ears(_ geometry: RoomGeometry) -> [CGPoint] {
        guard geometry.zoned else { return [geometry.center] }
        return geometry.zones.map { ear(.init(role: .left, zone: $0), geometry) }
    }

    @ViewBuilder private func floor(_ geometry: RoomGeometry, _ time: TimeInterval) -> some View {
        let run = editor.run
        let heard = run.map { run in replay.voices.allSatisfy { run.landed($0, at: time) } } ?? false
        ZStack(alignment: .topLeading) {
            Color.clear
            if !geometry.zoned { RoomFloor(geometry: geometry) }
            Canvas { context, _ in
                let began = ProcessInfo.processInfo.systemUptime
                waves(&context, geometry, run, time)
                stage.note(cost: ProcessInfo.processInfo.systemUptime - began)
            }.allowsHitTesting(false).accessibilityHidden(true)
            ForEach(Array(ears(geometry).enumerated()), id: \.offset) { _, point in
                ZStack {
                    Circle().fill(Ink.dark).shadow(color: .black.opacity(0.46), radius: 4, y: 4)
                    Circle().strokeBorder(.white.opacity(0.16))
                    Image(systemName: "person.fill").font(.system(size: 19)).foregroundStyle(heard ? Ink.bright : Ink.label)
                }.frame(width: 43, height: 43).position(point)
                    .accessibilityLabel("Listening position")
            }
            Canvas { context, _ in arrivals(&context, geometry, run, time) }
                .allowsHitTesting(false).accessibilityHidden(true)
            ForEach(draft.seats) { item in
                let speaker = draft.speaker(item)
                let voice = speaker.flatMap { speaker in replay.voices.first { $0.address == speaker.address } }
                let travel = voice.flatMap { voice in run?.travel(voice, at: time) }
                ZStack {
                    // The cabinet flashes as its sound leaves and stays lit once it has landed.
                    RoomCabinet(angle: geometry.aim(item), role: item.role, assigned: speaker != nil,
                                lit: travel == 1, highlighted: false, playing: travel.map { $0 < 0.14 } ?? false)
                    Text(item.zone.flatMap(draft.output)?.channels == 1 ? "M" : item.role.shortName)
                        .font(Ink.mono(11.5, .semibold)).foregroundStyle(travel == 1 ? Ink.bright : Ink.paper)
                        .position(x: 32, y: 60)
                }.frame(width: 64, height: 71).opacity(speaker == nil ? 0.4 : 1).position(geometry.point(item))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(draft.label(item))
                    .accessibilityValue(voice.map { String(format: "%.2f milliseconds", $0.time(editor.take)) } ?? "Unassigned")
            }
        }
    }

    /// The rings on their way. A ring is an arc of the circle its speaker sends out, facing the seat.
    private func waves(_ context: inout GraphicsContext, _ geometry: RoomGeometry, _ run: ReplayRun?, _ time: TimeInterval) {
        for voice in replay.voices {
            guard let seat = seat(voice) else { continue }
            let from = geometry.point(seat), to = ear(seat, geometry)
            var beam = Path()
            beam.move(to: from)
            beam.addLine(to: to)
            context.stroke(beam, with: .color(.white.opacity(0.108)), style: .init(lineWidth: 1, dash: [2, 4]))
            guard !reduced, let run, let progress = run.travel(voice, at: time), progress < 1 else { continue }
            let distance = hypot(to.x - from.x, to.y - from.y)
            let heading = atan2(to.y - from.y, to.x - from.x)
            for trail in 0 ..< 3 {
                let radius = CGFloat(progress) * distance - CGFloat(trail) * 8
                guard radius > 16 else { continue }
                let half = min(0.55, 19 / radius)
                var arc = Path()
                arc.addArc(center: from, radius: radius, startAngle: .radians(heading - half),
                           endAngle: .radians(heading + half), clockwise: false)
                let ink = trail == 0 ? Ink.bright.opacity(0.95) : Ink.accent.opacity(0.42 / Double(trail))
                context.stroke(arc, with: .color(ink), style: .init(lineWidth: trail == 0 ? 2.2 : 1.4, lineCap: .round))
            }
        }
    }

    /// What has reached the seat: a mark facing each speaker that has landed,
    /// and the ring that closes when the room is in step.
    private func arrivals(_ context: inout GraphicsContext, _ geometry: RoomGeometry, _ run: ReplayRun?, _ time: TimeInterval) {
        guard let run else { return }
        func circle(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }
        let rest = DeskMotion.lock.to
        for voice in replay.voices {
            guard let seat = seat(voice), run.landed(voice, at: time) else { continue }
            let from = geometry.point(seat), to = ear(seat, geometry)
            let facing = atan2(from.y - to.y, from.x - to.x)
            var mark = Path()
            mark.addArc(center: to, radius: rest, startAngle: .radians(facing - 0.2), endAngle: .radians(facing + 0.2), clockwise: false)
            context.stroke(mark, with: .color(Ink.bright), style: .init(lineWidth: 2.4, lineCap: .round))
            let since = time - run.lands(voice)
            guard !reduced, since < DeskMotion.landing.duration else { continue }
            let p = CGFloat(since / DeskMotion.landing.duration)
            let radius = DeskMotion.landing.from + (DeskMotion.landing.to - DeskMotion.landing.from) * (1 - pow(1 - p, 3))
            context.stroke(circle(to, radius), with: .color(Ink.bright.opacity(0.7 * pow(1 - p, 1.5))), lineWidth: 1.8 - p)
        }
        guard run.locks, time >= run.lastLanding else { return }
        let p = reduced ? 1 : CGFloat(min(1, (time - run.lastLanding) / DeskMotion.lock.duration))
        let eased = 1 - pow(1 - p, 3)
        let radius = DeskMotion.lock.from + (rest - DeskMotion.lock.from) * eased
        for point in ears(geometry) {
            if p < 1 {
                var glow = context
                glow.addFilter(.blur(radius: 7))
                glow.stroke(circle(point, radius), with: .color(Ink.accent.opacity(0.75 * (1 - p))), lineWidth: 6)
            }
            context.stroke(circle(point, radius), with: .color(Ink.bright.opacity(0.35 + 0.65 * eased)), lineWidth: 2.4)
        }
    }
}

/// The same arrivals on a time axis in real milliseconds. Original arrivals
/// make a staircase. With the delays in place the marks stand in one line.
private struct ReplayStrip: View {
    let replay: RoomReplay
    let take: RoomReplay.Take
    let run: ReplayRun?
    let time: TimeInterval
    let names: [String]
    let reduced: Bool

    private var span: (low: Double, high: Double) {
        let first = replay.voices.map(\.arrivalMS).min() ?? 0
        let last = max(replay.voices.map(\.arrivalMS).max() ?? 0, replay.voices.map { $0.time(.synced) }.max() ?? 0)
        let width = max(0.05, last - first)
        return (first - width * 0.08, last + width * 0.08)
    }

    var body: some View {
        let span = span
        let digits = span.high - span.low < 3 ? 2 : 1
        VStack(spacing: 0) {
            Canvas { context, size in
                let count = replay.voices.count
                let lane = min(17, size.height / CGFloat(max(1, count)))
                let top = (size.height - lane * CGFloat(count)) / 2
                let gutter: CGFloat = 34
                func x(_ ms: Double) -> CGFloat {
                    gutter + CGFloat((ms - span.low) / (span.high - span.low)) * (size.width - gutter - 6)
                }
                func line(_ p: CGPoint, _ q: CGPoint, _ ink: Color, _ width: CGFloat = 1) {
                    var path = Path()
                    path.move(to: p)
                    path.addLine(to: q)
                    context.stroke(path, with: .color(ink), lineWidth: width)
                }
                for (index, voice) in replay.voices.enumerated() {
                    let y = top + (CGFloat(index) + 0.5) * lane
                    let landed = run?.landed(voice, at: time) ?? false
                    line(.init(x: gutter, y: y), .init(x: size.width, y: y), .white.opacity(0.07))
                    if lane >= 11 {
                        context.draw(Text(names[index]).font(Ink.mono(10, .semibold))
                            .foregroundStyle(landed ? Ink.bright : Ink.secondary), at: .init(x: 13, y: y))
                    }
                    let start = x(voice.arrivalMS)
                    let dot = Path(ellipseIn: CGRect(x: start - 3.5, y: y - 3.5, width: 7, height: 7))
                    if take == .measured {
                        context.fill(dot, with: .color(landed ? Ink.bright : Ink.dark))
                        context.stroke(dot, with: .color(landed ? Ink.bright : Ink.label), lineWidth: 1.3)
                    } else {
                        let end = x(voice.time(.synced))
                        if end > start {
                            context.fill(Path(CGRect(x: start, y: y - 2.5, width: end - start, height: 5)),
                                         with: .linearGradient(.init(colors: [Ink.accent.opacity(0.03), Ink.accent.opacity(0.22)]),
                                                               startPoint: .init(x: start, y: y), endPoint: .init(x: end, y: y)))
                        }
                        context.fill(dot, with: .color(Ink.dark))
                        context.stroke(dot, with: .color(Ink.label.opacity(0.7)), lineWidth: 1.3)
                        // Neighbouring lanes touch, so marks that agree read as one line.
                        line(.init(x: end, y: y - lane / 2), .init(x: end, y: y + lane / 2), landed ? Ink.bright : Ink.accent.opacity(0.5), 2)
                    }
                }
                guard !reduced, let run, time >= run.begins, time < run.lastLanding + 0.2 else { return }
                let first = replay.voices.map { $0.time(take) }.min() ?? 0
                let head = min(size.width, max(gutter, x(first + (time - run.origin) * 1000 / replay.slow)))
                line(.init(x: head, y: 0), .init(x: head, y: size.height), Ink.paper.opacity(0.5))
            }
            HStack(spacing: 4) {
                ForEach([0, 1, 2], id: \.self) { i in
                    if i > 0 { Spacer(minLength: 1) }
                    let value = span.low + (span.high - span.low) * Double(i) / 2
                    Text(String(format: "%.\(digits)f", value) + (i == 2 ? " ms" : "")).font(Ink.mono(10.5))
                }
            }.foregroundStyle(Ink.secondary).padding(.leading, 34).padding(.trailing, 6).frame(height: 20)
        }
        .padding(.horizontal, 15).padding(.top, 7)
        .background(Ink.dark.opacity(0.66))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Arrival times")
        .accessibilityValue(String(format: "%.2f milliseconds between the first and last speaker", replay.spreadMS(take)))
    }
}
