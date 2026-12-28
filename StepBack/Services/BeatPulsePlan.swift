import Foundation

/// Where the player is, and how fast its clock is really running.
struct PlaybackPosition: Equatable {
    /// Seconds into the track.
    let time: Double
    /// Track seconds per real second. Zero while paused or stalled.
    let rate: Double
}

struct BeatPulse: Equatable {
    let beatIndex: Int
    /// Real seconds from now.
    let delay: Double
    /// Count 1 of the 8.
    let isOne: Bool
}

/// Works out when upcoming beats will be heard. Pure, so the arithmetic can
/// be tested at any speed without a player or a phone.
enum BeatPulsePlanner {

    /// How late a pulse may be and still feel like its beat. Lets a beat
    /// that sits exactly where playback starts — a loop or phrase start —
    /// pulse, though the player is a hair past it by the time we look.
    static let lateGrace = 0.04

    /// - Parameters:
    ///   - horizon: How far ahead to plan, in real seconds.
    ///   - limit: Track time where pulses stop. A beat at the limit is out.
    static func pulses(
        beatTimes: [Double],
        ones: Set<Int>,
        position: PlaybackPosition,
        horizon: Double,
        limit: Double? = nil
    ) -> [BeatPulse] {
        guard position.rate > 0, position.time.isFinite else { return [] }
        var pulses: [BeatPulse] = []
        for (index, beat) in beatTimes.enumerated() {
            let delay = (beat - position.time) / position.rate
            guard delay >= -lateGrace else { continue }
            guard delay <= horizon else { break }
            if let limit, beat >= limit - 0.001 { break }
            pulses.append(BeatPulse(beatIndex: index, delay: max(0, delay), isOne: ones.contains(index)))
        }
        return pulses
    }
}
