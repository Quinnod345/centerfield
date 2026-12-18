import CenterFieldCore
import SwiftUI

struct EQPlot {
    let size: CGSize
    var box: CGRect { CGRect(x: 37, y: 18, width: max(1, size.width - 57), height: max(1, size.height - 45)) }
    func x(_ hz: Double) -> CGFloat { box.minX + log(hz / 20) / log(1000.0) * box.width }
    func frequency(_ x: CGFloat) -> Double { 20 * pow(1000.0, Double(max(0, min(1, (x - box.minX) / box.width)))) }
    func y(_ db: Double) -> CGFloat { box.midY - db * box.height / 36 }
    func gain(_ y: CGFloat) -> Double { min(18, max(-18, (box.midY - y) * 36 / box.height)) }
    func center(_ band: EQBand) -> CGPoint { CGPoint(x: x(band.frequency), y: y(band.shape.hasGain ? band.gainDB : 0)) }
    /// A steep cutoff often stacks two biquads at precisely the same
    /// frequency. Fan the grips apart, keeping the actual response unchanged.
    func handles(_ eq: Equalizer) -> [CGPoint] {
        var result: [CGPoint] = []
        for band in eq.bands {
            let point = center(band)
            func free(_ p: CGPoint) -> Bool {
                box.insetBy(dx: -1, dy: -1).contains(p) &&
                result.allSatisfy { hypot($0.x - p.x, $0.y - p.y) > 21 }
            }
            if free(point) { result.append(point); continue }
            var next: CGPoint?
            for i in 1...8 {
                let step = CGFloat(i) * 23
                for delta in [CGPoint(x: 0, y: -step), CGPoint(x: 0, y: step),
                              CGPoint(x: step, y: 0), CGPoint(x: -step, y: 0)] {
                    let p = CGPoint(x: point.x + delta.x, y: point.y + delta.y)
                    if free(p) { next = p; break }
                }
                if next != nil { break }
            }
            result.append(next ?? point)
        }
        return result
    }
    func nearest(_ p: CGPoint, in eq: Equalizer, selected: Int) -> Int {
        var index = selected, distance = CGFloat.infinity
        for (i, c) in handles(eq).enumerated() {
            let d = hypot(c.x - p.x, c.y - p.y) - (selected == i ? 2 : 0)
            if d < distance { distance = d; index = i }
        }
        return index
    }
    func near(_ p: CGPoint, in eq: Equalizer, selected: Int) -> Int? {
        let i = nearest(p, in: eq, selected: selected)
        let c = handles(eq)[i]
        return hypot(c.x - p.x, c.y - p.y) < 18 ? i : nil
    }

    func move(_ contact: Contact, original: EQBand, grabbed: Bool) -> EQBand {
        let scale = contact.modifiers.contains(.shift) ? 0.12 : 1.0
        let c = center(original)
        let relative = grabbed || scale < 1
        let dx = contact.translation.width * scale, dy = contact.translation.height * scale
        var next = original
        if !contact.modifiers.contains(.option) {
            next.frequency = frequency(relative ? c.x + dx : contact.local.x).rounded()
            next.enabled = true
        }
        if !original.shape.hasGain || contact.modifiers.contains(.option) {
            next.q = min(16, max(0.2, (original.q * exp(-dy/64) * 100).rounded()/100))
        } else {
            let level = gain(relative ? c.y + dy : contact.local.y)
            next.gainDB = abs(level) < 0.19 && scale == 1 ? 0 : (level * 10).rounded()/10
        }
        return next
    }

    func curve(_ eq: Equalizer, cutoff: Float) -> Path {
        let response = eq.response(), highPass = HighPassResponse(cutoff: cutoff)
        var shape = Path()
        let n = max(100, Int(box.width))
        for i in 0...n {
            let px = box.minX + box.width * CGFloat(i) / CGFloat(n)
            let hz = frequency(px)
            let db = response.decibels(at: hz) + highPass.decibels(at: hz)
            let point = CGPoint(x: px, y: y(min(19.8, max(-20.5, db))))
            if i == 0 { shape.move(to: point) } else { shape.addLine(to: point) }
        }
        return shape
    }

    static func hz(_ f: Double) -> String {
        if f < 1000 { return "\(Int(f.rounded())) Hz" }
        return String(format: "%.2f kHz", f/1000)
    }
}

private struct LiveSpectrum: View {
    @ObservedObject var meters: MeterBank
    let plot: EQPlot

    var body: some View {
        Canvas { context, _ in
            guard let db = meters.values.spectrum, db.count > 1 else { return }
            let box = plot.box
            var shape = Path()
            shape.move(to: CGPoint(x: box.minX, y: box.maxY))
            for (i, sample) in db.enumerated() {
                let x = box.minX + box.width * CGFloat(i) / CGFloat(db.count - 1)
                let y = box.maxY - box.height * CGFloat(min(1, max(0, (sample + 84) / 84)))
                shape.addLine(to: CGPoint(x: x, y: y))
            }
            shape.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            let color = Color(red: 0.59, green: 0.71, blue: 0.79)
            context.fill(shape, with: .linearGradient(.init(colors: [color.opacity(0.45), color.opacity(0.03)]),
                         startPoint: .init(x: 0, y: box.minY), endPoint: .init(x: 0, y: box.maxY)))
            context.stroke(shape, with: .color(color.opacity(0.38)), lineWidth: 1)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct EqualizerGraph: View {
    @ObservedObject var model: CenterFieldViewModel
    let target: EQTarget
    let eq: Equalizer
    @Binding var selected: Int
    let preview: Equalizer?
    @State private var hover: CGPoint?
    @State private var grab: Grab?
    @FocusState private var focused: Bool
    private struct Grab {
        let index: Int
        let start: EQBand
        let pin: Bool
    }
    private var cutoff: Float { target.cutoff(model.field) }
    private var band: EQBand { eq.bands[selected] }
    var body: some View {
        GeometryReader { proxy in
            let plot = EQPlot(size: proxy.size)
            ZStack {
                RoundedRectangle(cornerRadius: 11).fill(.linearGradient(colors: [Color(white: 0.077), Color(white: 0.111)],
                                                                       startPoint: .top, endPoint: .bottom))
                grid(plot)
                if model.isRouteActive { LiveSpectrum(meters: model.meters, plot: plot) }
                lines(plot)
                nodes(plot)
                Grip(cursor: .crosshair, threshold: 2, identifier: "EqualizerGraph", editsMix: true,
                     cancelled: { grab = nil; hover = nil },
                     click: { contact in click(contact, plot) },
                     move: { contact in drag(contact, plot) },
                     end: { contact in drag(contact, plot); grab = nil; hover = nil })
                    .background(DeskTracking(identifier: "EQGraphHover") { point, _ in
                        if grab == nil { hover = point }
                    })
            }
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(focused ? Ink.accent.opacity(0.62) : Ink.seam, lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(.white.opacity(0.098), lineWidth: 0.75).padding(-0.7))
        }
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(keys: [.leftArrow,.rightArrow,.upArrow,.downArrow,.space]) { key in
            adjust(key.key, fine: key.modifiers.contains(.shift), width: key.modifiers.contains(.option))
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Equalizer graph · Band \(selected+1)")
        .accessibilityValue("\(band.shape.title), \(EQPlot.hz(band.frequency)), \(Ink.db(Float(band.gainDB))) dB, Q \(String(format: "%.2f", band.q))")
        .accessibilityAdjustableAction { adjust($0 == .increment ? .upArrow : .downArrow, fine: false, width: false) }
        .help("Drag a point to shape the sound. Option adjusts Q. Shift moves slowly. Double-click toggles a band.")
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in hover = nil }
    }

    private func click(_ contact: Contact, _ plot: EQPlot) {
        focused = true
        selected = plot.nearest(contact.local, in: eq, selected: selected)
        if contact.clicks > 1 {
            model.changeEQ(target) { $0.bands[selected].enabled.toggle() }
        }
    }

    private func drag(_ contact: Contact, _ plot: EQPlot) {
        if grab == nil {
            let down = CGPoint(x: contact.local.x - contact.translation.width, y: contact.local.y - contact.translation.height)
            let i = plot.nearest(down, in: eq, selected: selected)
            selected = i
            grab = Grab(index: i, start: eq.bands[i], pin: plot.near(down, in: eq, selected: i) != nil)
            focused = true
        }
        guard let grab else { return }
        let next = plot.move(contact, original: grab.start, grabbed: grab.pin)
        model.changeEQ(target, key: "point\(grab.index)") { $0.bands[grab.index] = next }
    }

    private func adjust(_ key: KeyEquivalent, fine: Bool, width: Bool) {
        let direction = key == .leftArrow || key == .downArrow ? -1.0 : 1.0
        model.changeEQ(target, key: "key\(selected)") { eq in
            var b = eq.bands[selected]
            if key == .space { b.enabled.toggle() }
            else if key == .leftArrow || key == .rightArrow {
                b.frequency = min(20_000, max(20, (b.frequency + direction * (fine ? 1 : max(1, b.frequency * 0.025))).rounded()))
            } else if width || !b.shape.hasGain { b.q = min(16, max(0.2, b.q + direction * (fine ? 0.01 : 0.1))) }
            else { b.gainDB = min(18, max(-18, b.gainDB + direction * (fine ? 0.1 : 0.5))) }
            eq.bands[selected] = b
        }
    }

    private func grid(_ plot: EQPlot) -> some View {
        Canvas { context, size in
            let box = plot.box
            for n in stride(from: -18, through: 18, by: 3) {
                let y = plot.y(Double(n))
                let line = Path { p in p.move(to: CGPoint(x: box.minX, y: y)); p.addLine(to: CGPoint(x: box.maxX, y: y)) }
                context.stroke(line, with: .color(.white.opacity(n == 0 ? 0.23 : n % 6 == 0 ? 0.085 : 0.04)), lineWidth: 0.8)
                if n % 6 == 0 {
                    let label = n > 0 ? "+\(n)" : "\(n)"
                    context.draw(Text(label).font(Ink.mono(9.8)).foregroundColor(Ink.secondary),
                                 at: CGPoint(x: box.minX - 9, y: y), anchor: .trailing)
                }
            }
            for base in [10,100,1000,10_000] {
                for unit in 1...9 {
                    let f = base * unit
                    if f < 20 || f > 20_000 { continue }
                    let x = plot.x(Double(f))
                    let major = [1,2,5].contains(unit)
                    let path = Path { p in p.move(to: .init(x: x, y: box.minY)); p.addLine(to: .init(x: x, y: box.maxY)) }
                    context.stroke(path, with: .color(.white.opacity(major ? 0.094 : 0.035)), lineWidth: 0.8)
                    if major {
                        let label = f >= 1000 ? "\(f/1000)k" : "\(f)"
                        context.draw(Text(label).font(Ink.mono(9.8)).foregroundColor(Ink.secondary),
                                     at: .init(x: x, y: size.height - 13))
                    }
                }
            }
        }
    }

    private func lines(_ plot: EQPlot) -> some View {
        Canvas { context, _ in
            let response = plot.curve(eq, cutoff: cutoff)
            let line = eq.bypassed ? Ink.secondary : Ink.accent
            let box = plot.box
            let clip = Path(CGRect(x: box.minX, y: box.minY - 7, width: box.width, height: box.height + 14))
            context.clip(to: clip)
            if band.active && !eq.bypassed && preview == nil {
                var one = Equalizer.flat
                one.bands[0] = band
                let part = plot.curve(one, cutoff: 0)
                var shade = part
                shade.addLine(to: .init(x: box.maxX, y: box.midY))
                shade.addLine(to: .init(x: box.minX, y: box.midY))
                shade.closeSubpath()
                context.fill(shade, with: .color(Ink.accent.opacity(0.12)))
                context.stroke(part, with: .color(Ink.bright.opacity(0.44)), style: StrokeStyle(lineWidth: 1, dash: [3,3]))
            }
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 3.5))
                layer.stroke(response, with: .color(line.opacity(0.45)), lineWidth: 3.5)
            }
            context.stroke(response, with: .color(line), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let preview {
                context.stroke(plot.curve(preview, cutoff: cutoff), with: .color(Ink.paper.opacity(0.93)),
                               style: StrokeStyle(lineWidth: 1.55, lineCap: .round, dash: [4,4]))
            }
        }
    }

    private func nodes(_ plot: EQPlot) -> some View {
        let hot = hover.flatMap { plot.near($0, in: eq, selected: selected) }
        return Canvas { context, _ in
            let box = plot.box
            if let pointer = hover, grab == nil, box.contains(pointer), hot == nil {
                let hz = plot.frequency(pointer.x)
                let level = eq.response().decibels(at: hz) + HighPassResponse(cutoff: cutoff).decibels(at: hz)
                let center = CGPoint(x: pointer.x, y: min(box.maxY, max(box.minY, plot.y(level))))
                let rule = Path { p in
                    p.move(to: .init(x: center.x, y: box.minY)); p.addLine(to: .init(x: center.x, y: box.maxY))
                }
                context.stroke(rule, with: .color(Ink.paper.opacity(0.28)), lineWidth: 1)
                context.fill(Path(ellipseIn: .init(x: center.x-2.5, y: center.y-2.5, width: 5, height: 5)), with: .color(.white))
                let right = pointer.x < box.midX
                let label = "\(EQPlot.hz(hz))   \(Ink.db(Float(level))) dB"
                let origin = CGPoint(x: pointer.x + (right ? 10 : -10), y: box.minY + 10)
                context.draw(Text(label).font(Ink.mono(11, .medium)).foregroundColor(Ink.paper),
                             at: origin, anchor: right ? .leading : .trailing)
            }
            let centers = plot.handles(eq)
            for (i, c) in centers.enumerated() {
                let anchor = plot.center(eq.bands[i])
                if c != anchor {
                    let line = Path { p in p.move(to: anchor); p.addLine(to: c) }
                    context.stroke(line, with: .color(Ink.bright.opacity(0.64)), style: .init(lineWidth: 1, dash: [2, 2]))
                }
            }
            if let index = grab?.index ?? hot {
                let point = centers[index], band = eq.bands[index]
                let right = point.x < box.midX
                let text = "\(band.shape.title)   \(EQPlot.hz(band.frequency))   Q \(String(format: "%.2f", band.q))"
                let pos = CGPoint(x: right ? box.maxX - 4 : box.minX + 4, y: box.minY + 10)
                let label = Text(text).font(Ink.mono(11, .medium)).foregroundColor(Ink.bright)
                let anchor: UnitPoint = right ? .trailing : .leading
                context.draw(label, at: pos, anchor: anchor)
            }
            let order = eq.bands.indices.filter { $0 != selected } + [selected]
            for i in order {
                let b = eq.bands[i]
                let c = centers[i]
                let active = i == selected
                let radius: CGFloat = active ? 9.5 : hot == i ? 9 : 7.6
                func node(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2*r, height: 2*r)) }
                let disabled = !b.enabled || eq.bypassed
                let color = disabled ? Ink.secondary : active || hot == i ? Ink.accent : Ink.bright
                if active || hot == i {
                    context.fill(node(radius + 5), with: .color(color.opacity(0.15)))
                    context.stroke(node(radius + 4), with: .color(color.opacity(0.36)), lineWidth: 0.8)
                }
                context.fill(node(radius + 1.1), with: .color(.black.opacity(0.85)))
                context.fill(node(radius), with: .color(active && !disabled ? Ink.accent : Ink.dark))
                context.stroke(node(radius), with: .color(color.opacity(disabled ? 0.5 : 1)), lineWidth: 1.2)
                let ink = active && !disabled ? Ink.dark : disabled ? Ink.secondary : Ink.paper
                context.draw(Text("\(i+1)").font(Ink.mono(10, .bold)).foregroundColor(ink), at: c)
            }
        }
    }
}
