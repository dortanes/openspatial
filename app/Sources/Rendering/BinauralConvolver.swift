import Accelerate
import AVFoundation
import os
import Synchronization

/// Binaural responses of one source over a set of positions, laid out as [position][ear][tap] and stored as
/// little-endian 16-bit floats.
struct ResponseTable {
    let positions: Int
    let length: Int
    let samples: [Float]

    init(contentsOf url: URL, positions: Int, length: Int) throws {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        guard data.count == positions * 2 * length * MemoryLayout<Float16>.size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        samples = data.withUnsafeBytes { $0.bindMemory(to: Float16.self).map(Float.init) }
        self.positions = positions
        self.length = length
    }
}

/// A room measured with a dummy head, or the head alone without a room, as room/export.py writes it:
/// `<name>.json` with the sizes, `<name>_ring.f16` and, for a room with a long reverberation, `<name>_tails.f16`.
struct RoomResponses {
    /// One loudspeaker re-aimed around the head; positions are source azimuths in degrees, clockwise from ahead.
    let ring: ResponseTable
    /// What follows the ring's responses, for one loudspeaker at each of `tailAzimuths`. It stays put as the
    /// head turns: late reverberation arrives from every direction alike.
    let tails: ResponseTable?
    let tailAzimuths: [Double]

    static func load(_ name: String, from directory: URL) throws -> RoomResponses {
        struct Header: Decodable {
            let length: Int
            let ringSize: Int
            let tailLength: Int
            let tailAzimuths: [Double]
        }
        let header = try JSONDecoder().decode(Header.self, from: Data(contentsOf: directory.appending(path: "\(name).json")))
        let ring = try ResponseTable(
            contentsOf: directory.appending(path: "\(name)_ring.f16"), positions: header.ringSize, length: header.length
        )
        let tails = header.tailLength == 0 ? nil : try ResponseTable(
            contentsOf: directory.appending(path: "\(name)_tails.f16"),
            positions: header.tailAzimuths.count,
            length: header.tailLength
        )
        return RoomResponses(ring: ring, tails: tails, tailAzimuths: header.tailAzimuths)
    }
}

/// Real FFT of 2 × blockSize samples in vDSP's packed layout: re[0] holds DC, im[0] holds Nyquist.
final class PackedFFT {
    static let bins = BinauralConvolver.blockSize
    /// vDSP's real forward DFT scales by 2 and the inverse by the FFT length,
    /// so forward, multiply and inverse scale the result by 4 × FFT length.
    static let roundTripScale = 1 / Float(8 * BinauralConvolver.blockSize)
    /// Forward then inverse alone scales the result by 2 × FFT length.
    static let transformScale = 1 / Float(4 * BinauralConvolver.blockSize)

    private let bins: Int
    private let forwardSetup: vDSP_DFT_Setup
    private let inverseSetup: vDSP_DFT_Setup
    private let splitRe, splitIm: UnsafeMutablePointer<Float>

    /// A transform of 2 × `bins` samples; the scale factors above hold for the default size only.
    init(bins: Int = PackedFFT.bins) {
        self.bins = bins
        forwardSetup = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(2 * bins), .FORWARD)!
        inverseSetup = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(2 * bins), .INVERSE)!
        splitRe = .allocate(capacity: bins)
        splitIm = .allocate(capacity: bins)
    }

    deinit {
        vDSP_DFT_DestroySetup(forwardSetup)
        vDSP_DFT_DestroySetup(inverseSetup)
        splitRe.deallocate()
        splitIm.deallocate()
    }

    func forward(_ samples: UnsafeMutablePointer<Float>, re: UnsafeMutablePointer<Float>, im: UnsafeMutablePointer<Float>) {
        var split = DSPSplitComplex(realp: splitRe, imagp: splitIm)
        samples.withMemoryRebound(to: DSPComplex.self, capacity: bins) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(bins)) }
        vDSP_DFT_Execute(forwardSetup, splitRe, splitIm, re, im)
    }

    func inverse(re: UnsafeMutablePointer<Float>, im: UnsafeMutablePointer<Float>, into samples: UnsafeMutablePointer<Float>) {
        vDSP_DFT_Execute(inverseSetup, re, im, splitRe, splitIm)
        var split = DSPSplitComplex(realp: splitRe, imagp: splitIm)
        samples.withMemoryRebound(to: DSPComplex.self, capacity: bins) { vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(bins)) }
    }
}

/// Frequency-domain partitions of a response table, shared by every source that uses the table.
final class FilterBank {
    let positions: Int
    let partitions: Int
    /// [position][ear][partition][bin].
    let re, im: UnsafeMutablePointer<Float>

    init(table: ResponseTable) {
        let block = BinauralConvolver.blockSize
        let bins = PackedFFT.bins
        positions = table.positions
        partitions = (table.length + block - 1) / block
        let count = table.positions * 2 * partitions * bins
        re = .allocate(capacity: count)
        im = .allocate(capacity: count)
        let fft = PackedFFT()
        let frame = UnsafeMutablePointer<Float>.allocate(capacity: 2 * block)
        defer { frame.deallocate() }
        table.samples.withUnsafeBufferPointer { samples in
            for response in 0..<(table.positions * 2) {
                for p in 0..<partitions {
                    frame.initialize(repeating: 0, count: 2 * block)
                    let start = p * block
                    frame.update(from: samples.baseAddress! + response * table.length + start, count: min(block, table.length - start))
                    let offset = (response * partitions + p) * bins
                    fft.forward(frame, re: re + offset, im: im + offset)
                }
            }
        }
    }

    deinit {
        re.deallocate()
        im.deallocate()
    }

    /// Summed power of both ears' first `partitions` at the given positions.
    func energy(positions: [Int], partitions: Int) -> Float {
        let bins = PackedFFT.bins
        var total: Float = 0
        for position in positions {
            for ear in 0..<2 {
                for p in 0..<min(partitions, self.partitions) {
                    let offset = ((position * 2 + ear) * self.partitions + p) * bins
                    var re: Float = 0, im: Float = 0
                    vDSP_svesq(self.re + offset, 1, &re, vDSP_Length(bins))
                    vDSP_svesq(self.im + offset, 1, &im, vDSP_Length(bins))
                    total += re + im
                }
            }
        }
        return total
    }
}

/// A listener's head without a room: the direct sound of every speaker, which replaces the room's early partitions.
/// The room's reflections and reverberation stay as measured with its own dummy head.
final class HeadFilters {
    /// Direct sound at ear level; nil plays the room's own early partitions, measured with the same head.
    let ear: FilterBank?
    /// Direct sound of the height speakers, which no room was measured with.
    let height: FilterBank
    /// `RoomFilters.directEnergy` of the head alone, so its direct sound plays at the room's level.
    let directEnergy: Float

    /// Both rings fit in the early partitions and share the rooms' ring positions.
    init(ear: FilterBank?, height: FilterBank, reference: FilterBank) {
        precondition(height.partitions <= BinauralConvolver.earlyPartitions && (ear?.partitions ?? 0) <= BinauralConvolver.earlyPartitions)
        self.ear = ear
        self.height = height
        directEnergy = (ear ?? reference).energy(positions: [30, height.positions - 30], partitions: BinauralConvolver.earlyPartitions)
    }
}

/// A room's responses in the frequency domain.
final class RoomFilters {
    let ring: FilterBank
    let tails: FilterBank?
    let tailAzimuths: [Double]
    /// Energy of the speaker pair at ±30° in the early partitions, which a head's direct sound is leveled to.
    let directEnergy: Float
    /// Partitions of the ring followed by those of the tails.
    var partitions: Int { ring.partitions + (tails?.partitions ?? 0) }

    /// Transforms every response; takes a moment for a long room, so call it away from the main thread.
    init(_ responses: RoomResponses) {
        ring = FilterBank(table: responses.ring)
        tails = responses.tails.map(FilterBank.init)
        tailAzimuths = responses.tailAzimuths
        directEnergy = ring.energy(positions: [30, ring.positions - 30], partitions: BinauralConvolver.earlyPartitions)
    }

    /// The tail measured nearest to a loudspeaker at `azimuth` degrees, clockwise from ahead.
    func tail(nearest azimuth: Double) -> Int {
        tailAzimuths.indices.min { a, b in
            abs(remainder(tailAzimuths[a] - azimuth, 360)) < abs(remainder(tailAzimuths[b] - azimuth, 360))
        } ?? 0
    }
}

/// Uniformly partitioned overlap-save convolution of several mono sources into two ears through one room.
/// Each source reads the room's ring at its own position, then the tail nearest its loudspeaker; moving a
/// source, changing the room or changing the head crossfades to the new responses over one block. The head's rings
/// replace the room's early partitions, for the height sources always and for the others when the head has its own
/// ear-level ring, leveled to the room's direct sound; the room's reflections follow at each source's azimuth.
final class BinauralConvolver {
    static let blockSize = 512
    /// Partitions treated as direct sound and early reflections: the first 10.7 ms at 48 kHz.
    /// In the measured rooms the first discrete echo arrives after this boundary.
    static let earlyPartitions = 1
    /// The longest room the convolver keeps input for: 2 s at 48 kHz.
    static let capacity = 188

    private let block = BinauralConvolver.blockSize
    private let bins = PackedFFT.bins
    private let sources: Int
    /// Loudspeaker azimuth of each source, for picking its tail.
    private let azimuths: [Double]
    private let isHeight: [Bool]
    private let fft = PackedFFT()
    /// Render thread only: the room in use, the tail of each source in it, and the head.
    private var room: RoomFilters
    private var tails: [Int]
    private var head: HeadFilters?
    private let nextRoom = OSAllocatedUnfairLock<(filters: RoomFilters, tails: [Int])?>(initialState: nil)
    private let nextHead = OSAllocatedUnfairLock<HeadFilters?>(initialState: nil)
    /// Per source: input spectra ring of [slot][bin].
    private let inputRe, inputIm: [UnsafeMutablePointer<Float>]
    /// Per source: the previous and current input block.
    private let history: [UnsafeMutablePointer<Float>]
    private let accRe, accIm: UnsafeMutablePointer<Float>
    private let lateRe, lateIm: UnsafeMutablePointer<Float>
    private let headRe, headIm: UnsafeMutablePointer<Float>
    private let time: UnsafeMutablePointer<Float>
    private let fadeLeft, fadeRight: UnsafeMutablePointer<Float>
    private let ramp: UnsafeMutablePointer<Float>
    private let current: UnsafeMutablePointer<Int>
    private let next: UnsafeMutablePointer<Int>
    private let targets: OSAllocatedUnfairLock<[Int]>
    /// Gain on everything after the early partitions, stored as the bit pattern of a Float.
    private let lateGain = Atomic<UInt32>(Float(1).bitPattern)
    private var slot = 0

    /// One source per loudspeaker azimuth, in degrees clockwise from ahead. Sources marked in `isHeight` play their
    /// direct sound through the head's height ring; without a head they play at ear level.
    init(room: RoomFilters, azimuths: [Double], isHeight: [Bool], head: HeadFilters?) {
        let block = BinauralConvolver.blockSize
        precondition(room.partitions <= Self.capacity && isHeight.count == azimuths.count)
        precondition(head.map { $0.height.positions == room.ring.positions } ?? true)
        self.room = room
        self.azimuths = azimuths
        self.isHeight = isHeight
        self.head = head
        tails = azimuths.map(room.tail(nearest:))
        sources = azimuths.count
        inputRe = azimuths.map { _ in Self.zeroed(Self.capacity * block) }
        inputIm = azimuths.map { _ in Self.zeroed(Self.capacity * block) }
        history = azimuths.map { _ in Self.zeroed(2 * block) }
        accRe = Self.zeroed(block)
        accIm = Self.zeroed(block)
        lateRe = Self.zeroed(block)
        lateIm = Self.zeroed(block)
        headRe = Self.zeroed(block)
        headIm = Self.zeroed(block)
        time = Self.zeroed(2 * block)
        fadeLeft = Self.zeroed(block)
        fadeRight = Self.zeroed(block)
        ramp = Self.zeroed(block)
        for i in 0..<block {
            ramp[i] = Float(i + 1) / Float(block)
        }
        current = .allocate(capacity: sources)
        current.initialize(repeating: 0, count: sources)
        next = .allocate(capacity: sources)
        next.initialize(repeating: 0, count: sources)
        targets = OSAllocatedUnfairLock(initialState: [Int](repeating: 0, count: sources))
    }

    deinit {
        for pointer in inputRe + inputIm + history + [accRe, accIm, lateRe, lateIm, headRe, headIm, time, fadeLeft, fadeRight, ramp] {
            pointer.deallocate()
        }
        current.deallocate()
        next.deallocate()
    }

    /// Moves a source to a position on the room's ring. Safe from any thread.
    func setPosition(_ position: Int, source: Int) {
        targets.withLock { $0[source] = position }
    }

    /// Changes the room at the next block, crossfading into it. Every room has the same ring positions.
    /// Safe from any thread.
    func setRoom(_ filters: RoomFilters) {
        precondition(filters.partitions <= Self.capacity && filters.ring.positions == room.ring.positions)
        let tails = azimuths.map(filters.tail(nearest:))
        nextRoom.withLock { $0 = (filters, tails) }
    }

    /// Changes the head at the next block, crossfading into it. Safe from any thread.
    func setHead(_ filters: HeadFilters) {
        precondition(filters.height.positions == room.ring.positions)
        nextHead.withLock { $0 = filters }
    }

    /// Scales the room's late reverberation; 1 keeps the measured room. Safe from any thread.
    func setLateGain(_ gain: Float) {
        lateGain.store(gain.bitPattern, ordering: .relaxed)
    }

    /// Convolves one block. `inputs` holds `blockSize` samples per source, source after source. Render thread only.
    func process(inputs: UnsafePointer<Float>, outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>) {
        for source in 0..<sources {
            push(inputs + source * block, source: source)
        }
        render(room: room, tails: tails, positions: current, outLeft: outLeft, outRight: outRight)
        let moved = targets.withLockIfAvailable { targets -> Bool in
            var moved = false
            for source in 0..<sources {
                next[source] = targets[source]
                moved = moved || next[source] != current[source]
            }
            return moved
        } ?? false
        // Nil when the lock is busy, and nil inside when no room is waiting.
        let changed = nextRoom.withLockIfAvailable { waiting in
            defer { waiting = nil }
            return waiting
        } ?? nil
        let changedHead = nextHead.withLockIfAvailable { waiting in
            defer { waiting = nil }
            return waiting
        } ?? nil
        if moved || changed != nil || changedHead != nil {
            if let changed {
                room = changed.filters
                tails = changed.tails
            }
            if let changedHead {
                head = changedHead
            }
            render(room: room, tails: tails, positions: next, outLeft: fadeLeft, outRight: fadeRight)
            for i in 0..<block {
                outLeft[i] += (fadeLeft[i] - outLeft[i]) * ramp[i]
                outRight[i] += (fadeRight[i] - outRight[i]) * ramp[i]
            }
            current.update(from: next, count: sources)
        }
        slot = (slot + 1) % Self.capacity
    }

    private static func zeroed(_ count: Int) -> UnsafeMutablePointer<Float> {
        let pointer = UnsafeMutablePointer<Float>.allocate(capacity: count)
        pointer.initialize(repeating: 0, count: count)
        return pointer
    }

    private func push(_ input: UnsafePointer<Float>, source: Int) {
        let frame = history[source]
        frame.update(from: frame + block, count: block)
        (frame + block).update(from: input, count: block)
        let offset = slot * bins
        fft.forward(frame, re: inputRe[source] + offset, im: inputIm[source] + offset)
    }

    private func render(
        room: RoomFilters,
        tails: [Int],
        positions: UnsafePointer<Int>,
        outLeft: UnsafeMutablePointer<Float>,
        outRight: UnsafeMutablePointer<Float>
    ) {
        render(room: room, tails: tails, positions: positions, ear: 0, into: outLeft)
        render(room: room, tails: tails, positions: positions, ear: 1, into: outRight)
    }

    private func render(room: RoomFilters, tails: [Int], positions: UnsafePointer<Int>, ear: Int, into out: UnsafeMutablePointer<Float>) {
        accRe.update(repeating: 0, count: bins)
        accIm.update(repeating: 0, count: bins)
        lateRe.update(repeating: 0, count: bins)
        lateIm.update(repeating: 0, count: bins)
        headRe.update(repeating: 0, count: bins)
        headIm.update(repeating: 0, count: bins)
        var gain = Float(bitPattern: lateGain.load(ordering: .relaxed))
        let used = gain == 0 ? min(room.partitions, Self.earlyPartitions) : room.partitions
        let ring = room.ring
        for source in 0..<sources {
            let headBank = isHeight[source] ? head?.height : head?.ear
            for p in 0..<used {
                let x = ((slot - p + Self.capacity) % Self.capacity) * bins
                let early = p < Self.earlyPartitions
                if early, let headBank {
                    if p < headBank.partitions {
                        let h = ((positions[source] * 2 + ear) * headBank.partitions + p) * bins
                        accumulate(inputRe[source] + x, inputIm[source] + x, headBank.re + h, headBank.im + h, into: headRe, headIm)
                    }
                    continue
                }
                let bank: FilterBank, response: Int, partition: Int
                if p < ring.partitions {
                    (bank, response, partition) = (ring, positions[source], p)
                } else if let tailBank = room.tails {
                    (bank, response, partition) = (tailBank, tails[source], p - ring.partitions)
                } else {
                    break
                }
                let h = ((response * 2 + ear) * bank.partitions + partition) * bins
                accumulate(inputRe[source] + x, inputIm[source] + x, bank.re + h, bank.im + h, into: early ? accRe : lateRe, early ? accIm : lateIm)
            }
        }
        // Scaling the packed spectrum by a real gain also scales its DC and Nyquist values correctly.
        vDSP_vsma(lateRe, 1, &gain, accRe, 1, accRe, 1, vDSP_Length(bins))
        vDSP_vsma(lateIm, 1, &gain, accIm, 1, accIm, 1, vDSP_Length(bins))
        if let head, head.directEnergy > 0 {
            var level = (room.directEnergy / head.directEnergy).squareRoot()
            vDSP_vsma(headRe, 1, &level, accRe, 1, accRe, 1, vDSP_Length(bins))
            vDSP_vsma(headIm, 1, &level, accIm, 1, accIm, 1, vDSP_Length(bins))
        }
        fft.inverse(re: accRe, im: accIm, into: time)
        var factor = PackedFFT.roundTripScale
        vDSP_vsmul(time + block, 1, &factor, out, 1, vDSP_Length(block))
    }

    private func accumulate(
        _ xRe: UnsafeMutablePointer<Float>,
        _ xIm: UnsafeMutablePointer<Float>,
        _ hRe: UnsafeMutablePointer<Float>,
        _ hIm: UnsafeMutablePointer<Float>,
        into sumRe: UnsafeMutablePointer<Float>,
        _ sumIm: UnsafeMutablePointer<Float>
    ) {
        // Bin 0 packs two real values, so it multiplies component-wise.
        let dc = sumRe[0] + xRe[0] * hRe[0]
        let nyquist = sumIm[0] + xIm[0] * hIm[0]
        var x = DSPSplitComplex(realp: xRe, imagp: xIm)
        var h = DSPSplitComplex(realp: hRe, imagp: hIm)
        var sum = DSPSplitComplex(realp: sumRe, imagp: sumIm)
        vDSP_zvma(&x, 1, &h, 1, &sum, 1, &sum, 1, vDSP_Length(bins))
        sumRe[0] = dc
        sumIm[0] = nyquist
    }
}

/// Supplies the input of a binaural player on the audio render thread.
protocol BlockSource: AnyObject {
    /// Writes `frames` samples for each of `sources` channels, channel after channel. Returns false for silence.
    func fill(_ inputs: UnsafeMutablePointer<Float>, sources: Int, frames: Int) -> Bool
}

/// Renders a block source through a binaural convolver on the audio render thread, one channel per source.
final class BinauralPlayer {
    private(set) var node: AVAudioSourceNode!
    private let convolver: BinauralConvolver
    private let source: BlockSource
    private let sources: Int
    private let active = Atomic<Bool>(false)
    private let block = BinauralConvolver.blockSize
    private let inputs, outLeft, outRight: UnsafeMutablePointer<Float>
    private var readIndex = BinauralConvolver.blockSize
    /// Linear gain per source, for up to sixteen sources.
    private let gains = OSAllocatedUnfairLock(initialState: SIMD16<Float>(repeating: 1))
    /// Render thread only: the gains in use, kept when the lock is busy.
    private var appliedGains = SIMD16<Float>(repeating: 1)
    /// When set, sources fold down to plain stereo instead of the binaural rendering.
    private let bypass = Atomic<Bool>(false)
    private let downmixLeft, downmixRight: [Float]

    /// One source channel per loudspeaker azimuth, each folding into stereo with its `downmix` gains when bypassed.
    init(
        room: RoomFilters,
        azimuths: [Double],
        isHeight: [Bool],
        head: HeadFilters?,
        source: BlockSource,
        downmix: [(left: Float, right: Float)]
    ) {
        precondition(downmix.count == azimuths.count)
        convolver = BinauralConvolver(room: room, azimuths: azimuths, isHeight: isHeight, head: head)
        self.source = source
        sources = azimuths.count
        downmixLeft = downmix.map(\.left)
        downmixRight = downmix.map(\.right)
        inputs = .allocate(capacity: azimuths.count * block)
        outLeft = .allocate(capacity: block)
        outRight = .allocate(capacity: block)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        node = AVAudioSourceNode(format: format) { [unowned self] _, _, frameCount, bufferList in
            render(frames: Int(frameCount), into: bufferList)
            return noErr
        }
    }

    deinit {
        for pointer in [inputs, outLeft, outRight] {
            pointer.deallocate()
        }
    }

    func setActive(_ on: Bool) {
        active.store(on, ordering: .relaxed)
    }

    /// Plays plain stereo instead of the binaural rendering; the convolver keeps running so switching back is seamless.
    func setBypass(_ on: Bool) {
        bypass.store(on, ordering: .relaxed)
    }

    func setPosition(_ position: Int, source: Int) {
        convolver.setPosition(position, source: source)
    }

    func setRoom(_ room: RoomFilters) {
        convolver.setRoom(room)
    }

    func setLateGain(_ gain: Float) {
        convolver.setLateGain(gain)
    }

    func setHead(_ head: HeadFilters) {
        convolver.setHead(head)
    }

    /// Sets a linear gain for each source in order; sources beyond the list keep unity gain.
    func setGains(_ values: [Float]) {
        var next = SIMD16<Float>(repeating: 1)
        for (source, gain) in values.prefix(next.scalarCount).enumerated() {
            next[source] = gain
        }
        gains.withLock { [next] in $0 = next }
    }

    private func render(frames: Int, into bufferList: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        let left = buffers[0].mData!.assumingMemoryBound(to: Float.self)
        let right = buffers[1].mData!.assumingMemoryBound(to: Float.self)
        guard active.load(ordering: .relaxed) else {
            left.update(repeating: 0, count: frames)
            right.update(repeating: 0, count: frames)
            return
        }
        var written = 0
        while written < frames {
            if readIndex == block {
                nextBlock()
                readIndex = 0
            }
            let count = min(block - readIndex, frames - written)
            (left + written).update(from: outLeft + readIndex, count: count)
            (right + written).update(from: outRight + readIndex, count: count)
            written += count
            readIndex += count
        }
    }

    private func nextBlock() {
        if !source.fill(inputs, sources: sources, frames: block) {
            inputs.update(repeating: 0, count: sources * block)
        }
        let previous = appliedGains
        if let current = gains.withLockIfAvailable({ $0 }) {
            appliedGains = current
        }
        // A changed gain ramps across the block, so moving the head doesn't click.
        for source in 0..<min(sources, appliedGains.scalarCount) where previous[source] != 1 || appliedGains[source] != 1 {
            var start = previous[source]
            var step = (appliedGains[source] - start) / Float(block)
            vDSP_vrampmul(inputs + source * block, 1, &start, &step, inputs + source * block, 1, vDSP_Length(block))
        }
        convolver.process(inputs: inputs, outLeft: outLeft, outRight: outRight)
        guard bypass.load(ordering: .relaxed) else { return }
        outLeft.update(repeating: 0, count: block)
        outRight.update(repeating: 0, count: block)
        for source in 0..<sources {
            var left = downmixLeft[source], right = downmixRight[source]
            vDSP_vsma(inputs + source * block, 1, &left, outLeft, 1, outLeft, 1, vDSP_Length(block))
            vDSP_vsma(inputs + source * block, 1, &right, outRight, 1, outRight, 1, vDSP_Length(block))
        }
    }
}
