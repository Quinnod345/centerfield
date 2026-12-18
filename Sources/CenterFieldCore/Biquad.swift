import Foundation

/// Direct-form-I biquad delay state. A value type so realtime code keeps it on
/// the stack / inside a preallocated object with no per-sample allocation.
struct BiquadState {
    var x1: Float = 0
    var x2: Float = 0
    var y1: Float = 0
    var y2: Float = 0
}

/// Second-order (biquad) high-pass with a Butterworth Q. Cascade two stages for
/// a Linkwitz-Riley 4th-order crossover (24 dB/octave) — the slope AV receivers
/// use for bass management, steep enough to keep a duplicated signal's bass out
/// of the sub.
struct BiquadHighPass {
    let b0: Float
    let b1: Float
    let b2: Float
    let a1: Float
    let a2: Float

    init(cutoffHz: Float, sampleRate: Float, q: Float = 0.70710678) {
        let w0 = 2 * Float.pi * cutoffHz / sampleRate
        let cosw = cos(w0)
        let sinw = sin(w0)
        let alpha = sinw / (2 * q)
        let a0 = 1 + alpha
        b0 = ((1 + cosw) / 2) / a0
        b1 = (-(1 + cosw)) / a0
        b2 = ((1 + cosw) / 2) / a0
        a1 = (-2 * cosw) / a0
        a2 = (1 - alpha) / a0
    }

    @inline(__always)
    func process(_ input: Float, _ state: inout BiquadState) -> Float {
        let output = b0 * input + b1 * state.x1 + b2 * state.x2 - a1 * state.y1 - a2 * state.y2
        state.x2 = state.x1
        state.x1 = input
        state.y2 = state.y1
        state.y1 = output
        return output
    }
}
