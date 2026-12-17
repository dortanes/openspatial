import Accelerate
import Synchronization

/// Holds every speaker at one loudness, linked, so a quiet voice comes up and a sudden explosion or scream comes down
/// before it reaches the ears. Long-term loudness sets the level; short-term loudness caps it at once when sound jumps.
/// Worker only, one block at a time on the speaker planes, before upmixing.
final class Stabilizer {
    private let enabled = Atomic<Bool>(false)
    private let blockSeconds = Double(BinauralConvolver.blockSize) / 48000

    /// Decibels of the speakers' summed power: the loudness everything is brought to. Streaming services master
    /// near -14 LUFS, about -11 dB summed over a stereo pair, so typical content passes at the level it arrived.
    private static let target = -12.0
    /// How far above the target a sudden jump may play before it is pulled down.
    private static let headroom = 6.0
    /// Enough to bring a whisper up to the level of the speech around it.
    private static let maxBoost = 18.0
    private static let maxCut = -30.0
    /// Below this the input counts as silence: the gain holds instead of raising the noise floor.
    private static let gate = -55.0
    /// Seconds the short-term and long-term loudness average over.
    private static let shortWindow = 0.05
    private static let longWindow = 1.5
    /// Decibels per second the gain rises by once sound turns quieter, such as speech dropping to a whisper;
    /// it falls within one block.
    private static let riseRate = 8.0
    /// Samples a cut ramps over: short enough to catch a scream's onset, long enough not to click.
    private static let cutRamp = 48

    private var shortPower = pow(10, target / 10)
    private var longPower = pow(10, target / 10)
    /// Decibels applied at the end of the last block.
    private var gain = 0.0

    func setEnabled(_ on: Bool) {
        enabled.store(on, ordering: .relaxed)
    }

    func process(_ planes: UnsafeMutablePointer<Float>, sources: Int, frames: Int) {
        guard enabled.load(ordering: .relaxed) else {
            gain = 0
            return
        }
        var power = 0.0
        for source in 0..<sources {
            var meanSquare: Float = 0
            vDSP_measqv(planes + source * frames, 1, &meanSquare, vDSP_Length(frames))
            power += Double(meanSquare)
        }
        let loudness = 10 * log10(max(power, 1e-12))
        let previous = gain
        if loudness >= Self.gate {
            shortPower += (power - shortPower) * (1 - exp(-blockSeconds / Self.shortWindow))
            longPower += (power - longPower) * (1 - exp(-blockSeconds / Self.longWindow))
            let level = min(Self.target - 10 * log10(longPower), Self.maxBoost)
            let ceiling = Self.target + Self.headroom - max(10 * log10(shortPower), loudness)
            let wanted = max(min(level, ceiling), Self.maxCut)
            gain = wanted < gain ? wanted : min(wanted, gain + Self.riseRate * blockSeconds)
        }
        apply(from: previous, to: gain, planes, sources: sources, frames: frames)
    }

    private func apply(from start: Double, to end: Double, _ planes: UnsafeMutablePointer<Float>, sources: Int, frames: Int) {
        let first = Float(pow(10, start / 20)), last = Float(pow(10, end / 20))
        let ramp = end < start ? min(Self.cutRamp, frames) : frames
        for source in 0..<sources {
            let plane = planes + source * frames
            for f in 0..<frames {
                plane[f] *= f < ramp ? first + (last - first) * Float(f + 1) / Float(ramp) : last
            }
        }
    }
}
