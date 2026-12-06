import Foundation

/// What one program does on each 50 Hz tick after a trigger: the Paula calls
/// it makes, the frequency-sequence transpose, the volume, the period and the
/// vibrato in force.
struct HippelProgramTrace: Sendable {
    enum PaulaEvent: Equatable, Sendable {
        /// Starts a sample at once.
        case play(sample: Int, start: Int, length: Int)
        /// Takes over when the running sample or loop ends.
        case queue(sample: Int, start: Int, length: Int)
        case loop(start: Int, length: Int)
        case mute

        /// Changes what Paula plays, rather than only its loop.
        var startsSound: Bool {
            if case .loop = self { return false }
            return true
        }
    }

    struct Vibrato: Hashable, Sendable {
        var speed: Int
        var depth: Int
    }

    struct Tick: Equatable, Sendable {
        var paula: [PaulaEvent]
        /// Bit 7 set: an absolute note instead of a transpose.
        var transpose: UInt8
        var volume: Int
        var period: Int
        /// The vibrato running on this tick; nil while delayed or off.
        var vibrato: Vibrato?
    }

    var ticks: [Tick]
    var usesRandomVolume = false
    var ignoredCommands: Set<UInt8> = []
}

/// Replays one voice of NostalgicPlayer's Hippel player (`ParseEffects`,
/// `RunEffects` and the vibrato variants) from a program trigger, for a given
/// note, without portamento or position fades.
struct HippelVoiceTracer {
    private static let defaultTable: [UInt8] = [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xe1]
    /// Malformed sequences can jump in circles; the 68000 player would hang.
    private static let commandLimit = 256

    private let module: HippelModule
    private let variant: HippelPlayerVariant
    private let periods: [Int]

    private var envelopeTable: [UInt8] = []
    private var envelopePosition = 0
    private var originalEnvelope = 0
    private var currentEnvelope = 0
    private var frequencyTable: [UInt8] = []
    private var frequencyPosition = 0
    private var originalFrequency = 0
    private var currentFrequency = 0
    private var transpose: UInt8 = 0
    private var note: UInt8
    private var sample: UInt8 = 0xff
    private var tick: UInt8 = 0
    private var volume: UInt8 = 0
    private var envelopeCounter: UInt8 = 1
    private var envelopeSpeed: UInt8 = 1
    private var envelopeSustain: UInt8 = 0
    private var vibratoFlag: UInt8 = 0
    private var vibratoSpeed: UInt8 = 0
    private var vibratoDelay: UInt8 = 0
    private var vibratoDepth: UInt8 = 0
    private var vibratoDelta: UInt8 = 0
    private var slide = false
    private var slideSample = 0
    private var slideEnd = 0
    private var slideLoopPosition: UInt16 = 0
    private var slideLength: UInt16 = 0
    private var slideDelta: Int16 = 0
    private var slideCounter: Int8 = 0
    private var slideSpeed: UInt8 = 0
    private var slideActive = false
    private var slideDone = false
    private var volumeVariationDepth: UInt8 = 0
    private var volumeVariation: UInt8 = 0
    /// The COSO position fade in percent.
    private var positionFade: UInt8 = 100
    private var random: UInt16 = 0
    private var events: [HippelProgramTrace.PaulaEvent] = []
    private var usesRandomVolume = false
    private var ignoredCommands: Set<UInt8> = []

    static func trace(_ module: HippelModule, program: HippelProgramKey, note: Int, tickCount: Int) -> HippelProgramTrace {
        var tracer = HippelVoiceTracer(module: module, note: note)
        tracer.trigger(program)
        var ticks: [HippelProgramTrace.Tick] = []
        ticks.reserveCapacity(tickCount)
        for _ in 0..<max(1, tickCount) {
            tracer.parseEffects()
            let (period, volume, vibrato) = tracer.runEffects()
            ticks.append(.init(paula: tracer.events, transpose: tracer.transpose, volume: volume,
                               period: period, vibrato: vibrato))
            tracer.events.removeAll()
        }
        return HippelProgramTrace(ticks: ticks, usesRandomVolume: tracer.usesRandomVolume, ignoredCommands: tracer.ignoredCommands)
    }

    private init(module: HippelModule, note: Int) {
        self.module = module
        variant = module.variant
        periods = module.variant.periods
        self.note = UInt8(truncatingIfNeeded: note)
    }

    // MARK: - Live voice

    /// A voice for a live replay: start programs, change the note for legato
    /// notes and position transposes, and step one tick at a time.
    init(module: HippelModule) {
        self.init(module: module, note: 0)
    }

    /// Starts a program; `note` already includes the position transpose.
    mutating func start(_ program: HippelProgramKey, note: Int) {
        self.note = UInt8(truncatingIfNeeded: note)
        trigger(program)
    }

    mutating func changeNote(_ note: Int) {
        self.note = UInt8(truncatingIfNeeded: note)
    }

    mutating func setFade(_ percent: Int) {
        positionFade = UInt8(min(100, max(0, percent)))
    }

    mutating func step() -> HippelProgramTrace.Tick {
        parseEffects()
        let (period, volume, vibrato) = runEffects()
        defer { events.removeAll() }
        return .init(paula: events, transpose: transpose, volume: volume, period: period, vibrato: vibrato)
    }

    // MARK: - Trigger (SetupEnvelope)

    private mutating func trigger(_ program: HippelProgramKey) {
        if variant.muteOnTrigger { events.append(.mute) }
        let envelope = module.envelopes.indices.contains(program.envelope)
            ? module.envelopes[program.envelope]
            : HippelModule.Envelope(speed: 1, frequencyNumber: 0, vibratoSpeed: 0, vibratoDepth: 0, vibratoDelay: 0, table: [0xe1])
        envelopeCounter = envelope.speed
        envelopeSpeed = envelope.speed
        envelopeSustain = 0
        vibratoFlag = 0x40
        vibratoSpeed = envelope.vibratoSpeed
        vibratoDepth = envelope.vibratoDepth
        vibratoDelta = envelope.vibratoDepth
        vibratoDelay = envelope.vibratoDelay
        envelopeTable = envelope.table
        envelopePosition = 0
        originalEnvelope = program.envelope
        currentEnvelope = program.envelope
        frequencyTable = frequencies(program.frequency)
        frequencyPosition = 0
        originalFrequency = program.frequency
        currentFrequency = program.frequency
        tick = 0
    }

    private func frequencies(_ number: Int) -> [UInt8] {
        module.frequencies.indices.contains(number) ? module.frequencies[number] : Self.defaultTable
    }

    private func byte(_ table: [UInt8], _ index: Int) -> UInt8 { table.indices.contains(index) ? table[index] : 0 }

    private func word(_ table: [UInt8], _ index: Int) -> UInt16 { UInt16(byte(table, index)) << 8 | UInt16(byte(table, index + 1)) }

    /// The frequency-sequence byte `offset` places after the current command.
    private func argument(_ offset: Int) -> UInt8 { byte(frequencyTable, frequencyPosition + offset) }

    private func sampleLength(_ number: Int) -> Int {
        module.samples.indices.contains(number) ? module.samples[number].data.count : 0
    }

    private mutating func playWithLoop(_ number: Int) {
        guard module.samples.indices.contains(number) else { return }
        let source = module.samples[number]
        events.append(.play(sample: number, start: 0, length: source.data.count))
        if source.loops { events.append(.loop(start: source.loopStart, length: source.loopLength)) }
    }

    // MARK: - ParseEffects

    private mutating func parseEffects() {
        var budget = Self.commandLimit
        var anotherWait: Bool
        repeat {
            anotherWait = false
            guard tick == 0 else {
                tick &-= 1
                break
            }
            var oneMore: Bool
            repeat {
                oneMore = false
                budget -= 1
                guard budget > 0 else { return }
                if frequencyPosition >= frequencyTable.count {
                    currentFrequency += 1
                    frequencyTable = frequencies(currentFrequency)
                    frequencyPosition = 0
                }
                var value = byte(frequencyTable, frequencyPosition)
                guard value != 0xe1 else { break }
                if value == 0xe0 {
                    frequencyPosition = Int(byte(frequencyTable, frequencyPosition + 1) & 0x3f)
                    frequencyTable = frequencies(originalFrequency)
                    currentFrequency = originalFrequency
                    value = byte(frequencyTable, frequencyPosition)
                }
                if variant.convertEffects {
                    if value == 0xe5 { value = 0xe2 } else if value == 0xe6 { value = 0xe4 }
                }
                switch value {
                    case 0xe2 where variant.effects[2] != 0:
                        volumeVariationDepth = 0
                        sample = 0xff
                        playWithLoop(Int(argument(1)))
                        envelopePosition = 0
                        envelopeCounter = 1
                        slide = false
                        frequencyPosition += 2
                        oneMore = variant.effectLoop
                    case 0xe3 where variant.effects[3] != 0:
                        vibratoSpeed = argument(1)
                        vibratoDepth = argument(2)
                        frequencyPosition += 3
                        oneMore = variant.effectLoop
                    case 0xe4 where variant.effects[4] != 0:
                        let number = Int(argument(1))
                        if module.samples.indices.contains(number) {
                            let source = module.samples[number]
                            events.append(.queue(sample: number, start: 0, length: source.data.count))
                            if source.loops { events.append(.loop(start: source.loopStart, length: source.loopLength)) }
                        }
                        slide = false
                        frequencyPosition += 2
                        oneMore = variant.effectLoop
                    case 0xe5:
                        let number = Int(argument(1))
                        let length = sampleLength(number)
                        switch variant.effects[5] {
                            case 1:
                                if module.samples.indices.contains(number) {
                                    let source = module.samples[number]
                                    let offset = Int(argument(2)) * source.loopLength
                                    events.append(.play(sample: number, start: offset, length: max(0, source.loopLength - offset)))
                                    if source.loops { events.append(.loop(start: source.loopStart, length: source.loopLength)) }
                                }
                                frequencyPosition += 3
                            case 2:
                                events.append(.mute)
                                volumeVariationDepth = 0
                                slideSample = number
                                slideEnd = length
                                let loopPosition = word(frequencyTable, frequencyPosition + 2)
                                slideLoopPosition = loopPosition == 0xffff ? UInt16(truncatingIfNeeded: length / 2) : loopPosition
                                slideLength = word(frequencyTable, frequencyPosition + 4)
                                slideDelta = Int16(bitPattern: word(frequencyTable, frequencyPosition + 6))
                                slideSpeed = argument(8)
                                slideCounter = 0
                                slideActive = false
                                slideDone = false
                                slide = true
                                frequencyPosition += 9
                                oneMore = true
                            default:
                                ignoredCommands.insert(value)
                        }
                        envelopePosition = 0
                        envelopeCounter = 1
                    case 0xe6 where variant.effects[6] != 0:
                        slideLength = word(frequencyTable, frequencyPosition + 1)
                        slideDelta = Int16(bitPattern: word(frequencyTable, frequencyPosition + 3))
                        slideSpeed = argument(5)
                        slideCounter = 0
                        slideActive = false
                        slideDone = false
                        frequencyPosition += 6
                        oneMore = true
                    case 0xe7 where variant.effects[7] == 1:
                        let number = Int(argument(1))
                        frequencyTable = frequencies(number)
                        frequencyPosition = 0
                        originalFrequency = number
                        currentFrequency = number
                        oneMore = true
                    case 0xe7 where variant.effects[7] == 2:
                        let number = argument(1)
                        if sample != number {
                            sample = number
                            playWithLoop(Int(number))
                        }
                        envelopePosition = 0
                        envelopeCounter = 1
                        slide = false
                        frequencyPosition += 2
                        oneMore = variant.effectLoop
                    case 0xe8 where variant.effects[8] != 0:
                        tick = argument(1)
                        frequencyPosition += 2
                        anotherWait = true
                    case 0xe9 where variant.effects[9] != 0:
                        volumeVariationDepth = 0
                        sample = 0xff
                        playSubSample(Int(argument(1)), subSample: Int(argument(2)))
                        frequencyPosition += 3
                        oneMore = variant.effectLoop
                    case 0xea where variant.effects[10] != 0:
                        volumeVariationDepth = argument(1)
                        volumeVariation = 0
                        usesRandomVolume = true
                        frequencyPosition += 2
                        oneMore = true
                    default:
                        if (0xe2...0xea).contains(value) { ignoredCommands.insert(value) }
                }
                if !oneMore, !anotherWait {
                    transpose = byte(frequencyTable, frequencyPosition)
                    frequencyPosition += 1
                }
            } while oneMore
        } while anotherWait
    }

    /// E9: one part of an "SSMP" sample pack.
    private mutating func playSubSample(_ number: Int, subSample: Int) {
        guard module.samples.indices.contains(number) else { return }
        let data = module.samples[number].data
        func unsigned(_ index: Int) -> Int { data.indices.contains(index) ? Int(UInt8(bitPattern: data[index])) : 0 }
        func signed(_ index: Int) -> Int { data.indices.contains(index) ? Int(data[index]) : 0 }
        let tagged = data.count >= 4 && data[0] == 0x53 && data[1] == 0x53 && data[2] == 0x4d && data[3] == 0x50
        guard variant.skipSubSampleID || tagged else { return }
        let subSampleCount = signed(4) << 8 | unsigned(5)
        let extra = signed(6) << 8 | unsigned(7)
        let dataStart = 8 + subSampleCount * 24 + extra * 4
        let header = 8 + subSample * 24
        var start = unsigned(header) << 24 | unsigned(header + 1) << 16 | unsigned(header + 2) << 8 | unsigned(header + 3)
        var end = unsigned(header + 4) << 24 | unsigned(header + 5) << 16 | unsigned(header + 6) << 8 | unsigned(header + 7)
        if variant.e9Ands {
            start &= ~1
            end &= ~1
        }
        let offset = dataStart + start
        guard offset >= 0, offset < data.count else { return }
        let length = min(end - start, data.count - offset)
        guard length > 0 else { return }
        events.append(.play(sample: number, start: offset, length: length))
        envelopePosition = 0
        envelopeCounter = 1
        slide = false
    }

    // MARK: - RunEffects

    private mutating func runEffects() -> (period: Int, volume: Int, vibrato: HippelProgramTrace.Vibrato?) {
        runSlide()
        runEnvelope()

        var index = transpose
        if index < 0x80 { index = index &+ note }
        index &= 0x7f
        var period = UInt16(periods[min(Int(index), periods.count - 1)])
        let running = vibratoDelay == 0 && vibratoDepth > 0 && vibratoSpeed & 0x7f > 0
            ? HippelProgramTrace.Vibrato(speed: Int(vibratoSpeed), depth: Int(vibratoDepth))
            : nil
        switch variant.vibratoVersion {
            case 1: period = vibratoVersion1(index: index, period: period)
            case 2: period = vibratoVersion2(period: period)
            default: period = vibratoVersion3(period: period)
        }

        // Position fades are the song's business; only the random variation
        // of command EA shapes the program itself.
        var output = Int(volume)
        if variant.volumeFade {
            var fade = positionFade
            let depth = volumeVariationDepth
            if depth != 0 {
                if volumeVariation == 0 {
                    volumeVariationDepth = 0
                    random = Self.nextRandom(random)
                    volumeVariation = UInt8(truncatingIfNeeded: Int(depth) * Int(random & 0xff) / 255)
                }
                fade &-= volumeVariation
            }
            if fade > 127 { fade = 0 }
            output = Int(fade) * Int(volume) / 100
        }
        return (Int(period), output, running)
    }

    private static func nextRandom(_ value: UInt16) -> UInt16 {
        let sum = Int(value) + 0x4793
        let rotated = (sum >> 6) | (sum << 10)
        return UInt16(truncatingIfNeeded: rotated ^ sum)
    }

    private mutating func runSlide() {
        guard slide, !slideDone else { return }
        slideCounter &-= 1
        guard slideCounter < 0 else { return }
        slideCounter = Int8(truncatingIfNeeded: slideSpeed)
        if slideActive {
            var value = Int(slideLoopPosition) + Int(slideDelta)
            if value < 0 || value * 2 + Int(slideLength) * 2 > slideEnd {
                slideDone = true
                value = Int(slideLoopPosition)
            }
            slideLoopPosition = UInt16(truncatingIfNeeded: value)
        } else {
            slideActive = true
        }
        let length = sampleLength(slideSample)
        let start = min(Int(slideLoopPosition) * 2, length)
        var span = min(Int(slideLength) * 2, length - start)
        if span == 0 { span = length - start }
        events.append(.queue(sample: slideSample, start: start, length: span))
        events.append(.loop(start: start, length: span))
    }

    private mutating func runEnvelope() {
        var budget = Self.commandLimit
        var anotherSustain: Bool
        repeat {
            anotherSustain = false
            guard envelopeSustain == 0 else {
                envelopeSustain &-= 1
                break
            }
            envelopeCounter &-= 1
            guard envelopeCounter == 0 else { break }
            envelopeCounter = envelopeSpeed
            var oneMore: Bool
            repeat {
                oneMore = false
                budget -= 1
                guard budget > 0 else { return }
                if envelopePosition >= envelopeTable.count {
                    // Running off the end continues into the next envelope,
                    // whose five parameter bytes then read as values too.
                    currentEnvelope += 1
                    if module.envelopes.indices.contains(currentEnvelope) {
                        let next = module.envelopes[currentEnvelope]
                        envelopeTable = [next.speed, next.frequencyNumber, next.vibratoSpeed, next.vibratoDepth, next.vibratoDelay] + next.table
                    } else {
                        envelopeTable = [0xe1]
                    }
                    envelopePosition = 0
                }
                let value = envelopeTable[envelopePosition]
                switch value {
                    case 0xe0:
                        envelopePosition = max(0, Int(byte(envelopeTable, envelopePosition + 1) & 0x3f) - 5)
                        envelopeTable = module.envelopes.indices.contains(originalEnvelope) ? module.envelopes[originalEnvelope].table : [0xe1]
                        if envelopeTable.isEmpty { envelopeTable = [0xe1] }
                        currentEnvelope = originalEnvelope
                        oneMore = true
                    case 0xe1:
                        break
                    case 0xe8:
                        envelopeSustain = byte(envelopeTable, envelopePosition + 1)
                        envelopePosition += 2
                        anotherSustain = true
                    default:
                        volume = value
                        envelopePosition += 1
                }
            } while oneMore
        } while anotherSustain
    }

    // MARK: - Vibrato variants

    private mutating func vibratoVersion1(index: UInt8, period: UInt16) -> UInt16 {
        var flag = vibratoFlag
        var result = period
        if vibratoDelay == 0 {
            var scale = Int(index) * 2
            let depth = Int(vibratoDepth) * 2
            var delta = Int(vibratoDelta)
            if flag & 0x80 == 0 || flag & 0x01 == 0 {
                if flag & 0x20 == 0 {
                    delta -= Int(vibratoSpeed)
                    if delta < 0 {
                        flag |= 0x20
                        delta = 0
                    }
                } else {
                    delta += Int(vibratoSpeed)
                    if delta >= depth {
                        flag &= ~0x20
                        delta = depth
                    }
                }
                vibratoDelta = UInt8(truncatingIfNeeded: delta)
            }
            delta -= Int(vibratoDepth)
            if delta != 0 {
                scale += 160
                while scale < 256 {
                    delta += delta
                    scale += 24
                }
                result = UInt16(truncatingIfNeeded: Int(result) + delta)
            }
        } else {
            vibratoDelay -= 1
        }
        vibratoFlag = flag ^ 0x01
        return result
    }

    private mutating func vibratoVersion2(period: UInt16) -> UInt16 {
        guard vibratoDelay == 0 else {
            vibratoDelay -= 1
            return period
        }
        var flag = vibratoFlag
        let depth = Int(vibratoDepth) * 2
        var speed = Int(vibratoSpeed)
        var delta = Int(vibratoDelta)
        if speed >= 128 {
            speed &= 0x7f
            flag ^= 0x01
        }
        if flag & 0x01 == 0 {
            if flag & 0x20 == 0 {
                delta -= speed
                if delta < 0 {
                    flag |= 0x20
                    delta = 0
                }
            } else {
                delta += speed
                if delta > depth {
                    flag &= ~0x20
                    delta = depth
                }
            }
        }
        vibratoDelta = UInt8(truncatingIfNeeded: delta)
        vibratoFlag = flag
        return UInt16(truncatingIfNeeded: Int(period) + delta - Int(vibratoDepth))
    }

    private mutating func vibratoVersion3(period: UInt16) -> UInt16 {
        guard vibratoDelay == 0 else {
            vibratoDelay -= 1
            return period
        }
        var flag = vibratoFlag
        let depth = Int(vibratoDepth)
        var delta = Int(vibratoDelta)
        if flag & 0x20 == 0 {
            delta -= Int(vibratoSpeed)
            if delta < 0 {
                flag |= 0x20
                delta = 0
            }
        } else {
            delta += Int(vibratoSpeed)
            if delta > depth {
                flag &= ~0x20
                delta = depth
            }
        }
        vibratoDelta = UInt8(truncatingIfNeeded: delta)
        vibratoFlag = flag
        return UInt16(truncatingIfNeeded: Int(period) + (((delta - Int(vibratoDepth >> 1)) * Int(period)) >> 10))
    }
}
