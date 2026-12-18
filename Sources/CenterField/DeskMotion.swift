import AppKit
import SwiftUI

/// The one set of motion values for the desk. Only a hand or a sound moves
/// anything here, so every value below answers one of the two.
enum DeskMotion {
    // MARK: A hand on a control

    /// A button going down and coming back.
    static let press = Animation.snappy(duration: 0.14)
    /// A highlight under the pointer.
    static let reveal = Animation.snappy(duration: 0.16)
    /// A switch, tab or menu changing state.
    static let toggle = Animation.snappy(duration: 0.19)
    /// Nodes and labels making room after an edit.
    static let settle = Animation.spring(response: 0.33, dampingFraction: 0.83)
    /// A level pill opening into its editor.
    static let unfold = Animation.spring(response: 0.3, dampingFraction: 0.86)
    /// An output growing into its room and back.
    static let room = SwiftUI.Spring(response: 0.36, dampingRatio: 0.92)
    static let stage = Animation.spring(room)
    /// The window making space for the room, in seconds, easing out.
    static let grow = 0.3

    /// Whether to arrive without travelling. The review build can ask for
    /// this without changing the Mac's own Reduce Motion setting.
    @MainActor static func still(_ reduced: Bool) -> Bool {
        #if STUDIO_QA
            return reduced || MotionLog.reduced
        #else
            return reduced
        #endif
    }

    // MARK: A cable in the hand

    /// Simulated springs: angular frequency in radians a second and damping ratio.
    struct Sprung: Equatable {
        var frequency: CGFloat
        var damping: CGFloat
    }
    static let held = Sprung(frequency: 20, damping: 0.72)
    static let seated = Sprung(frequency: 28, damping: 0.6)
    static let hanging = Sprung(frequency: 14, damping: 0.6)
    /// The plug itself. A held plug has no spring: it is the pointer.
    static let pull = Sprung(frequency: 34, damping: 0.9)
    static let fall = Sprung(frequency: 14, damping: 0.6)
    static let reel = Sprung(frequency: 28, damping: 1)

    /// How strongly a point follows its neighbours rather than its own place.
    static let coupling: CGFloat = 900
    /// A held cable hangs by this share of its span, up to the limit.
    static let sag: (share: CGFloat, limit: CGFloat) = (0.07, 26)
    /// Where a plug rests when its output has gone, from the socket.
    static let rest = CGSize(width: -18, height: 31)
    /// A plug this close has arrived.
    static let contact: CGFloat = 1.8
    /// The twang on seating, in points a second: a quiet cable, a full signal
    /// and the most a fast release can add.
    static let pluck: (base: CGFloat, level: CGFloat, speed: CGFloat, limit: CGFloat) = (80, 230, 0.12, 120)

    // MARK: Aiming

    /// A socket wakes when the plug is this close, or when the hand is moving
    /// towards it faster than `pace` within `range` and inside `cone`.
    static let near: CGFloat = 110
    static let range: CGFloat = 380
    static let pace: CGFloat = 70
    static let cone: CGFloat = 0.86
    /// Another socket has to be this much closer to take the aim away.
    static let grip: CGFloat = 16

    // MARK: Light

    /// The ring that opens at a socket when a plug seats.
    static let ring: (duration: Double, from: CGFloat, to: CGFloat) = (0.32, 12, 30)
    /// Light leaves a cable this fast when its output goes.
    static let drain = 0.3
    /// A speaker's sound reaching the seat in the room replay.
    static let landing: (duration: Double, from: CGFloat, to: CGFloat) = (0.28, 22, 38)
    /// The ring that closes round the seat when the room is in step.
    static let lock: (duration: Double, from: CGFloat, to: CGFloat) = (0.32, 44, 29)
}

/// A trackpad tick that goes with something the hand just did. Never alone:
/// call it only where the same event also draws.
@MainActor enum Haptic {
    private(set) static var fired = 0
    static var silenced = false

    /// `weight` 0 for a quiet path, 1 for one that people are hearing.
    static func seat(weight: CGFloat) {
        fired += 1
        guard !silenced else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(weight > 0.5 ? .levelChange : .alignment, performanceTime: .now)
    }

    static func lock() {
        fired += 1
        guard !silenced else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
}
