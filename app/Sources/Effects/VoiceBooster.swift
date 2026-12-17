import Accelerate
import Synchronization

/// Raises the center speaker, where upmixing, separation and 5.1 all put the voice. Automatic, it keeps the voice
/// at least as loud as everything around it, so a vocal mastered under the beat or dialogue under an action score
/// comes forward; manual, it adds a fixed level. It never lowers the voice.
/// Worker only, one block at a time on the speaker planes, after the bass has moved to the subwoofer.
final class VoiceBooster {
    private struct Setting {
        var enabled = false
        var automatic = true
        var decibels = 0.0
    }

    private let setting = Mutex(Setting())
    private let blockSeconds = Double(BinauralConvolver.blockSize) / 48000

    /// Decibels the voice is held above the other speakers together.
    private static let lead = 0.0
    private static let maxBoost = 12.0
    /// Below this the center counts as silent: no voice to measure, so the gain holds.
    private static let gate = -50.0
    /// Seconds the voice and the rest average over: long enough to ride over syllables and drum hits.
    private static let window = 0.8
    /// Decibels per second the gain moves by, so it never pumps with the beat.
    private static let rate = 6.0
    private static let center = SurroundChannel.allCases.firstIndex(of: .center)!
    private static let subwoofer = SurroundChannel.allCases.firstIndex(of: .subwoofer)!

    private var voicePower = 0.0
    private var restPower = 0.0
    /// Decibels applied at the end of the last block.
    private var gain = 0.0

    func set(enabled: Bool, automatic: Bool, decibels: Double) {
        setting.withLock { $0 = Setting(enabled: enabled, automatic: automatic, decibels: decibels) }
    }

    func process(_ planes: UnsafeMutablePointer<Float>, sources: Int, frames: Int) {
        let setting = setting.withLockIfAvailable { $0 } ?? Setting(enabled: gain != 0, automatic: false, decibels: gain)
        let previous = gain
        if !setting.enabled {
            gain = 0
        } else if !setting.automatic {
            gain = setting.decibels
        } else {
            gain = automaticGain(planes, sources: sources, frames: frames)
        }
        guard previous != 0 || gain != 0 else { return }
        let first = Float(pow(10, previous / 20)), last = Float(pow(10, gain / 20))
        let voice = planes + Self.center * frames
        for f in 0..<frames {
            voice[f] *= first + (last - first) * Float(f + 1) / Float(frames)
        }
    }

    private func automaticGain(_ planes: UnsafeMutablePointer<Float>, sources: Int, frames: Int) -> Double {
        var voice = 0.0, rest = 0.0
        for source in 0..<sources where source != Self.subwoofer {
            var meanSquare: Float = 0
            vDSP_measqv(planes + source * frames, 1, &meanSquare, vDSP_Length(frames))
            if source == Self.center { voice = Double(meanSquare) } else { rest += Double(meanSquare) }
        }
        guard 10 * log10(max(voice, 1e-12)) >= Self.gate else { return gain }
        let smoothing = 1 - exp(-blockSeconds / Self.window)
        voicePower += (voice - voicePower) * smoothing
        restPower += (rest - restPower) * smoothing
        let shortfall = 10 * log10(max(restPower, 1e-12)) + Self.lead - 10 * log10(max(voicePower, 1e-12))
        let wanted = min(max(shortfall, 0), Self.maxBoost)
        let step = Self.rate * blockSeconds
        return gain + min(max(wanted - gain, -step), step)
    }
}
