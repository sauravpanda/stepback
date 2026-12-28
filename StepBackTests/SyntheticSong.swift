import Accelerate
import Foundation

/// A seeded, randomised stand-in for a real recording, with a known phrase
/// start. Where `SyntheticAudio.phrasedTrack` is one clean song, this makes
/// whole populations of them — clear, ambiguous and noisy — so a test can
/// ask how often the detector is right *when it says it is sure*.
struct SyntheticSong {

    var bpm: Double = 105
    var beats: Int = 128
    /// The first beat, 0..<32, that starts a phrase.
    var phraseOffset: Int = 0
    /// Bar phases that carry a kick. All four leaves the bar ambiguous.
    var kickPhases: Set<Int> = [0, 2]
    /// Spread, in dB, of each layer's level from one phrase to the next.
    var phraseContrast: Double = 9
    /// The same, for every 8-count inside a phrase.
    var countContrast: Double = 1.5
    /// How many layers change at a random beat with no regard for phrasing.
    var strayChanges: Int = 0
    /// Level of steady broadband noise: a room, a crowd, a phone mic.
    var noise: Double = 0.02
    /// Beats of extra bridge inserted midway, after which phrases no longer
    /// line up with the ones before. No single anchor is right for those.
    var bridgeBeats: Int = 0
    var seed: UInt64 = 1

    /// Whether `beat` starts a phrase, and goes on doing so to the end.
    func isPhraseStart(_ beat: Int) -> Bool {
        bridgeBeats % 32 == 0 && ((beat - phraseOffset) % 32 + 32) % 32 == 0
    }

    /// Whether the detector's anchor landed on a true phrase start.
    func isCorrect(anchorSeconds: Double?) -> Bool {
        guard let anchorSeconds else { return false }
        let beat = anchorSeconds * bpm / 60
        let nearest = beat.rounded()
        return abs(beat - nearest) < 0.25 && isPhraseStart(Int(nearest))
    }

    // MARK: - Rendering

    private static let layers: [Double] = [90, 180, 370, 740, 1_480, 2_900, 5_800]

    /// Each sound is synthesised once and mixed in wherever it recurs:
    /// populations of songs hold far too many samples to compute singly.
    func render() -> [Float] {
        var random = SeededGenerator(state: seed)
        let rate = SyntheticAudio.sampleRate
        let interval = 60 / bpm
        let beatLength = Int(interval * rate)
        let levels = layerLevels(using: &random)
        let hiss = (0..<4 * beatLength).map { _ in Float(random.uniform(-1, 1)) }
        let tones = Self.layers.map { frequency in
            Self.sound(length: beatLength) {
                SyntheticAudio.addTone(&$0, start: 0, frequency: frequency, length: interval, amplitude: 1)
            }
        }
        let hat = Self.burst(frequency: 7_000, decay: 60, length: 0.05)
        let kick = Self.burst(frequency: 60, decay: 12, length: 0.2)
        let snare = Self.burst(frequency: 1_900, decay: 25, length: 0.12)

        var samples = [Float](repeating: 0, count: Int(Double(beats) * interval * rate))
        for beat in 0..<beats {
            let start = Int(Double(beat) * interval * rate)
            // A fresh stretch of hiss each beat, so it has no rhythm of its own.
            let cut = Int(random.uniform(0, Double(3 * beatLength)))
            Self.mix(Array(hiss[cut..<cut + beatLength]), into: &samples, at: start, gain: noise)
            for (tone, level) in zip(tones, levels[beat]) {
                Self.mix(tone, into: &samples, at: start, gain: 0.03 * pow(10, level / 20))
            }
            let phase = ((beat - phraseOffset) % 4 + 4) % 4
            Self.mix(hat, into: &samples, at: start, gain: 0.15)
            Self.mix(hat, into: &samples, at: start + beatLength / 2, gain: 0.07)
            if kickPhases.contains(phase) {
                Self.mix(kick, into: &samples, at: start, gain: 0.6)
            }
            if phase == 1 || phase == 3 {
                Self.mix(snare, into: &samples, at: start, gain: 0.35)
            }
        }
        return samples
    }

    private static func sound(length: Int, _ draw: (inout [Float]) -> Void) -> [Float] {
        var samples = [Float](repeating: 0, count: length)
        draw(&samples)
        return samples
    }

    private static func burst(frequency: Double, decay: Double, length: Double) -> [Float] {
        sound(length: Int(length * SyntheticAudio.sampleRate)) {
            SyntheticAudio.addBurst(
                &$0, start: 0, frequency: frequency, decay: decay, length: length, amplitude: 1
            )
        }
    }

    private static func mix(_ sound: [Float], into samples: inout [Float], at start: Int, gain: Double) {
        let count = min(sound.count, samples.count - start)
        guard start >= 0, count > 0 else { return }
        var gain = Float(gain)
        samples.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            vDSP_vsma(sound, 1, &gain, base + start, 1, base + start, 1, vDSP_Length(count))
        }
    }

    /// Level of every layer on every beat, in dB.
    private func layerLevels(using random: inout SeededGenerator) -> [[Double]] {
        let count = Self.layers.count
        var phraseLevels = [Double](repeating: 0, count: count)
        var countLevels = phraseLevels
        var strayLevels = phraseLevels
        let strayBeats = Set((0..<strayChanges).map { _ in Int(random.uniform(8, Double(max(9, beats - 8)))) })
        let bridgeAt = phraseOffset + 32 * max(1, (beats - phraseOffset) / 64)

        return (0..<beats).map { beat in
            let position = beat >= bridgeAt + bridgeBeats ? beat - bridgeBeats : min(beat, bridgeAt)
            let isHeld = beat > bridgeAt && beat < bridgeAt + bridgeBeats
            let phase = ((position - phraseOffset) % 32 + 32) % 32
            if beat == 0 || (phase == 0 && !isHeld) {
                phraseLevels = phraseLevels.map { _ in random.normal() * phraseContrast }
            }
            if beat == 0 || (phase % 8 == 0 && !isHeld) {
                countLevels = countLevels.map { _ in random.normal() * countContrast }
            }
            if strayBeats.contains(beat) {
                strayLevels = strayLevels.map { _ in random.normal() * max(phraseContrast, 6) }
            }
            return (0..<count).map { phraseLevels[$0] + countLevels[$0] + strayLevels[$0] + random.normal() }
        }
    }
}

/// SplitMix64: small, and the same sequence on every run and platform.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    mutating func uniform(_ lower: Double, _ upper: Double) -> Double {
        Double.random(in: lower..<upper, using: &self)
    }

    /// One draw from a standard normal distribution (Box–Muller).
    mutating func normal() -> Double {
        (-2 * log(uniform(1e-12, 1))).squareRoot() * cos(2 * .pi * uniform(0, 1))
    }
}
