import Foundation
import Synchronization

/// A pink-noise burst walking around the listener, one speaker at a time, so the head that places each burst where
/// the speaker stands is the one that fits. Worker only, one block at a time on the speaker planes.
final class TestSignal {
    private let enabled = Atomic<Bool>(false)
    /// `SurroundChannel` index of the speaker playing now, or -1 between bursts.
    private let speaker = Atomic<Int>(-1)

    private static let order: [SurroundChannel] = [
        .center, .frontRight, .sideRight, .backRight, .backLeft, .sideLeft, .frontLeft,
        .topFrontLeft, .topFrontRight, .topBackRight, .topBackLeft,
    ]
    private static let sampleRate = 48000.0
    private static let burstFrames = Int(0.35 * sampleRate)
    private static let gapFrames = Int(0.15 * sampleRate)
    private static let pauseFrames = Int(0.8 * sampleRate)
    private static let fadeFrames = Int(0.01 * sampleRate)
    /// Scales the filter's output, measured at 1.765 RMS, to -18 dBFS RMS.
    private static let level: Float = 0.0713
    private static let seed: UInt32 = 0x2545_F491

    /// Index into `order` of the current burst; `order.count` is the closing pause.
    private var step = 0
    /// Frames played of the current burst, then of the gap or pause after it.
    private var position = 0
    private var noiseState = seed
    /// Paul Kellet's refined pink-noise filter state.
    private var b0: Float = 0, b1: Float = 0, b2: Float = 0, b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0

    /// The speaker playing now, or nil between bursts and while the test is off.
    var currentSpeaker: SurroundChannel? {
        let index = speaker.load(ordering: .relaxed)
        return index >= 0 ? SurroundChannel.allCases[index] : nil
    }

    func setEnabled(_ on: Bool) {
        enabled.store(on, ordering: .relaxed)
    }

    /// Replaces every plane with silence and the current burst; returns false and leaves them alone while off.
    func process(_ planes: UnsafeMutablePointer<Float>, sources: Int, frames: Int) -> Bool {
        guard enabled.load(ordering: .relaxed) else {
            if step != 0 || position != 0 {
                step = 0
                position = 0
                speaker.store(-1, ordering: .relaxed)
            }
            return false
        }
        planes.update(repeating: 0, count: sources * frames)
        var frame = 0
        while frame < frames {
            let inSequence = step < Self.order.count
            let burstLeft = Self.burstFrames - position
            if inSequence, burstLeft > 0 {
                let index = SurroundChannel.allCases.firstIndex(of: Self.order[step]) ?? 0
                speaker.store(index, ordering: .relaxed)
                let count = min(burstLeft, frames - frame)
                let plane = planes + index * frames
                for f in frame..<frame + count {
                    plane[f] = nextPink() * envelope(position + f - frame)
                }
                frame += count
                position += count
            } else {
                speaker.store(-1, ordering: .relaxed)
                let rest = (inSequence ? Self.burstFrames + Self.gapFrames : Self.pauseFrames) - position
                let count = min(rest, frames - frame)
                frame += count
                position += count
                if count == rest {
                    step = (step + 1) % (Self.order.count + 1)
                    position = 0
                }
            }
        }
        return true
    }

    private func envelope(_ frame: Int) -> Float {
        let edge = min(frame, Self.burstFrames - 1 - frame)
        guard edge < Self.fadeFrames else { return 1 }
        return Float(0.5 - 0.5 * cos(Double.pi * Double(edge) / Double(Self.fadeFrames)))
    }

    private func nextPink() -> Float {
        noiseState ^= noiseState << 13
        noiseState ^= noiseState >> 17
        noiseState ^= noiseState << 5
        let white = Float(Int32(bitPattern: noiseState)) / Float(Int32.max)
        b0 = 0.99886 * b0 + white * 0.0555179
        b1 = 0.99332 * b1 + white * 0.0750759
        b2 = 0.96900 * b2 + white * 0.1538520
        b3 = 0.86650 * b3 + white * 0.3104856
        b4 = 0.55000 * b4 + white * 0.5329522
        b5 = -0.7616 * b5 - white * 0.0168980
        let pink = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
        b6 = white * 0.115926
        return pink * Self.level
    }
}
