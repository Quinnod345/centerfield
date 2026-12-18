import CenterFieldCore
import SwiftUI

/// Normalized floor coordinates leave enough space for 12 distinct targets
/// at the minimum window size. The chart expresses position, not distance.
struct RoomGeometry {
    let size: CGSize
    let seats: [RoomSeat]
    var center: CGPoint { CGPoint(x: size.width / 2, y: size.height * 0.55) }
    var extended: Bool { seats.contains { $0.role == .rearLeft } }
    var zoned: Bool { seats.first?.zone != nil }
    var zones: [UUID] {
        var result = [UUID]()
        for seat in seats { if let id = seat.zone, !result.contains(id) { result.append(id) } }
        return result
    }

    func point(_ seat: RoomSeat) -> CGPoint {
        if let zone = seat.zone, let row = zones.firstIndex(of: zone) {
            let both = seats.contains { $0.zone == zone && $0.role == .right }
            let y = (CGFloat(row) + 0.5) * size.height / CGFloat(zones.count)
            return CGPoint(x: both && seat.role == .right ? size.width - 53 : 53, y: y - 8)
        }

        let left: CGFloat = extended ? 0.235 : 0.216
        let coordinates: (CGFloat, CGFloat) = switch seat.role {
        case .left: (left, 0.162)
        case .right: (1 - left, 0.162)
        case .center: (0.5, 0.158)
        case .lfe: (0.107, 0.35)
        case .leftSurround: (0.116, extended ? 0.573 : 0.78)
        case .rightSurround: (0.884, extended ? 0.573 : 0.78)
        case .rearLeft: (0.226, 0.852)
        case .rearRight: (0.774, 0.852)
        case .heightLeft: (0.292, 0.382)
        case .heightRight: (0.708, 0.382)
        case .backHeightLeft: (0.315, 0.678)
        case .backHeightRight: (0.685, 0.678)
        case .wideLeft: (0.10, 0.47)
        case .wideRight: (0.90, 0.47)
        }
        return .init(x: size.width * coordinates.0, y: size.height * coordinates.1)
    }

    func nearest(to location: CGPoint, from start: RoomSeat) -> RoomSeat? {
        var best: RoomSeat?
        var distance: CGFloat = 38
        for seat in seats where seat != start && seat.zone == start.zone {
            let p = point(seat)
            let d = hypot(location.x - p.x, location.y - p.y)
            if d < distance { best = seat; distance = d }
        }
        return best
    }

    func aim(_ seat: RoomSeat) -> Angle {
        if zoned { return .degrees(seat.role == .right ? 90 : -90) }
        let p = point(seat)
        return .radians(atan2(center.y - p.y, center.x - p.x) - .pi / 2)
    }

    static func elevated(_ role: SpeakerChannelRole) -> Bool {
        [.heightLeft, .heightRight, .backHeightLeft, .backHeightRight].contains(role)
    }
}

struct RoomFloor: View {
    let geometry: RoomGeometry
    var body: some View {
        Canvas { context, size in
            let c = geometry.center
            let radius = min(size.width * 0.43, size.height * 0.393)
            let faint = Color.white.opacity(0.067)
            func circle(_ r: CGFloat) -> Path {
                Path(ellipseIn: .init(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            }
            let wash = GraphicsContext.Shading.radialGradient(
                .init(colors: [Color(white: 0.20).opacity(0.47), Color(white: 0.062).opacity(0)]),
                center: c, startRadius: 0, endRadius: radius * 1.5)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: wash)
            for scale: CGFloat in [0.34, 0.66, 1] {
                context.stroke(circle(radius * scale), with: .color(faint), lineWidth: 1)
            }
            func polar(_ angle: CGFloat, _ length: CGFloat) -> CGPoint {
                .init(x: c.x + cos(angle) * length, y: c.y + sin(angle) * length)
            }
            for i in 0..<120 {
                let angle = CGFloat(i) * .pi / 60
                let major = i.isMultiple(of: 10)
                let length: CGFloat = major ? 9 : 4
                var mark = Path()
                mark.move(to: polar(angle, radius + 3))
                mark.addLine(to: polar(angle, radius + length + 3))
                context.stroke(mark, with: .color(.white.opacity(major ? 0.19 : 0.075)), lineWidth: major ? 1.25 : 1)
                if i.isMultiple(of: 30) {
                    var axis = Path()
                    axis.move(to: polar(angle, 27))
                    axis.addLine(to: polar(angle, radius))
                    context.stroke(axis, with: .color(faint), style: .init(lineWidth: 0.8, dash: [3, 5]))
                }
            }
            let w = min(179, size.width * 0.38)
            let screen = CGRect(x: c.x - w / 2, y: 15, width: w, height: 3)
            context.fill(Path(roundedRect: screen, cornerRadius: 2), with: .color(Ink.label.opacity(0.8)))
            let spill = Path { p in
                p.move(to: CGPoint(x: screen.minX, y: screen.maxY))
                p.addLine(to: CGPoint(x: screen.minX - 28, y: 65))
                p.addLine(to: CGPoint(x: screen.maxX + 28, y: 65))
                p.addLine(to: CGPoint(x: screen.maxX, y: screen.maxY))
                p.closeSubpath()
            }
            context.fill(spill, with: .linearGradient(.init(colors: [.white.opacity(0.12), .white.opacity(0)]),
                                                       startPoint: .init(x: c.x, y: 17), endPoint: .init(x: c.x, y: 60)))
        }.allowsHitTesting(false)
    }
}

/// A cabinet with a front baffle. The bright edge faces the listening seat.
struct RoomCabinet: View {
    let angle: Angle
    let role: SpeakerChannelRole
    let assigned: Bool
    let lit: Bool
    let highlighted: Bool
    let playing: Bool

    var body: some View {
        let bass = role == .lfe
        let overhead = RoomGeometry.elevated(role)
        let width: CGFloat = bass ? 36 : overhead ? 27 : 30
        let ink = lit ? Ink.accent : highlighted ? Ink.bright : Color(white: 0.54)
        ZStack {
            if assigned {
                if lit || highlighted || playing {
                    Circle().fill(ink.opacity(playing ? 0.45 : 0.19)).frame(width: 46, height: 46).blur(radius: 9)
                }
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.linearGradient(colors: [Color(white: 0.35), Color(white: 0.16)], startPoint: .top, endPoint: .bottom))
                    .frame(width: width, height: 29)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(ink.opacity(lit || highlighted ? 1 : 0.64),
                                                                              lineWidth: lit || highlighted ? 1.6 : 0.8))
                    .shadow(color: .black.opacity(0.8), radius: 3, y: 2)
                Circle().fill(Color(white: 0.075)).frame(width: bass ? 21 : 17, height: bass ? 21 : 17)
                    .overlay(Circle().strokeBorder(.black.opacity(0.9)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.13)).padding(2))
                    .overlay(Circle().fill(.linearGradient(colors: [ink, ink.opacity(0.32)], startPoint: .top, endPoint: .bottom))
                        .padding(bass ? 6 : 5))
                    .offset(y: -1.4)
                Capsule().fill(ink).frame(width: width - 11, height: 2.7).offset(y: 10.5)
                if overhead {
                    Circle().strokeBorder(ink.opacity(0.8), style: .init(lineWidth: 1, dash: [2.5, 2.5]))
                        .frame(width: 40, height: 40)
                }
            } else {
                RoundedRectangle(cornerRadius: 7).fill(Ink.dark)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(ink, style: .init(lineWidth: 1.2, dash: [3, 3])))
                    .frame(width: width, height: 29)
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(ink)
                    .rotationEffect(-angle)
            }
        }.rotationEffect(angle).frame(width: 43, height: 43)
    }
}
