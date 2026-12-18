import SwiftUI

/// One response drawing, from the little window in a send to the full ruler.
/// All frequency readouts, hit testing and the knee use this same transform.
struct FilterPlot {
    let bounds: CGRect
    let scale: FilterScale
    static let floorDB = -36.0

    init(size: CGSize, scale: FilterScale, expansion t: Double) {
        self.scale = scale
        let left = 6 + 33 * t
        let top = 5 + 10 * t
        bounds = CGRect(x: left, y: top, width: max(1, size.width - left - (6 + 8 * t)),
                        height: max(1, size.height - top - (4 + 21 * t)))
    }

    func fraction(at x: CGFloat) -> Double { min(1, max(0, (x - bounds.minX) / bounds.width)) }
    func x(_ frequency: Double) -> CGFloat { bounds.minX + scale.fraction(frequency) * bounds.width }
    func y(_ db: Double) -> CGFloat { bounds.minY + max(0, min(1, db / Self.floorDB)) * bounds.height }

    /// `depth` is how far the filter is in: 1 draws the response itself and
    /// 0 a flat line, with every level between scaled in decibels.
    func line(_ cutoff: Float, depth: Double = 1) -> Path {
        let response = HighPassResponse(cutoff: depth > 0 ? cutoff : 0)
        let steps = max(2, Int(bounds.width / 1.5))
        var line = Path()
        var previous = -Double.infinity
        for i in 0 ... steps {
            let t = Double(i) / Double(steps)
            let db = response.decibels(at: scale.frequency(t)) * min(1, max(0, depth))
            defer { previous = db }
            guard db >= Self.floorDB else { continue }
            let point = CGPoint(x: bounds.minX + t * bounds.width, y: y(db))
            if line.isEmpty {
                // Part of the way in, the left end climbs the wall on its own.
                if i > 0, previous.isFinite || depth >= 1 {
                    // Continue off the bottom of the instrument. A horizontal
                    // segment here would imply the bass stops falling at −36 dB.
                    let part = previous.isFinite ? (db - Self.floorDB) / (db - previous) : 1
                    line.move(to: .init(x: point.x - part * bounds.width / Double(steps), y: bounds.maxY))
                } else { line.move(to: point) }
            }
            line.addLine(to: point)
        }
        return line
    }
}

struct FilterTrace: View, Animatable {
    /// Where the curve sits. A bypassed filter keeps the place it returns to.
    private var cutoff: Double
    /// 1 with the filter in the signal and 0 bypassed. A switch moves only
    /// this, so the cutoff never travels through zero on the way.
    private var engaged: Double
    let scale: FilterScale
    var expansion = 0.0
    private var ruler: Bool { expansion > 0.5 }
    var original: Float?
    var candidate: Float?
    var probe: CGFloat?
    var tinted = true

    init(hz: Double, scale: FilterScale, expansion: Double = 0, original: Float? = nil, candidate: Float? = nil,
         probe: CGFloat? = nil, bypassHint: Float? = nil, tinted: Bool = true) {
        cutoff = hz > 0 ? hz : Double(bypassHint ?? 0)
        engaged = hz > 0 ? 1 : 0
        self.scale = scale
        self.expansion = expansion
        self.original = original
        self.candidate = candidate
        self.probe = probe
        self.tinted = tinted
    }

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { .init(cutoff, engaged) }
        set { cutoff = newValue.first; engaged = newValue.second }
    }

    var body: some View {
        Canvas { context, size in
            let p = FilterPlot(size: size, scale: scale, expansion: expansion)
            let rect = p.bounds
            // A spring can carry either value a little past its end. Past the
            // end is the end: no cutoff below 1 Hz, nothing further in than in.
            let place = max(1, cutoff)
            let depth = min(1, max(0, engaged))
            let hz = depth > 0 ? place : 0
            let color = !tinted || depth <= 0 ? Ink.label : depth >= 1 ? Ink.accent : Ink.label.mix(with: Ink.accent, by: depth)
            let response = HighPassResponse(cutoff: Float(hz))
            let trace = p.line(Float(place), depth: depth)
            let active = original != nil
            if ruler {
                var grid = context
                grid.opacity = (expansion - 0.5) * 2
                drawGrid(&grid, p)
            }
            if depth > 0 {
                var fill = trace
                fill.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                fill.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                fill.closeSubpath()
                var wash = context
                wash.opacity = depth
                wash.fill(fill, with: .linearGradient(
                    Gradient(colors: [color.opacity(0.26 - 0.06 * expansion), color.opacity(0.018)]),
                    startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
            }
            if let previous = original ?? candidate {
                if previous != Float(hz) {
                    let comparing = !active && candidate != nil
                    let ink = comparing ? Ink.paper.opacity(0.91) : Ink.label.opacity(0.72)
                    context.stroke(p.line(previous), with: .color(ink),
                                   style: .init(lineWidth: comparing ? 1.6 : 1.3, dash: comparing ? [5, 4] : [3, 4]))
                    if comparing && previous > 0 {
                        let db = HighPassResponse(cutoff: previous).decibels(at: Double(previous))
                        let ring = CGRect(x: p.x(Double(previous)) - 4, y: p.y(db) - 4, width: 8, height: 8)
                        context.fill(Path(ellipseIn: ring), with: .color(Ink.dark))
                        context.stroke(Path(ellipseIn: ring), with: .color(ink), lineWidth: 1.5)
                    }
                }
            } else if depth < 1, cutoff > 0 {
                // The place a bypassed curve returns to. It shows as the curve lifts away from it.
                context.stroke(p.line(Float(place)), with: .color(Ink.label.opacity(0.42 * (1 - depth))),
                               style: .init(lineWidth: 1.3, dash: [3, 4]))
            }
            let knee = CGPoint(x: p.x(hz), y: p.y(response.decibels(at: hz) * depth))
            if ruler && depth > 0 {
                stroke(&context, knee, CGPoint(x: knee.x, y: rect.maxY), color.opacity(0.75 * (expansion - 0.5) * 2 * depth), dash: [2, 3])
            }
            context.stroke(trace, with: .color(color), style: .init(lineWidth: 1.65 + 0.55 * expansion, lineCap: .round))
            if depth > 0 {
                let radius: CGFloat = 3 + (active ? 5 : 3.5) * expansion
                func disc(_ r: CGFloat) -> Path {
                    Path(ellipseIn: CGRect(x: knee.x - r, y: knee.y - r, width: 2 * r, height: 2 * r))
                }
                var handle = context
                handle.opacity = depth
                if ruler && (active || probe.map { abs($0 - knee.x) < 13 } == true) {
                    handle.fill(disc(13), with: .color(color.opacity(0.23)))
                }
                handle.fill(disc(radius + 1.25), with: .color(Ink.dark))
                handle.fill(disc(radius), with: .color(color))
                handle.fill(disc(radius * 0.51), with: .color(Ink.paper))
            }
            if ruler, let probe, !active, rect.minX ... rect.maxX ~= probe {
                let f = scale.frequency(p.fraction(at: probe))
                let db = response.decibels(at: f) * depth
                if f >= 1 {
                    drawProbe(&context, rect: rect, point: .init(x: probe, y: p.y(db)), hz: f, db: db)
                }
            }
        }
        .background(Recess(radius: 6 + 5 * expansion))
        .background(Ink.slab)
        .clipShape(RoundedRectangle(cornerRadius: 6 + 5 * expansion, style: .continuous))
        .accessibilityHidden(true)
    }

    private func stroke(_ c: inout GraphicsContext, _ start: CGPoint, _ end: CGPoint, _ ink: Color,
                        dash: [CGFloat] = []) {
        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        c.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 0.8, dash: dash))
    }

    private func drawGrid(_ c: inout GraphicsContext, _ p: FilterPlot) {
        let r = p.bounds
        func label(_ text: String) -> Text {
            Text(text).font(Ink.mono(10)).foregroundColor(Ink.label)
        }
        for db in stride(from: 0, through: -36, by: -6) {
            let y = p.y(Double(db))
            let major = db.isMultiple(of: 12)
            stroke(&c, .init(x: r.minX, y: y), .init(x: r.maxX, y: y), .white.opacity(major ? 0.15 : 0.065))
            if major {
                c.draw(label(db == 0 ? "0" : "−\(abs(db))"), at: .init(x: r.minX - 8, y: y), anchor: .trailing)
            }
        }
        c.draw(label("dB"), at: .init(x: r.minX - 8, y: r.maxY + 12), anchor: .trailing)
        var last = r.minX - 20
        for tick in scale.marks {
            let x = p.x(Double(tick))
            stroke(&c, .init(x: x, y: r.minY), .init(x: x, y: r.maxY + 3), .white.opacity(0.12))
            guard x - last > 27 else { continue }
            let title = tick >= 1000 ? "\(tick / 1000)k" : "\(tick)"
            c.draw(label(title), at: .init(x: x, y: r.maxY + 12))
            last = x
        }
        c.draw(label("Hz"), at: .init(x: r.maxX, y: r.maxY + 12), anchor: .trailing)
    }

    private func drawProbe(_ c: inout GraphicsContext, rect: CGRect, point: CGPoint, hz: Double, db: Double) {
        stroke(&c, .init(x: point.x, y: rect.minY), .init(x: point.x, y: rect.maxY), Ink.label.opacity(0.65))
        c.fill(Path(ellipseIn: CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)), with: .color(Ink.paper))
        let value = db < -96 ? "<−96" : db > -0.05 ? "0.0" : String(format: "−%.1f", -db)
        let text = Text("\(Int(hz.rounded())) Hz   \(value) dB").font(Ink.mono(11, .semibold)).foregroundColor(Ink.paper)
        let resolved = c.resolve(text)
        let w = resolved.measure(in: CGSize(width: 240, height: 20)).width + 18
        let x = point.x + w + 12 < rect.maxX ? point.x + 10 : point.x - w - 10
        let y = point.y > rect.midY ? rect.minY + 5 : rect.maxY - 27
        let box = CGRect(x: x, y: y, width: w, height: 23)
        let frame = Path(roundedRect: box, cornerRadius: 6)
        c.fill(frame, with: .color(Ink.dark))
        c.stroke(frame, with: .color(.white.opacity(0.22)), lineWidth: 0.8)
        c.draw(resolved, at: .init(x: box.midX, y: box.midY))
    }
}
