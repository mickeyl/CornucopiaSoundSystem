import Foundation

/// One write to Paula, as the original replayer makes it.
struct TFMXPaulaWrite: Equatable, Sendable {
    enum Register: String, Sendable {
        case lc = "LC", len = "LEN", per = "PER", vol = "VOL", dmaOff = "DMA_OFF", dmaOn = "DMA_ON"
        /// A note reached the voice (log only): note << 16 | macro << 8 | velocity << 4 | track.
        case note = "NOTE"
    }

    var voice: Int
    var register: Register
    var value: UInt32
}

/// Something a pattern did to a voice, for the converter.
struct TFMXVoiceEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// A note: `started` is false when the voice was locked or the macro missing.
        case note(note: Int, macro: Int, velocity: Int, finetune: Int, started: Bool)
        case portamento(note: Int, speed: Int, rate: Int)
        case keyUp
        case vibrato(speed: Int, depth: Int)
        case envelope(step: Int, time: Int, target: Int)
    }

    /// The replayer's tick count when it happened (the first tick is 1).
    var tick: Int
    var voice: Int
    var track: Int
    var kind: Kind
}

/// The TFMX sequencer and macro engine: a Swift port of TFMXreplay's
/// `Replayer` by James Chapman (MIT licence), written from its format
/// description (`docs/TFMX-format.md`, sections 4 to 13), which was itself
/// measured from the original replayers. Its only output is writes to
/// Paula's registers, which drive `TFMXPaula`.
final class TFMXReplayer {
    private static let periods: [Int] = [
        1710, 1614, 1524, 1438, 1357, 1281, 1209, 1141, 1077, 1017, 960, 908,
        856, 810, 764, 720, 680, 642, 606, 571, 539, 509, 480, 454,
        428, 404, 381, 360, 340, 320, 303, 286, 270, 254, 240, 227,
        214, 202, 191, 180, 170, 160, 151, 143, 135, 127, 120, 113,
        214, 202, 191, 180, 170, 160, 151, 143, 135, 127, 120, 113,
        214, 202, 191, 180,
    ]
    /// Macros run in this order; in 7V hardware voice 3 (the mix) comes last.
    private static let order4 = [0, 1, 2, 3]
    private static let order7 = [0, 1, 2, 4, 5, 6, 7, 3]
    /// Guards against macros that loop without waiting.
    private static let maxCommandsPerTick = 256

    static func period(note: Int) -> Int { periods[note & 0x3F] }

    final class Track {
        var active = false
        var pattern = 0
        var step = 0
        var wait = 0
        /// F1 counter, −1 = not looping.
        var loop = -1
        var transpose = 0
        var returnPattern = 0
        var returnStep = 0
    }

    /// A triangle sweep: value += delta every tick, reversing every `count` ticks.
    struct Sweep {
        var offset: Int32 = 0
        var delta: Int32 = 0
        var count = 0
        var counter = 0

        mutating func set(_ count: Int, _ delta: Int32) {
            self.count = count
            counter = count
            self.delta = delta
            offset = 0
        }

        mutating func run() {
            offset &+= delta
            if count != 0 {
                counter -= 1
                if counter <= 0 {
                    counter = count
                    delta = -delta
                }
            }
        }
    }

    final class Voice {
        // Macro
        var macroOn = false
        var macro = 0
        var step = 0
        var wait = 0
        /// 05/10 counter, also 14's timeout; −1 = idle.
        var loop = -1
        var returnMacro = 0
        var returnStep = 0
        var hasReturn = false
        var startDelay = 0
        // Rock'n'Roll: pattern events waiting for the voice's next update.
        var queued = false
        var queuedNote = 0, queuedMacro = 0, queuedVelocity = 0, queuedFinetune = 0
        var queuedTick: UInt32 = 0
        var skipUpdate = false
        var queuedStop = false
        var queuedPorta = false
        var queuedPortaNote = 0, queuedPortaSpeed = 0, queuedPortaRate = 0
        /// The volume behind the last VOL write (Masterblazer).
        var writtenVolume = -1
        /// 1A: block starts still to come, −1 = not waiting.
        var dmaWait = -1
        var dmaWaitMark: UInt32 = 0
        // Note
        var note = 0, prevNote = 0, velocity = 0, finetune = 0
        var key = false
        // DMA
        var cutNextTick = false
        var sweepStopsAtCut = false
        var noteFree = false
        var dmaOnRequest = false
        // Sample
        var begin = 0
        var len: UInt16 = 1
        // Pitch and volume: `base` is the note's period, which portamento
        // moves toward `destPeriod`; `period` is what Paula gets.
        var period = 0, base = 0, destPeriod = 0
        var volume = 0
        // Effects
        var effects = true
        var effectsNextTick = false
        var skipEffects = false
        var vibSpeed = 0, vibDelta = 0, vibCounter = 0, vibOffset = 0
        var porta = false
        var portaSpeed = 1, portaRate = 0, portaCounter = 0
        var envelope = false
        var envStep = 0, envTime = 0, envCounter = 0, envTarget = 0
        var envOvershoot = -1
        var envFrom = -1
        var hadPeriod = false
        var addBegin = false
        var abCount = 0, abCounter = 0
        var abDelta = 0
        var lock = 0
        // SID
        var sid = false
        var sidSource: UInt32 = 0
        var sidLength = 0
        var sidMask: UInt32 = 0
        var sidStep: UInt32 = 0, sidAccel: UInt32 = 0
        var sidStepSweep = Sweep(), sidAccelSweep = Sweep(), sidLimitSweep = Sweep()
        var sidFilter = false
        var sidLimit: Int32 = 0
        var sidY = 0
        var sidDMAOff = false
        var sidEffectsRan = false
        var startMacro = 0
        var sameMacro = false
    }

    let module: TFMXModule
    let behaviour: TFMXBehaviour
    let paula: TFMXPaula
    /// Every Paula write, if set.
    var log: [TFMXPaulaWrite]?
    /// Every pattern event that reaches a voice, if set.
    var events: [TFMXVoiceEvent]?

    private(set) var tracks: [Track] = (0..<8).map { _ in Track() }
    private(set) var voices: [Voice] = (0..<8).map { _ in Voice() }
    private var subSong = TFMXModule.SubSong(number: 0, start: 0, end: 0, tempo: 5)
    private(set) var line = 0
    private var trackstepLoop = -1
    private(set) var speed = 5
    private var rowCounter = 0
    private(set) var bpm = 0
    private(set) var sevenVoices = false
    private var sevenAdjust = 0
    private var mixSetting: Int
    private var mixRestart = false
    private var playingWords = 0
    private var nextWords = 0
    private(set) var master = 64
    private(set) var tickCount: UInt32 = 0
    private var currentTrack = 0
    private var fadeTarget = 64, fadeSpeed = 0, fadeCounter = 0
    private var fading = false
    private(set) var ended = false
    /// Times the song has reached its end and looped.
    private(set) var loops = 0
    private var restarts = 0
    private var idleTicks = 0
    private var seen: [UInt64: Double] = [:]
    private var lineTime: [Double] = []
    /// Seconds played by the ticks so far.
    private(set) var time = 0.0
    /// The first loop: the time the song came back to, and when it did.
    private(set) var loopStart = -1.0
    private(set) var loopEnd = -1.0
    /// True on ticks whose rows were read (the track phase ran).
    private(set) var readRows = false
    /// Trackstep lines of patterns loaded so far: a new song position.
    private(set) var lineLoads = 0

    init(module: TFMXModule, behaviour: TFMXBehaviour, paula: TFMXPaula) {
        self.module = module
        self.behaviour = behaviour
        self.paula = paula
        mixSetting = behaviour.mixSetting
    }

    var voiceCount: Int { sevenVoices ? 7 : 4 }

    /// 0 = the setting the song's game uses.
    func setMixSetting(_ setting: Int) { mixSetting = setting != 0 ? setting : behaviour.mixSetting }

    // MARK: - Paula writes

    private func write(_ voice: Int, _ register: TFMXPaulaWrite.Register, _ value: UInt32) {
        log?.append(TFMXPaulaWrite(voice: voice, register: register, value: value))
        guard voice < paula.channels.count else { return }
        switch register {
            case .lc: paula.setLC(voice, value)
            case .len: paula.setLen(voice, UInt16(truncatingIfNeeded: value))
            case .per: paula.setPer(voice, UInt16(truncatingIfNeeded: value))
            case .vol: paula.setVol(voice, value)
            case .dmaOff:
                paula.dmaOff(voice)
                // DMA off also clears the voice's pending audio interrupt.
                voices[voice].dmaWaitMark = paula.channels[voice].blockStarts
            case .dmaOn:
                // In 7V the replayer runs after the tick's mixing, so its DMA
                // starts come 2.4 ms + 0.08 ms per word of the block late.
                let words = playingWords != 0 ? playingWords : mixWords()
                paula.dmaOn(voice, delay: sevenVoices ? 0.0024 + 0.00008 * Double(words) : 0)
            case .note: break
        }
    }

    // MARK: - Song

    func start(_ subSong: TFMXModule.SubSong) {
        self.subSong = subSong
        tracks = (0..<8).map { _ in Track() }
        voices = (0..<8).map { _ in Voice() }
        paula.reset(channels: 8)
        // Starting a song silences every voice.
        for voice in 0..<4 {
            write(voice, .vol, 0)
            write(voice, .dmaOff, 0)
        }
        line = subSong.start
        trackstepLoop = -1
        if subSong.tempo >= 16, behaviour.noBPM {
            bpm = 0
            speed = subSong.tempo - 16
        } else if subSong.tempo >= 16 {
            bpm = subSong.tempo
            speed = 0
        } else {
            bpm = 0
            speed = subSong.tempo
        }
        sevenVoices = false
        sevenAdjust = 0
        mixRestart = false
        playingWords = 0
        nextWords = 0
        master = 64
        fading = false
        ended = false
        loops = 0
        restarts = 0
        idleTicks = 0
        seen = [:]
        lineTime = Array(repeating: -1, count: module.tracksteplines)
        loopStart = -1
        loopEnd = -1
        tickCount = 0
        // The first rows are read in tick 0 (Pro) or tick 1 (1.5, X-Out).
        time = behaviour.startReadsRow ? 0 : tickSeconds()
        loadLine()
        time = 0
        rowCounter = behaviour.startReadsRow ? 0 : 1
    }

    private func markLoop(_ target: Double) {
        loops += 1
        if loopEnd < 0 {
            loopStart = target
            loopEnd = time
        }
    }

    private func timeOfLine(_ line: Int) -> Double { lineTime.indices.contains(line) ? lineTime[line] : -1 }

    func mixWords() -> Int { ((100 + max(sevenAdjust, -32)) * mixSetting + 5) / 10 }
    func mixPeriod() -> Int { (3580 + mixSetting / 2) / mixSetting }

    /// The length of the next tick in seconds.
    func tickSeconds() -> Double {
        if sevenVoices {
            // One block of the mix buffer on voice 3: about 20.2 ms.
            return Double((playingWords != 0 ? playingWords : mixWords()) * mixPeriod() * 4) / 7_093_790
        }
        if bpm >= 16 {
            // A CIA timer on the 709,379 Hz PAL clock.
            let timer = behaviour.bpmCoarse ? Double((7093 / bpm) << 8) : Double(1_790_456 / bpm)
            return timer / 709_379
        }
        // A PAL frame: 313 lines of 227 colour clocks, 49.92 Hz.
        return 71051 / TFMXPaula.clock
    }

    private func periodOf(_ note: Int, _ finetune: Int) -> Int {
        if behaviour.periods48, note & 0x3F >= 48 { return 0 }
        let base = Self.periods[note & 0x3F]
        return behaviour.scaledEffects ? (base * (256 + finetune)) >> 8 : base + finetune
    }

    private func startFade(speed: Int, target: Int) {
        fadeSpeed = speed
        fadeTarget = target
        fadeCounter = speed
        fading = speed != 0 && master != target
        if speed == 0 { master = target }
    }

    /// A note or period command; during a portamento it only sets the destination.
    private func setPeriod(_ n: Int, _ period: Int) {
        let v = voices[n]
        v.destPeriod = period
        if v.porta { return }
        v.period = period
        v.base = period
        if behaviour.volumeLate { write(n, .per, UInt32(truncatingIfNeeded: period)) }
    }

    private func resetEffects(_ v: Voice) {
        v.vibSpeed = 0
        v.vibOffset = 0
        v.porta = false
        v.envelope = false
        v.addBegin = false
    }

    // MARK: - Trackstep

    private func be16(_ offset: Int) -> Int { TFMXModule.be16(module.mdat, offset) }

    private func loadLine() {
        for _ in 0..<64 {
            guard line >= 0, line < module.tracksteplines else {
                ended = true
                return
            }
            if lineTime[line] < 0 { lineTime[line] = time }
            let at = module.trackstep + 16 * line
            if behaviour.faLineJump, module.mdat[at] == 0xFA {
                // Danger Freak: FAxx jumps to the line in the second word.
                let to = be16(at + 2)
                if to <= line { markLoop(timeOfLine(to)) }
                line = to
                continue
            }
            if be16(at) == 0xEFFE {
                let command = be16(at + 2), w3 = be16(at + 4), w4 = be16(at + 6)
                switch command {
                    case 0:
                        ended = true
                        return
                    case 1:
                        // 0 or FF00 means forever (Turrican 1 uses FF00).
                        if !behaviour.effe1Count || w4 == 0 || w4 == 0xFF00 {
                            if w3 <= line { markLoop(timeOfLine(w3)) }
                            line = w3
                            continue
                        }
                        if trackstepLoop < 0 {
                            trackstepLoop = w4
                            line = w3
                            continue
                        }
                        trackstepLoop -= 1
                        if trackstepLoop > 0 {
                            line = w3
                            continue
                        }
                        trackstepLoop = -1
                    case 2:
                        speed = w3
                        if w4 & 0xF200 == 0, w4 & 0x1FF > 15 { bpm = w4 & 0x1FF }
                    case 3:
                        if w4 & 0x8000 == 0 {
                            mixRestart = sevenVoices
                            sevenVoices = true
                            sevenAdjust = Int(Int8(truncatingIfNeeded: w4))
                            paula.setSevenVoices(true)
                        }
                    case 4:
                        if behaviour.effe4Fade { startFade(speed: w3 & 0xFF, target: w4 & 0xFF) }
                    default:
                        break
                }
                line += 1
                if line > subSong.end {
                    line = subSong.start
                    markLoop(timeOfLine(line))
                }
                continue
            }
            lineLoads += 1
            for t in 0..<8 {
                let word = be16(at + 2 * t), high = word >> 8
                let track = tracks[t]
                track.transpose = Int(Int8(truncatingIfNeeded: word))
                if high < 0x80 {
                    track.active = module.patterns[high] != 0
                    track.pattern = module.patterns[high]
                    track.step = 0
                    track.wait = 0
                    track.loop = -1
                } else if high == 0x80 {
                    // Keep the pattern running with the new transpose.
                } else if high == 0xFE {
                    let n = word & 7
                    if afterUpdate(n) {
                        voices[n].queuedStop = true
                        voices[n].queuedTick = tickCount
                    } else {
                        write(n, .dmaOff, 0)
                        voices[n].macroOn = false
                    }
                    track.active = false
                } else {
                    track.active = false
                }
            }
            return
        }
        ended = true
    }

    private func advanceLine() {
        line += 1
        if line > subSong.end {
            line = subSong.start
            markLoop(timeOfLine(line))
        }
        loadLine()
    }

    // MARK: - Patterns

    private func processRows() {
        restarts = 0
        let loopsBefore = loops
        var t = 0
        while t < 8, !ended {
            guard tracks[t].active else {
                t += 1
                continue
            }
            if runTrack(t) {
                // F0: every track is processed again in this tick.
                restarts += 1
                if restarts > 16 { return }
                t = 0
                continue
            }
            t += 1
        }
        if loops != loopsBefore { seen.removeAll() }
        guard tracks.contains(where: \.active) else { return }
        // The sequencer depends only on the trackstep and track state, so an
        // exact repeat of it is a loop.
        var hash: UInt64 = 1_469_598_103_934_665_603
        func mix(_ value: UInt64) { hash = (hash ^ value) &* 1_099_511_628_211 }
        mix(UInt64(truncatingIfNeeded: line))
        mix(UInt64(truncatingIfNeeded: trackstepLoop + 1))
        mix(UInt64(truncatingIfNeeded: speed))
        for track in tracks {
            mix(track.active ? UInt64(truncatingIfNeeded: track.pattern) : 0)
            mix(track.active ? UInt64(truncatingIfNeeded: track.step) : 0)
            mix(UInt64(truncatingIfNeeded: track.wait) << 32 | UInt64(UInt32(truncatingIfNeeded: track.loop + 1)))
            mix(UInt64(track.transpose & 0xFF) << 32 | UInt64(truncatingIfNeeded: track.returnPattern))
            mix(UInt64(truncatingIfNeeded: track.returnStep))
        }
        if let previous = seen[hash] {
            markLoop(previous)
            seen.removeAll()
        }
        if seen[hash] == nil { seen[hash] = time }
    }

    private func runTrack(_ t: Int) -> Bool {
        let track = tracks[t]
        currentTrack = t
        if track.wait > 0 {
            track.wait -= 1
            return false
        }
        // A muted track runs, but starts no notes.
        let muted = behaviour.trackMute && module.word(0x1C0 + 2 * t) != 0
        for _ in 0..<256 {
            let at = track.pattern + 4 * track.step
            guard at + 4 <= module.mdat.count else {
                track.active = false
                return false
            }
            track.step += 1
            let b0 = Int(module.mdat[at]), b1 = Int(module.mdat[at + 1]), b2 = Int(module.mdat[at + 2]), b3 = Int(module.mdat[at + 3])
            let voice = b2 & (sevenVoices ? 7 : 3)
            if b0 < 0xC0 {
                // Note: 00-7F then fetch on; 80-BF then wait b3 rows.
                let note = ((b0 & 0x3F) + track.transpose) & 0x3F
                if !muted { noteOn(b2 & 0x0F, note, b1, b2 >> 4, b0 < 0x80 ? Int(Int8(truncatingIfNeeded: b3)) : 0) }
                if b0 >= 0x80 {
                    track.wait = b3
                    return false
                }
                continue
            }
            if b0 < 0xF0 {
                // Portamento to a note: b1 = speed, b3 = rate.
                let note = ((b0 & 0x3F) + track.transpose) & 0x3F
                if !muted {
                    events?.append(TFMXVoiceEvent(tick: Int(tickCount), voice: voice, track: t,
                                                  kind: .portamento(note: note, speed: b1, rate: b3)))
                    if afterUpdate(voice) {
                        let v = voices[voice]
                        v.queuedPorta = true
                        v.queuedPortaNote = note
                        v.queuedPortaSpeed = b1
                        v.queuedPortaRate = b3
                        v.queuedTick = tickCount
                    } else {
                        startPorta(voice, note: note, speed: b1, rate: b3)
                    }
                }
                continue
            }
            switch b0 {
                case 0xF0:
                    advanceLine()
                    return true
                case 0xF1:
                    if b1 == 0 {
                        track.step = b2 << 8 | b3
                    } else if track.loop < 0 {
                        track.loop = b1
                        track.step = b2 << 8 | b3
                    } else {
                        track.loop -= 1
                        if track.loop > 0 { track.step = b2 << 8 | b3 } else { track.loop = -1 }
                    }
                case 0xF2:
                    track.pattern = module.patterns[b1 & 0x7F]
                    track.step = b2 << 8 | b3
                    if track.pattern == 0 {
                        track.active = false
                        return false
                    }
                case 0xF3:
                    track.wait = b1
                    return false
                case 0xF4, 0xFE:
                    track.active = false
                    return false
                case 0xF5:
                    voices[voice].key = false
                    events?.append(TFMXVoiceEvent(tick: Int(tickCount), voice: voice, track: t, kind: .keyUp))
                case 0xF6:
                    let v = voices[voice]
                    v.vibSpeed = b1 & 0xFE
                    v.vibDelta = Int(Int8(truncatingIfNeeded: b3))
                    v.vibCounter = v.vibSpeed >> 1
                    v.vibOffset = 0
                    events?.append(TFMXVoiceEvent(tick: Int(tickCount), voice: voice, track: t,
                                                  kind: .vibrato(speed: v.vibSpeed, depth: v.vibDelta)))
                case 0xF7:
                    // As macro 0F, one step every (b2 >> 4) + 2 ticks.
                    let v = voices[voice]
                    v.envStep = b1
                    v.envTime = behaviour.f7Time ? (b2 >> 4) + 1 : 1
                    v.envCounter = v.envTime
                    v.envTarget = b3
                    v.envelope = true
                    events?.append(TFMXVoiceEvent(tick: Int(tickCount), voice: voice, track: t,
                                                  kind: .envelope(step: b1, time: v.envTime, target: b3)))
                case 0xF8:
                    track.returnPattern = track.pattern
                    track.returnStep = track.step
                    track.pattern = module.patterns[b1 & 0x7F]
                    track.step = b2 << 8 | b3
                    if track.pattern == 0 {
                        track.active = false
                        return false
                    }
                case 0xF9:
                    track.pattern = track.returnPattern
                    track.step = track.returnStep
                case 0xFA:
                    if behaviour.faFade { startFade(speed: b1, target: b3) }
                case 0xFB:
                    let other = tracks[b2 & 7]
                    other.pattern = module.patterns[b1 & 0x7F]
                    other.active = other.pattern != 0
                    other.step = 0
                    other.wait = 0
                    other.loop = -1
                case 0xFC:
                    if b1 != 0, !behaviour.noLock { voices[voice].lock = b3 + 2 }
                default:
                    break
            }
        }
        return false
    }

    private func noteOn(_ voice: Int, _ note: Int, _ macro: Int, _ velocity: Int, _ finetune: Int) {
        let n = voice & (sevenVoices ? 7 : 3)
        let v = voices[n]
        log?.append(TFMXPaulaWrite(voice: n, register: .note,
                                   value: UInt32(note << 16 | (macro & 0x7F) << 8 | velocity << 4 | (currentTrack & 15))))
        let address = module.macros[macro & 0x7F]
        let started = v.lock <= 0 && address != 0
        events?.append(TFMXVoiceEvent(tick: Int(tickCount), voice: n, track: currentTrack,
                                      kind: .note(note: note, macro: macro & 0x7F, velocity: velocity, finetune: finetune, started: started)))
        guard started else { return }
        if afterUpdate(n) {
            v.queued = true
            v.queuedNote = note
            v.queuedMacro = macro
            v.queuedVelocity = velocity
            v.queuedFinetune = finetune
            v.queuedTick = tickCount
            return
        }
        // The macro first runs on the next tick; with tracks first, that means skipping this one.
        startNote(n, note: note, macro: macro, velocity: velocity, finetune: finetune,
                  delay: behaviour.macrosFirst || behaviour.noteSameTick ? 0 : 1)
        v.skipUpdate = behaviour.volumeLate
        v.skipEffects = behaviour.noteSkipsEffects
    }

    /// Rock'n'Roll: pattern events reach a voice at its next update.
    private func afterUpdate(_ voice: Int) -> Bool { behaviour.interleaved }

    private func startPorta(_ n: Int, note: Int, speed: Int, rate: Int) {
        let v = voices[n]
        v.destPeriod = periodOf(note, v.finetune)
        v.note = note
        v.portaSpeed = max(speed, 1)
        v.portaRate = rate
        v.portaCounter = 0
        v.porta = true
    }

    private func startNote(_ n: Int, note: Int, macro: Int, velocity: Int, finetune: Int, delay: Int) {
        let v = voices[n]
        let address = module.macros[macro & 0x7F]
        v.prevNote = v.note
        v.note = note
        v.velocity = velocity
        v.finetune = finetune
        v.key = true
        v.sameMacro = address == v.startMacro
        v.startMacro = address
        v.macro = address
        v.step = 0
        v.wait = 0
        v.loop = -1
        v.dmaWait = -1
        v.hasReturn = false
        v.macroOn = true
        v.startDelay = delay
        if behaviour.noteResetsEffects { resetEffects(v) }
    }

    // MARK: - Tick

    private func setBegin(_ n: Int, _ begin: Int) {
        voices[n].begin = begin & 0xFFFFFF
        write(n, .lc, UInt32(voices[n].begin))
    }

    private func setLen(_ n: Int, _ len: UInt16) {
        voices[n].len = len
        write(n, .len, UInt32(len))
    }

    func tick() {
        guard !ended else { return }
        tickCount &+= 1
        readRows = false
        let order = sevenVoices ? Self.order7 : Self.order4

        func macroPhase() {
            // Deferred cuts (00/13 with b1 ≠ 0) come together first.
            for n in order where voices[n].cutNextTick {
                let v = voices[n]
                v.cutNextTick = false
                if v.sweepStopsAtCut { v.addBegin = false }
                write(n, .dmaOff, 0)
            }
            for n in order { runVoice(n) }
            // DMA starts are batched at the end, then every voice's period.
            for n in order where voices[n].dmaOnRequest {
                voices[n].dmaOnRequest = false
                write(n, .dmaOn, 0)
            }
            if !behaviour.volumeLate {
                for n in order {
                    let v = voices[n]
                    if v.period != 0 || (behaviour.periods48 && v.hadPeriod) {
                        write(n, .per, UInt32(truncatingIfNeeded: v.period))
                    }
                    v.hadPeriod = v.hadPeriod || v.period != 0
                }
            }
        }
        func trackPhase() {
            if rowCounter > 0 {
                rowCounter -= 1
                return
            }
            readRows = true
            processRows()
            rowCounter = speed
        }

        if behaviour.macrosFirst {
            macroPhase()
            trackPhase()
        } else {
            trackPhase()
            macroPhase()
        }
        if sevenVoices {
            // The tick lasts as long as the block playing, mixed last tick.
            // A mid-song EFFE0003 restarts the mixer: only 2 words of the
            // block play, then a silent gap as long as a new block.
            let gap = mixRestart ? 2 * mixWords() : 0
            let bytes = mixRestart ? 4 : 2 * mixWords()
            paula.mixBlock(bytes: bytes, period: mixPeriod(), mixed: mixRestart ? 2 * nextWords : bytes, silence: gap)
            playingWords = nextWords != 0 ? nextWords : (bytes + gap) / 2
            nextWords = (bytes + gap) / 2
            mixRestart = false
        }
        for v in voices where v.lock > 0 { v.lock -= 1 }
        // Jingles end by stopping every track; let the last sounds ring for two seconds.
        if tracks.contains(where: \.active) {
            idleTicks = 0
        } else {
            idleTicks += 1
            if Double(idleTicks) * tickSeconds() >= 2 { ended = true }
        }
        time += tickSeconds()
    }

    private func runVoice(_ n: Int) {
        let v = voices[n]
        func writeVolume() {
            // Masterblazer: at full master volume, VOL is written only on change.
            if behaviour.volumeOnChange, master == 64, v.volume == v.writtenVolume { return }
            v.writtenVolume = v.volume
            write(n, .vol, UInt32(truncatingIfNeeded: v.volume * master / 64))
            if sevenVoices, n >= 4 { paula.setMixVolume(n, v.volume) }
        }
        func runEffects() {
            if v.skipEffects {
                // Pro: the update in which a note's macro starts runs no effects.
                v.skipEffects = false
                if v.effectsNextTick {
                    v.effectsNextTick = false
                    v.effects = true
                }
            } else if v.effectsNextTick {
                v.effectsNextTick = false
                v.effects = true
            } else if v.effects {
                effects(n)
                v.sidEffectsRan = true
            }
            // In 7V the fade steps for the seven real voices, not hardware voice 3.
            if !(sevenVoices && n == 3) { fadeStep() }
        }
        if v.queuedStop, v.queuedTick != tickCount {
            v.queuedStop = false
            write(n, .dmaOff, 0)
            v.macroOn = false
        }
        // Rock'n'Roll: the update in which a queued note starts writes neither volume nor period.
        var writes = true
        if v.queued, v.queuedTick != tickCount {
            v.queued = false
            startNote(n, note: v.queuedNote, macro: v.queuedMacro, velocity: v.queuedVelocity,
                      finetune: v.queuedFinetune, delay: 0)
            writes = false
        }
        if v.queuedPorta, v.queuedTick != tickCount {
            v.queuedPorta = false
            startPorta(n, note: v.queuedPortaNote, speed: v.queuedPortaSpeed, rate: v.queuedPortaRate)
        }
        if behaviour.volumeLate, behaviour.macrosFirst, v.skipUpdate {
            // GemX: the first update after a note runs only the new macro.
            v.skipUpdate = false
            runMacro(n)
        } else if behaviour.volumeLate {
            // In the tick a note arrives (tracks first), the voice isn't updated.
            if v.macroOn, v.startDelay > 0, behaviour.noteTickSkips || v.skipUpdate {
                v.skipUpdate = false
                v.startDelay -= 1
                return
            }
            // Older builds write volume and period, then run the macro.
            if behaviour.effectsFirst { runEffects() }
            if writes { writeVolume() }
            if !behaviour.effectsFirst { runEffects() }
            if v.period != 0, writes { write(n, .per, UInt32(truncatingIfNeeded: v.period)) }
            runMacro(n)
        } else if behaviour.effectsFirst {
            // Danger Freak: effects before the macro.
            runEffects()
            runMacro(n)
        } else {
            runMacro(n)
            runEffects()
        }
        // Pro rebuilds a SID buffer with the voice's effects, and not in a tick
        // whose macro ran a DMA off.
        if v.sid, !behaviour.sidEffectsGate || (v.sidEffectsRan && !v.sidDMAOff) { runSID(n) }
        v.sidEffectsRan = false
        v.sidDMAOff = false
        if !behaviour.volumeLate { writeVolume() }
    }

    private func runMacro(_ n: Int) {
        let v = voices[n]
        guard v.macroOn else { return }
        if v.startDelay > 0 {
            v.startDelay -= 1
            return
        }
        if v.wait > 0 {
            v.wait -= 1
            return
        }
        if v.dmaWait >= 0 {
            // 1A: wait for block starts since the interrupt was last cleared.
            let starts = paula.channels[n].blockStarts
            if Int(Int32(bitPattern: starts &- v.dmaWaitMark)) <= v.dmaWait { return }
            v.dmaWaitMark = starts
            v.dmaWait = -1
        }
        var count = 0
        while count < Self.maxCommandsPerTick, v.macroOn {
            count += 1
            let at = v.macro + 4 * v.step
            guard at + 4 <= module.mdat.count else {
                v.macroOn = false
                return
            }
            v.step += 1
            if exec(n, at) { return }
        }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func exec(_ n: Int, _ at: Int) -> Bool {
        let v = voices[n]
        let mdat = module.mdat
        let command = Int(mdat[at]), b1 = Int(mdat[at + 1]), b2 = Int(mdat[at + 2]), b3 = Int(mdat[at + 3])
        let w23 = b2 << 8 | b3, l123 = b1 << 16 | b2 << 8 | b3
        let signedB1 = Int(Int8(truncatingIfNeeded: b1)), signedW23 = Int(Int16(truncatingIfNeeded: w23))

        // Note commands end the tick, except the first one after a deferred DMA off.
        func noteEnds() -> Bool {
            if v.noteFree {
                v.noteFree = false
                return false
            }
            return true
        }
        func dmaOff(reset: Bool) -> Bool {
            v.sidDMAOff = true
            if reset { v.sid = false }
            if b1 != 0, behaviour.dmaOffDefer {
                // A DMA on earlier in this tick still starts the sample; the
                // cut comes next tick. The AddBegin sweep only stops with it.
                if reset {
                    let sweep = v.addBegin
                    resetEffects(v)
                    v.addBegin = sweep
                }
                v.cutNextTick = true
                v.sweepStopsAtCut = reset
                v.noteFree = true
                return true
            }
            v.dmaOnRequest = false
            if reset { resetEffects(v) }
            write(n, .dmaOff, 0)
            if b1 != 0, behaviour.noteAfterB1Continues { v.noteFree = true }
            return false
        }

        switch command {
            case 0x00:
                if w23 != 0, behaviour.dmaOffVolume == .voice {
                    // "flag / addset / vol": reaches Paula at once.
                    if b3 != 0 {
                        v.volume = b2 != 0 ? b3 : (v.velocity * 3 + b3) & 0xFF
                        write(n, .vol, UInt32(truncatingIfNeeded: v.volume * master / 64))
                    }
                } else if w23 != 0, behaviour.dmaOffVolume == .paula {
                    write(n, .vol, UInt32(w23))
                }
                return dmaOff(reset: true)
            case 0x01:
                if behaviour.dmaOnImmediate, !(sevenVoices && n >= 4) {
                    write(n, .dmaOn, 0)
                } else {
                    v.dmaOnRequest = true
                }
                if sevenVoices, n >= 4 { paula.mixLatch(n, period: v.period, volume: v.volume) }
                // Pro clears the voice's audio interrupt here.
                if behaviour.dmaWaitFromCommand { v.dmaWaitMark = paula.channels[n].blockStarts }
                if b1 >= 0x80 {
                    v.effects = false
                } else if b1 == 0, behaviour.dmaOnDelaysEffects, !(sevenVoices && n >= 4) {
                    v.effects = false
                    v.effectsNextTick = true
                } else {
                    v.effects = true
                }
                return false
            case 0x02:
                v.addBegin = false
                setBegin(n, l123)
                return false
            case 0x03:
                setLen(n, UInt16(w23))
                return false
            case 0x04:
                v.wait = w23
                return noteEnds()
            case 0x05, 0x10:
                // The counter is shared with 14's timeout.
                if command == 0x10, !v.key { return false }
                if v.loop == 0 {
                    v.loop = -1
                    return behaviour.loopExitEnds
                }
                v.loop -= 1
                if v.loop < 0 { v.loop = b1 - 1 }
                v.step = w23
                return false
            case 0x06, 0x15:
                if behaviour.noMacroJumps { return false }
                if command == 0x15 {
                    v.returnMacro = v.macro
                    v.returnStep = v.step
                    v.hasReturn = true
                }
                v.macro = module.macros[b1 & 0x7F]
                v.step = w23
                v.loop = -1
                if v.macro == 0 { v.macroOn = false }
                return false
            case 0x16:
                if v.hasReturn, !behaviour.noMacroJumps {
                    v.macro = v.returnMacro
                    v.step = v.returnStep
                    v.hasReturn = false
                }
                return false
            case 0x07:
                v.macroOn = false
                return true
            case 0x08:
                setPeriod(n, periodOf(v.note + signedB1, v.finetune + signedW23))
                return noteEnds()
            case 0x09:
                setPeriod(n, periodOf(b1, v.finetune + signedW23))
                return noteEnds()
            case 0x1F:
                setPeriod(n, periodOf(v.prevNote + signedB1, v.finetune + signedW23))
                return behaviour.setPrevNoteEnds ? noteEnds() : false
            case 0x0A:
                resetEffects(v)
                return false
            case 0x0B:
                if behaviour.portaFromDest {
                    v.base = v.destPeriod
                    if behaviour.interleaved { v.period = v.destPeriod }
                }
                v.portaSpeed = max(b1, 1)
                v.portaRate = w23
                v.portaCounter = 0
                v.porta = w23 != 0
                return false
            case 0x0C:
                if behaviour.noMacroVibrato, !(sevenVoices && n >= 4) { return false }
                v.vibSpeed = behaviour.vibratoEven ? b1 & 0xFE : b1
                v.vibDelta = Int(Int8(truncatingIfNeeded: b3))
                v.vibCounter = v.vibSpeed >> 1
                v.vibOffset = 0
                if behaviour.volumeLate, v.base != 0 {
                    v.period = v.base
                    write(n, .per, UInt32(truncatingIfNeeded: v.period))
                } else if v.base != 0, !v.porta {
                    v.period = v.base
                }
                return false
            case 0x0D:
                v.volume = (v.velocity * 3 + b3) & 0xFF
                v.envOvershoot = -1
                return false
            case 0x0E:
                v.volume = b3
                v.envOvershoot = -1
                return false
            case 0x0F:
                v.envStep = b1
                v.envTime = b2
                v.envCounter = b2
                v.envTarget = b3
                v.envelope = true
                v.envFrom = v.envOvershoot
                v.envOvershoot = -1
                return false
            case 0x11:
                v.begin = (v.begin + signedW23) & 0xFFFFFF
                write(n, .lc, UInt32(v.begin))
                if b1 != 0, behaviour.addBeginSweep {
                    v.abCount = b1
                    v.abCounter = b1
                    v.abDelta = signedW23
                    v.addBegin = true
                }
                return false
            case 0x12:
                setLen(n, UInt16(truncatingIfNeeded: Int(v.len) + signedW23))
                return false
            case 0x13:
                return dmaOff(reset: false)
            case 0x14:
                // Wait for key up, at most b3 ticks; no wait if it's already up.
                if !v.key { return false }
                if v.loop == 0 {
                    v.loop = -1
                    return false
                }
                v.loop -= 1
                if v.loop < 0 { v.loop = b3 - 1 }
                v.step -= 1
                return true
            case 0x17:
                setPeriod(n, w23)
                return behaviour.setPeriodEnds
            case 0x18:
                setBegin(n, v.begin + w23)
                setLen(n, UInt16(truncatingIfNeeded: Int(v.len) - (w23 >> 1)))
                return false
            case 0x19:
                setBegin(n, 0)
                setLen(n, 1)
                v.addBegin = false
                return false
            case 0x1A:
                let starts = paula.channels[n].blockStarts
                if !behaviour.dmaWaitFromCommand, starts != v.dmaWaitMark {
                    // Older builds: a pending interrupt passes at once.
                    v.dmaWaitMark = starts
                    return noteEnds()
                }
                v.dmaWait = w23 - (starts != v.dmaWaitMark ? 1 : 0)
                v.dmaWaitMark = starts
                return noteEnds()
            case 0x1C:
                if behaviour.splitJumps, v.note > b1 { v.step = w23 }
                return false
            case 0x1D:
                if behaviour.splitJumps, v.volume > b1 { v.step = w23 }
                return false
            case 0x21:
                if behaviour.playMacro {
                    let other = b2 & (sevenVoices ? 7 : 3)
                    noteOn(other, v.note, b1, v.velocity, Int(Int8(truncatingIfNeeded: b3)))
                }
                return false
            case 0x22:
                v.sidSource = UInt32(l123)
                if behaviour.sid {
                    v.addBegin = false
                    setBegin(n, 4 + 0x100 * n)
                }
                return false
            case 0x23:
                v.sidLength = b1 != 0 ? b1 : 256
                v.sidMask = UInt32(w23)
                if behaviour.sid {
                    setLen(n, UInt16(max(v.sidLength / 2, 1)))
                    v.sid = true
                }
                return false
            case 0x24:
                v.sidStep = UInt32(w23) << 8
                v.sidStepSweep.offset = 0
                return false
            case 0x25:
                v.sidStepSweep.count = b1
                v.sidStepSweep.counter = b1
                v.sidStepSweep.delta = Int32(signedW23)
                return false
            case 0x26:
                v.sidAccel = UInt32(l123)
                v.sidAccelSweep.offset = 0
                return false
            case 0x27:
                v.sidAccelSweep.count = b1
                v.sidAccelSweep.counter = b1
                v.sidAccelSweep.delta = Int32(signedW23)
                return false
            case 0x28:
                v.sidFilter = true
                v.sidLimit = Int32(Int8(truncatingIfNeeded: b3)) * 16
                v.sidLimitSweep.set(b1, Int32(Int8(truncatingIfNeeded: b2)))
                return false
            case 0x29:
                v.sid = b1 != 0 && behaviour.sid
                if v.sid {
                    v.sidAccel = 0
                    v.sidFilter = false
                    v.sidStepSweep = Sweep()
                    v.sidAccelSweep = Sweep()
                    v.sidLimitSweep = Sweep()
                }
                return false
            case 0x30:
                if v.sameMacro { v.step = w23 }
                return false
            default:
                // 1B, 1E, 20, 31 and unknown commands: no audible effect known.
                return false
        }
    }

    private func effects(_ n: Int) {
        let v = voices[n]
        if v.addBegin {
            v.begin = (v.begin + v.abDelta) & 0xFFFFFF
            write(n, .lc, UInt32(v.begin))
            v.abCounter -= 1
            if v.abCounter <= 0 {
                v.abCounter = v.abCount
                v.abDelta = -v.abDelta
            }
        }
        // Vibrato runs during a portamento, but only writes the period without one.
        if v.vibSpeed != 0 {
            v.vibOffset += v.vibDelta
            v.vibCounter -= 1
            if v.vibCounter == 0 {
                v.vibCounter = v.vibSpeed
                v.vibDelta = -v.vibDelta
            }
        }
        if v.vibSpeed != 0, !v.porta {
            let base = v.base
            if behaviour.scaledEffects {
                let scaled = base * v.vibOffset
                v.period = base + (scaled >= 0 ? scaled / 2048 : -((-scaled + 2047) / 2048))
            } else {
                v.period = base + v.vibOffset
            }
        }
        if v.porta {
            if v.portaCounter > 0 {
                v.portaCounter -= 1
            } else {
                v.portaCounter = v.portaSpeed - 1
                // Scaled builds multiply in 16 bits and keep 11 bits, but check
                // arrival on the whole product.
                var p = v.base
                var full: UInt32 = 0
                func scale(_ factor: Int) -> Int {
                    full = (UInt32(truncatingIfNeeded: p) &* (UInt32(truncatingIfNeeded: factor) & 0xFFFF)) >> 8
                    return Int(full & 0x7FF)
                }
                if p > v.destPeriod {
                    p = behaviour.scaledEffects ? scale(256 - v.portaRate) : p - v.portaRate
                    if behaviour.scaledEffects ? full <= UInt32(truncatingIfNeeded: v.destPeriod) : p <= v.destPeriod {
                        p = v.destPeriod
                        v.porta = false
                    }
                } else if p < v.destPeriod {
                    p = behaviour.scaledEffects ? scale(256 + v.portaRate) : p + v.portaRate
                    if behaviour.scaledEffects ? full >= UInt32(truncatingIfNeeded: v.destPeriod) : p >= v.destPeriod {
                        p = v.destPeriod
                        v.porta = false
                    }
                } else {
                    v.porta = false
                }
                v.base = p
                v.period = p
            }
        }
        if v.envelope, v.envTime != 0 {
            // Time 0 never changed the volume in traces, so it's treated as off.
            if v.envCounter > 0 {
                v.envCounter -= 1
            } else {
                v.envCounter = v.envTime
                if v.envFrom >= 0 {
                    v.volume = v.envFrom
                    v.envFrom = -1
                }
                if v.volume < v.envTarget {
                    v.volume += v.envStep
                    if v.volume >= v.envTarget {
                        if behaviour.envOvershoot { v.envOvershoot = v.volume }
                        v.volume = v.envTarget
                        v.envelope = false
                    }
                } else if v.volume > v.envTarget {
                    v.volume -= v.envStep
                    if v.volume <= v.envTarget {
                        if behaviour.envOvershoot { v.envOvershoot = v.volume }
                        v.volume = v.envTarget
                        v.envelope = false
                    }
                } else {
                    v.envelope = false
                }
            }
        }
    }

    private func fadeStep() {
        guard fading else { return }
        fadeCounter -= 1
        if fadeCounter <= 0 {
            fadeCounter = fadeSpeed
            master += master < fadeTarget ? 1 : master > fadeTarget ? -1 : 0
        }
        if master == fadeTarget { fading = false }
    }

    /// §12: rebuild the voice's buffer from the source window, then sweep.
    private func runSID(_ n: Int) {
        let v = voices[n]
        let out = 4 + 0x100 * n
        var step = v.sidStep &+ UInt32(bitPattern: v.sidStepSweep.offset)
        let accel = v.sidAccel &+ UInt32(bitPattern: v.sidAccelSweep.offset)
        var phase: UInt32 = 0
        var y = behaviour.sidFilterCarry ? v.sidY : 0
        let limit = Int(Int8(truncatingIfNeeded: (v.sidLimit &+ v.sidLimitSweep.offset) >> 4))
        let count = paula.memory.count
        for index in 0..<v.sidLength {
            step &+= accel
            phase &+= step
            let source = Int(v.sidSource &+ ((phase >> 16) & v.sidMask))
            var x = source < count ? Int(Int8(bitPattern: paula.memory[source])) : 0
            if v.sidFilter, limit != 0 {
                if x > y {
                    let next = y + limit
                    y = next >= x || next > 127 || next < -128 ? x : next
                } else if x < y {
                    let next = y - limit
                    y = next <= x || next > 127 || next < -128 ? x : next
                }
                x = y
            }
            if out + index < count { paula.memory[out + index] = UInt8(truncatingIfNeeded: x) }
        }
        if out < count, v.sidLength > 0 { paula.writeLog?.append(out..<min(out + v.sidLength, count)) }
        if v.sidFilter { v.sidY = y }
        v.sidStepSweep.run()
        v.sidAccelSweep.run()
        v.sidLimitSweep.run()
    }
}
