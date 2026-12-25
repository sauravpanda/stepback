import Foundation

/// The practice speeds on offer: 0.1× to 2× in steps of 0.05.
///
/// Worked in whole notches rather than by adding 0.05 repeatedly, so 1× is
/// exactly 1.0 and a speed reached by slider equals the same speed typed as
/// a literal.
enum SpeedScale {
    static let notchesPerUnit = 20.0
    static let notches: ClosedRange<Double> = 2...40
    static let range: ClosedRange<Double> = 0.1...2.0

    static func snap(_ speed: Double) -> Double {
        guard speed.isFinite else { return 1 }
        return self.speed(atNotch: notch(for: speed))
    }

    static func notch(for speed: Double) -> Double {
        clamped((speed * notchesPerUnit).rounded())
    }

    static func speed(atNotch notch: Double) -> Double {
        clamped(notch.rounded()) / notchesPerUnit
    }

    /// The speed `count` notches away, stopping at either end.
    static func nudge(_ speed: Double, by count: Int) -> Double {
        self.speed(atNotch: notch(for: speed) + Double(count))
    }

    private static func clamped(_ notch: Double) -> Double {
        min(notches.upperBound, max(notches.lowerBound, notch))
    }
}
