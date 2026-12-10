import Foundation
import PaulincheCore

/// How the song plays one Hippel program.
struct HippelProgramPlan: Sendable {
    enum Kind: Equatable, Sendable {
        case instrument(Int)
        /// The program never sounds: a note cut.
        case rest
        /// No sample start on a player that does not mute on triggers: the
        /// running sample keeps playing at the new note.
        case tie
    }

    enum Pitch: Equatable, Sendable {
        /// A transpose added to the note and the position's track transpose.
        case relative(Int)
        /// A fixed index into the period table.
        case fixed(Int)
    }

    struct Arpeggio: Equatable, Sendable {
        var x: Int
        var y: Int
    }

    var kind: Kind
    var pitch: Pitch
    var arpeggio: Arpeggio?
    /// The vibrato in force per tick since the trigger; empty when baked in.
    var vibrato: [HippelProgramTrace.Vibrato?]
    /// Ticks after the trigger during which the program can still be heard.
    var audibleTicks: Int
    /// False when the program still sounds where its trace ends, after its
    /// longest note: it plays on until the next note, which a rest cuts.
    var fallsSilent = true
    /// Paula's volume on each tick since the trigger, as far as traced.
    var volumes: [Int] = []
    /// The instrument is the program rendered for a trigger note, not a
    /// module sample.
    var isRendered = false
    /// Instruments made for particular trigger notes (note plus track
    /// transpose), when the program's tick table or rendering depends on the
    /// note.
    var noteInstruments: [Int: Int] = [:]
    /// For a rendered program, the trigger note each trigger note's
    /// instrument was rendered for; the trace note when absent.
    var renderNotes: [Int: Int] = [:]
    /// The module sample the instrument plays as it is, and the byte it
    /// starts at: a note that carries that sample on can start where Paula is.
    var verbatimSample: VerbatimSample?
    /// Notes longer than `ticks` reach a delayed vibrato and play
    /// `instrument`, tuned where it centres; shorter ones end before it.
    var longNotes: LongNotes?

    struct LongNotes: Equatable, Sendable {
        var instrument: Int
        var ticks: Int
    }

    struct VerbatimSample: Equatable, Sendable {
        var sample: Int
        var start: Int
    }

    static let rest = HippelProgramPlan(kind: .rest, pitch: .relative(0), arpeggio: nil, vibrato: [], audibleTicks: 0)

    /// The instrument a trigger note plays, for a note `length` ticks long.
    func instrument(forNote note: Int, length: Int? = nil) -> Int? {
        guard case let .instrument(index) = kind else { return nil }
        if let longNotes, let length, length > longNotes.ticks { return longNotes.instrument }
        return noteInstruments[note] ?? index
    }

    /// For a rendered program, the trigger note the instrument a trigger
    /// note plays was rendered for; nil for module samples.
    func renderNote(forNote note: Int) -> Int? {
        isRendered ? renderNotes[note] ?? HippelInstrumentMapper.traceNote : nil
    }
}

/// Turns program traces into Cornucopia instruments. Each program becomes a
/// sample instrument whose volume envelope replays the Hippel volume sequence.
/// Its frequency sequence becomes a note-relative or fixed pitch, plus a
/// `0xy` arpeggio when it cycles through three notes; the song carries the
/// arpeggio and the vibrato as pattern effects. Programs that start more than
/// one sample or step through fixed pitches are rendered into one sample.
/// Sample slides (E5/E6) become wavetables whose window bank follows the
/// traced windows (`HippelSlideMapper`); a slide the bank cannot express
/// keeps its first window as a static loop.
enum HippelInstrumentMapper {
    struct Result {
        var instruments: [Instrument]
        var plans: [HippelProgramKey: HippelProgramPlan]
        var report: [String]
    }

    static let rootSampleRate = HippelModule.paulaClock / 214
    /// How far, in cents, the notes that reach a delayed vibrato must centre
    /// from the others before they get their own copy of the sample.
    static let longNoteCopyCents = 2
    /// The note programs are traced for; rendered note-relative programs
    /// sound at C-4 for it.
    static let traceNote = 36
    private static let bakeTickLimit = 250
    /// Renderings per note-relative program, and the sample frames they
    /// may take together beyond the first.
    private static let maxBakeVariants = 8
    private static let bakeFrameBudget = 65_536

    private struct Start: Equatable {
        var tick: Int
        var sample: Int
        var start: Int
        var length: Int
        var loop: (start: Int, length: Int)?

        static func == (lhs: Start, rhs: Start) -> Bool {
            lhs.tick == rhs.tick && lhs.sample == rhs.sample && lhs.start == rhs.start && lhs.length == rhs.length
                && lhs.loop?.start == rhs.loop?.start && lhs.loop?.length == rhs.loop?.length
        }
    }

    private enum Shape {
        case pcm(Start)
        case window(Start)
        case baked
        case silent
    }

    /// The parts of a sample instrument that decide how it sounds.
    private struct SoundKey: Hashable {
        var sample: Int
        var start: Int
        var end: Int?
        var loop: [Int]
        var envelope: [Int]
        var cents: Int
    }

    /// `triggerNotes` counts, per program, the notes (plus track transpose)
    /// that start it; `noteSpans` how many of them last how many ticks.
    static func map(_ module: HippelModule, horizons: [HippelProgramKey: Int], ticksPerRow: Int,
                    triggerNotes: [HippelProgramKey: [Int: Int]] = [:],
                    noteSpans: [HippelProgramKey: [HippelNoteSpan: Int]] = [:]) throws -> Result {
        var ids = HippelDeterministicIDs()
        var instruments: [Instrument] = []
        var owners: [[HippelProgramKey]] = []
        var variantGroups: [String?] = []
        var sounds: [SoundKey: Int] = [:]
        var windowBanks: [HippelSlideMapper.Design.Key: Int] = [:]
        var tables: [HippelTickTableMapper.Key: Int] = [:]
        var plans: [HippelProgramKey: HippelProgramPlan] = [:]
        var tracedVolumes: [HippelProgramKey: [Int]] = [:]
        var vibratoCopies: Set<Int> = []
        var report: [String] = []

        /// Maps a program onto tick-table instruments, one per note variant;
        /// the reason when it cannot.
        func mapTickTable(_ program: HippelProgramKey, trace: HippelProgramTrace, horizon: Int,
                          pitch planPitch: HippelProgramPlan.Pitch, audible: Int, notes: [String]) -> String? {
            switch HippelTickTableMapper.map(program, module: module, horizon: horizon, pitch: planPitch,
                                             notes: triggerNotes[program] ?? [:]) {
                case let .mapped(mapping):
                    var noteInstruments: [Int: Int] = [:]
                    var indices: [Int] = []
                    for variant in mapping.variants {
                        let index: Int
                        if let existing = tables[variant.key] {
                            index = existing
                            owners[index].append(program)
                        } else {
                            var instrument = variant.instrument
                            instrument.id = ids.next()
                            instrument.name = (instrument.windowBank?.sourceName ?? "Waves") + " Table"
                            if mapping.variants.count > 1, let note = variant.notes.first {
                                instrument.name += " " + noteName(module, HippelTickTableMapper.cellIndex(planPitch, note: note))
                            }
                            instrument.color = color(startedSamples(trace).first ?? 0)
                            if instrument.attack != nil { instrument.attack?.id = ids.next() }
                            instruments.append(.wavetable(instrument))
                            owners.append([program])
                            // The note in the name already keeps one
                            // program's variants apart.
                            variantGroups.append("table " + instrument.name)
                            index = instruments.count - 1
                            tables[variant.key] = index
                        }
                        indices.append(index)
                        for note in variant.notes + variant.borrowers { noteInstruments[note] = index }
                    }
                    plans[program] = HippelProgramPlan(kind: .instrument(indices[0]), pitch: planPitch, arpeggio: nil,
                                                       vibrato: [], audibleTicks: audible,
                                                       noteInstruments: indices.count > 1 ? noteInstruments : [:])
                    let pitchText: String = switch planPitch {
                        case let .relative(offset): offset == 0 ? "note pitch" : "note \(offset > 0 ? "+" : "")\(offset)"
                        case let .fixed(index): "fixed \(noteName(module, index))"
                    }
                    let list = orderedUnique(indices).map { "\($0 + 1)" }.joined(separator: ", ")
                    report.append("\(program) -> instrument\(Set(indices).count > 1 ? "s" : "") \(list): tick table, "
                        + "\(pitchText), \(mapping.summary)" + (notes.isEmpty ? "" : "; " + notes.joined(separator: "; ")))
                    return nil
                case let .unsupported(reason):
                    return reason
            }
        }

        for program in horizons.keys.sorted() {
            try Task.checkCancellation()
            let horizon = max(1, horizons[program] ?? 1)
            let trace = HippelVoiceTracer.trace(module, program: program, note: traceNote, tickCount: horizon)
            tracedVolumes[program] = trace.ticks.map(\.volume)
            let audible = (trace.ticks.lastIndex { $0.volume > 0 } ?? -1) + 1
            var notes: [String] = []
            if trace.usesRandomVolume { notes.append("random volume variation (EA) left out") }
            if !trace.ignoredCommands.isEmpty {
                notes.append("ignores " + trace.ignoredCommands.sorted().map { String(format: "%02X", $0) }.joined(separator: " "))
            }

            guard audible > 0 else {
                plans[program] = .rest
                report.append("\(program): silent, becomes a note cut")
                continue
            }
            var shape = shape(of: trace, module: module)
            let lane = Array(trace.ticks.prefix(audible).map(\.transpose))
            var pitch = analysePitch(lane)
            if case .varyingFixed = pitch, case .pcm = shape { shape = .baked }

            switch shape {
                case .silent:
                    guard !module.variant.muteOnTrigger else {
                        plans[program] = .rest
                        report.append("\(program): starts no sample on a muting player, becomes a note cut")
                        continue
                    }
                    let (planPitch, arpeggio) = resolved(pitch, lane: lane)
                    plans[program] = HippelProgramPlan(kind: .tie, pitch: planPitch, arpeggio: arpeggio,
                                                       vibrato: trace.ticks.map(\.vibrato), audibleTicks: audible)
                    report.append("\(program): starts no sample, carries the running one on (L00) at its own volume sequence")
                    continue
                case .baked:
                    if lane.contains(where: { $0 < 0x80 }) {
                        // Waveform programs whose pitch follows the note keep
                        // their timing as tick tables at every pitch.
                        let (planPitch, _) = resolved(pitch, lane: lane)
                        guard let reason = mapTickTable(program, trace: trace, horizon: horizon, pitch: planPitch,
                                                        audible: audible, notes: notes)
                        else { continue }
                        notes.append("no tick table: \(reason)")
                    }
                    let limit = min(horizon, bakeTickLimit)
                    let fixed = lane.allSatisfy { $0 >= 0x80 }
                    // A rendering ties the program's timing to its note: a
                    // note-relative program is rendered for each trigger note,
                    // most used first, as far as the budget goes; rarer notes
                    // play the nearest rendering transposed.
                    let used = triggerNotes[program] ?? [:]
                    let ordered = fixed || used.isEmpty
                        ? [traceNote]
                        : used.sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }.map(\.key)
                    var renderings: [(note: Int, frames: [Float], rate: Double, loop: SampleLoop?,
                                      envelope: SampleVolumeEnvelope?)] = []
                    var budget = bakeFrameBudget
                    for note in ordered where renderings.count < maxBakeVariants {
                        let traced = note == traceNote ? trace
                            : HippelVoiceTracer.trace(module, program: program, note: note, tickCount: horizon)
                        let rendered = bake(traced, module: module, tickLimit: limit)
                        guard !rendered.frames.isEmpty, renderings.isEmpty || rendered.frames.count <= budget else { continue }
                        budget -= rendered.frames.count
                        renderings.append((note, rendered.frames, rendered.rate, rendered.loop, rendered.envelope))
                    }
                    guard !renderings.isEmpty else {
                        plans[program] = .rest
                        report.append("\(program): renders silent, becomes a note cut")
                        continue
                    }
                    // A note without a rendering of its own plays the nearest
                    // one transposed, which would stretch a volume sequence
                    // in the frames: it moves to the envelope instead.
                    let borrowers = fixed ? 0 : used.keys.filter { note in !renderings.contains { $0.note == note } }.count
                    if borrowers > 0 {
                        renderings = renderings.map { rendering in
                            let traced = rendering.note == traceNote ? trace
                                : HippelVoiceTracer.trace(module, program: program, note: rendering.note, tickCount: horizon)
                            let full = bake(traced, module: module, tickLimit: limit, fullVolume: true)
                            return (rendering.note, full.frames, full.rate, full.loop, full.envelope)
                        }
                    }
                    let sampleNumbers = startedSamples(trace)
                    let name = sampleNumbers.map { sampleName(module, $0) }.joined(separator: "+")
                    var indices: [Int] = []
                    for rendering in renderings {
                        var instrumentName = name
                        if renderings.count > 1 { instrumentName += " " + noteName(module, rendering.note) }
                        let instrument = SampleInstrument(
                            id: ids.next(), name: instrumentName, color: color(sampleNumbers.first ?? 0),
                            metadata: SampleMetadata(frameCount: rendering.frames.count, sampleRate: rendering.rate, channelCount: 1),
                            frames: rendering.frames,
                            source: SampleSource(kind: .importedModule, detail: "Hippel \(program) rendered"),
                            rootNote: Note(.c, octave: 4), loop: rendering.loop, volumeEnvelope: rendering.envelope)
                        instruments.append(.sample(instrument))
                        owners.append([program])
                        variantGroups.append(renderings.count > 1 ? "rendered " + instrumentName : nil)
                        indices.append(instruments.count - 1)
                    }
                    var noteInstruments: [Int: Int] = [:]
                    var renderNotes: [Int: Int] = [:]
                    if renderings.count > 1 {
                        for note in used.keys {
                            let nearest = renderings.indices.min {
                                (abs(renderings[$0].note - note), $0) < (abs(renderings[$1].note - note), $1)
                            }!
                            noteInstruments[note] = indices[nearest]
                            renderNotes[note] = renderings[nearest].note
                        }
                    } else if !fixed {
                        for note in used.keys { renderNotes[note] = renderings[0].note }
                    }
                    var plan = HippelProgramPlan(kind: .instrument(indices[0]), pitch: fixed ? .fixed(traceNote) : .relative(0),
                                                 arpeggio: nil, vibrato: [], audibleTicks: audible, isRendered: true,
                                                 noteInstruments: noteInstruments)
                    plan.renderNotes = renderNotes
                    plans[program] = plan
                    let rates = Set(renderings.map { Int($0.rate.rounded()) }).sorted().map(String.init).joined(separator: "/")
                    notes.insert(String(format: "rendered %d ticks of samples %@ at %@ Hz, %@ pitch",
                                        limit, sampleNumbers.map { "\($0)" }.joined(separator: ", "), rates,
                                        fixed ? "fixed" : "note-relative")
                        + (renderings.allSatisfy { $0.loop != nil } ? ", looping the loop it holds" : "")
                        + (renderings.count > 1 ? ", for \(renderings.count) notes" : "")
                        + (borrowers == 0 ? "" : ", \(borrowers) rarer note\(borrowers == 1 ? "" : "s") transposed"
                            + " with the volume sequence as an envelope"), at: 0)
                    report.append("\(program) -> \(name): " + notes.joined(separator: "; "))
                    continue
                case let .pcm(start), let .window(start):
                    var slide: HippelSlideMapper.Slide?
                    var slideReason: String?
                    if case .window = shape {
                        switch HippelSlideMapper.analyse(trace, module: module, audibleTicks: audible) {
                            case let .slide(found): slide = found
                            case .staticWindow: break
                            case let .unsupported(reason): slideReason = reason
                        }
                    }
                    // A PCM attack plays the fixed-pitch ticks the pitch
                    // mapping leaves out.
                    let fixedLead = (lane.lastIndex { $0 >= 0x80 } ?? -1) + 1
                    let playedLead = slide.map { fixedLead <= $0.attackTicks } == true ? fixedAttackNote(fixedLead) : nil
                    let lostPitch: Bool = switch pitch {
                        case let .approximated(_, reason): reason != playedLead && lane.contains { $0 < 0x80 }
                        case .chord: true
                        default: false
                    }
                    // A pitch sequence the cells cannot carry (neither a
                    // transpose nor an arpeggio) and a slide a window bank
                    // cannot follow stay exact in a tick table, when the
                    // sample loops a waveform or slides a window.
                    var tableReason: String?
                    if lostPitch || slideReason != nil {
                        let (planPitch, _) = resolved(pitch, lane: lane)
                        tableReason = mapTickTable(program, trace: trace, horizon: horizon, pitch: planPitch, audible: audible,
                                                   notes: notes + (slideReason.map { ["sample slide: \($0)"] } ?? []))
                        if tableReason == nil { continue }
                    }
                    if case .window = shape, slide == nil {
                        notes.append(slideReason.map {
                            "sample slide kept as its first \(start.length)-byte window: \($0) (no tick table: \(tableReason ?? ""))"
                        } ?? "plays a fixed \(start.length)-byte window")
                    }
                    if start.tick > 0, slide == nil { notes.append("starts the sample after \(start.tick) ticks; played at once") }
                    let (planPitch, arpeggio) = resolved(pitch, lane: lane)
                    // What a group of notes hears, weighed by how long each
                    // sounds: where the vibrato centres over the ticks Paula
                    // plays loud (one that starts after a one-shot has ended
                    // goes unheard), and the cents that bring the host's
                    // rounded periods back to the table.
                    let isPCM: Bool = if case .pcm = shape { true } else { false }
                    let traceDetune = vibratoDetune(trace, module: module, note: traceNote, audible: audible)
                    let tracesNotes = trace.ticks.prefix(audible).contains { $0.vibrato != nil } || abs(traceDetune.cents) >= 0.25
                    var traces: [Int: HippelProgramTrace] = [:]
                    func tuning(_ spans: [HippelNoteSpan: Int]) -> (cents: Double, held: Bool, rounding: Double) {
                        var byNote: [Int: [Int: Int]] = [:]
                        for (span, count) in spans { byNote[span.note, default: [:]][span.ticks, default: 0] += count }
                        var cents = 0.0
                        var rounding = 0.0
                        var weight = 0.0
                        var held = true
                        for (note, lengths) in byNote {
                            let ticks = Double(lengths.reduce(0) { $0 + $1.key * $1.value })
                            rounding += ticks * periodRoundingCents(module, pitch: planPitch, notes: [note: 1])
                            weight += ticks
                            guard tracesNotes else { continue }
                            let traced = traces[note] ?? HippelVoiceTracer.trace(module, program: program, note: note, tickCount: horizon)
                            traces[note] = traced
                            var sounding = soundingShare(lengths)
                            if isPCM, let share = sounding {
                                let loud = loudness(of: start, data: module.samples[start.sample].data, trace: traced,
                                                    ticks: min(audible, share.count))
                                if loud.contains(where: { $0 > 0 }) { sounding = zip(share, loud).map { $0 * $1 } }
                            }
                            let detune = vibratoDetune(traced, module: module, note: note, audible: audible, sounding: sounding)
                            cents += ticks * detune.cents
                            held = held && detune.held
                        }
                        guard weight > 0 else { return (0, true, 0) }
                        return (cents / weight, held, rounding / weight)
                    }
                    let spans = noteSpans[program] ?? [:]
                    var tuned: (cents: Double, held: Bool, rounding: Double) = spans.isEmpty
                        ? (traceDetune.cents, traceDetune.held, periodRoundingCents(module, pitch: planPitch, notes: triggerNotes[program] ?? [:]))
                        : tuning(spans)
                    // Notes that end before a delayed vibrato starts hear
                    // none of it; those that reach it get a copy of the
                    // sample tuned where it centres, when that is far
                    // enough off to pay for a second copy in chip RAM.
                    var longNotes: (ticks: Int, cents: Double, rounding: Double)?
                    if slide == nil, !tuned.held, let delay = trace.ticks.prefix(audible).firstIndex(where: { $0.vibrato != nil }), delay > 0 {
                        let short = spans.filter { $0.key.ticks <= delay }
                        let long = spans.filter { $0.key.ticks > delay }
                        if !short.isEmpty, !long.isEmpty {
                            let shortTuning = tuning(short)
                            let longTuning = tuning(long)
                            let shortCents = Int((shortTuning.cents + shortTuning.rounding).rounded())
                            let longCents = Int((longTuning.cents + longTuning.rounding).rounded())
                            if abs(longCents - shortCents) >= longNoteCopyCents {
                                tuned = shortTuning
                                longNotes = (delay, longTuning.cents, longTuning.rounding)
                            }
                        }
                    }
                    let heldCents = Int(tuned.cents.rounded())
                    if heldCents != 0 {
                        let direction = "\(abs(heldCents)) cents \(heldCents < 0 ? "flat" : "sharp")"
                        notes.append(tuned.held ? "a vibrato of speed 0 holds it \(direction)" : "its vibrato centres \(direction)")
                    }
                    let index: Int
                    let subject: String
                    let detail: String
                    var longNoteInstrument: HippelProgramPlan.LongNotes?
                    if let slide {
                        let typicalNote = triggerNotes[program]?.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key
                        let design = HippelSlideMapper.design(for: slide, trace: trace, module: module, pitch: planPitch,
                                                              typicalNote: typicalNote, detuneCents: heldCents)
                        if let existing = windowBanks[design.key] {
                            index = existing
                            owners[index].append(program)
                        } else {
                            var instrument = design.instrument
                            instrument.id = ids.next()
                            instrument.name = sampleName(module, slide.sample) + " Scan"
                            instrument.color = color(slide.sample)
                            if instrument.attack != nil { instrument.attack?.id = ids.next() }
                            instruments.append(.wavetable(instrument))
                            owners.append([program])
                            variantGroups.append("scan \(slide.sample)")
                            index = instruments.count - 1
                            windowBanks[design.key] = index
                        }
                        subject = "window bank of sample \(slide.sample)"
                        detail = ", " + design.summary
                    } else {
                        let volumes = trace.ticks.map(\.volume)
                        let envelope = volumeEnvelope(volumes)
                        let source = module.samples[start.sample]
                        let isWindow: Bool = if case .window = shape { true } else { false }
                        // Paula repeats a one-word loop of silence after one-shot samples.
                        let loop: SampleLoop? = isWindow
                            ? SampleLoop(startFrame: start.start, endFrame: start.start + start.length)
                            : start.loop.flatMap { $0.length > 2 ? SampleLoop(startFrame: $0.start, endFrame: $0.start + $0.length) : nil }
                        let end: Int? = loop == nil && start.start + start.length < source.data.count ? start.start + start.length : nil
                        let rounding = tuned.rounding
                        if Int(rounding.rounded()) != 0 {
                            notes.append("\(abs(Int(rounding.rounded()))) cents \(rounding < 0 ? "flat" : "sharp") "
                                + "to match Paula's period table")
                        }
                        func sampleInstrument(cents: Int) -> (index: Int, isNew: Bool) {
                            let key = SoundKey(sample: start.sample, start: start.start, end: end,
                                               loop: loop.map { [$0.startFrame, $0.endFrame] } ?? [],
                                               envelope: envelopeSignature(envelope), cents: cents)
                            if let existing = sounds[key] {
                                owners[existing].append(program)
                                return (existing, false)
                            }
                            // The fine tune takes the detune; the root
                            // note whole semitones beyond 100 cents.
                            let semitones = cents / 100
                            let instrument = SampleInstrument(
                                id: ids.next(), name: sampleName(module, start.sample), color: color(start.sample),
                                metadata: SampleMetadata(frameCount: source.data.count, sampleRate: rootSampleRate, channelCount: 1),
                                frames: source.data.map { Float($0) / 128 },
                                source: SampleSource(kind: .importedModule, sourceID: "\(start.sample)",
                                                     detail: "Hippel sample \(start.sample)"),
                                rootNote: Note(midiNote: 60 - semitones) ?? Note(.c, octave: 4),
                                fineTuneCents: cents - 100 * semitones,
                                startOffsetFrame: start.start, endFrame: end, loop: loop, volumeEnvelope: envelope)
                            instruments.append(.sample(instrument))
                            owners.append([program])
                            variantGroups.append("sample \(start.sample)")
                            sounds[key] = instruments.count - 1
                            return (instruments.count - 1, true)
                        }
                        index = sampleInstrument(cents: Int((tuned.cents + rounding).rounded())).index
                        if let longNotes {
                            let copy = sampleInstrument(cents: Int((longNotes.cents + longNotes.rounding).rounded()))
                            if copy.isNew { vibratoCopies.insert(copy.index) }
                            longNoteInstrument = .init(instrument: copy.index, ticks: longNotes.ticks)
                            let cents = Int(longNotes.cents.rounded())
                            notes.append("notes longer than \(longNotes.ticks) ticks reach its vibrato, which centres "
                                + "\(abs(cents)) cents \(cents < 0 ? "flat" : "sharp"): instrument \(copy.index + 1) plays them")
                        }
                        subject = "sample \(start.sample)"
                        detail = envelope == nil ? "" : ", \(envelope!.points.count)-point envelope"
                            + (envelope!.loop == nil ? "" : " with loop")
                    }

                    switch pitch {
                        case let .arpeggio(_, x, y, dropped):
                            notes.append("arpeggio 0\(String(format: "%X%X", x, y))"
                                + (ticksPerRow % 3 == 0 ? "" : ", restarting each row at speed \(ticksPerRow)"))
                            if let dropped, dropped != playedLead { notes.append(dropped) }
                        case let .approximated(_, reason):
                            if reason != playedLead { notes.append(reason + (tableReason.map { " (no tick table: \($0))" } ?? "")) }
                        case let .chord(_, x, y, reason):
                            notes.append(reason + " as the arpeggio 0\(String(format: "%X%X", x, y))"
                                + (tableReason.map { " (no tick table: \($0))" } ?? ""))
                        case .constant, .varyingFixed:
                            break
                    }
                    pitch = .constant(planPitch)
                    let vibrato = trace.ticks.map(\.vibrato)
                    if let first = vibrato.firstIndex(where: { $0 != nil }) {
                        let speeds = Set(vibrato.compactMap { $0 })
                        notes.append("vibrato" + (first > 0 ? " after \(first) ticks" : "")
                            + (speeds.count > 1 ? ", \(speeds.count) settings" : "")
                            + (arpeggio != nil ? " (dropped under the arpeggio)" : ""))
                    }
                    let verbatim: HippelProgramPlan.VerbatimSample? = if slide == nil, case .pcm = shape {
                        .init(sample: start.sample, start: start.start)
                    } else {
                        nil
                    }
                    plans[program] = HippelProgramPlan(kind: .instrument(index), pitch: planPitch, arpeggio: arpeggio,
                                                       vibrato: vibrato, audibleTicks: audible, verbatimSample: verbatim,
                                                       longNotes: longNoteInstrument)
                    let pitchText: String = switch planPitch {
                        case let .relative(offset): offset == 0 ? "note pitch" : "note \(offset > 0 ? "+" : "")\(offset)"
                        case let .fixed(index): "fixed \(noteName(module, index))"
                    }
                    report.append("\(program) -> instrument \(index + 1): \(subject), \(pitchText)\(detail)"
                        + (notes.isEmpty ? "" : "; " + notes.joined(separator: "; ")))
            }
        }

        // Instruments that share a sample get their first program in the
        // name, so the variants stay apart in the list: the volume sequence
        // for samples, and for scans also the frequency sequence that slides.
        for index in instruments.indices {
            guard let group = variantGroups[index],
                  variantGroups.filter({ $0 == group }).count > 1,
                  let first = owners[index].min()
            else { continue }
            switch instruments[index] {
                case var .sample(instrument):
                    instrument.name += String(format: " V%02d", first.envelope) + (vibratoCopies.contains(index) ? " Vibrato" : "")
                    instruments[index] = .sample(instrument)
                case var .wavetable(instrument):
                    instrument.name += String(format: " V%02d F%02d", first.envelope, first.frequency)
                    instruments[index] = .wavetable(instrument)
                case .sid:
                    // The mapper only ever builds sample and wavetable instruments.
                    break
            }
        }
        // Traced as long as the longest note and still sounding there: the
        // program keeps sounding until the next note.
        for (program, horizon) in horizons where (plans[program]?.audibleTicks ?? 0) >= max(1, horizon) {
            plans[program]?.fallsSilent = false
        }
        for (program, volumes) in tracedVolumes {
            plans[program]?.volumes = volumes
        }
        return Result(instruments: instruments, plans: plans, report: report)
    }

    // MARK: - Sources

    private static func starts(_ trace: HippelProgramTrace) -> (plays: [Start], queues: [Start]) {
        var plays: [Start] = []
        var queues: [Start] = []
        for (tick, entry) in trace.ticks.enumerated() {
            var lastKind = 0
            for event in entry.paula {
                switch event {
                    case let .play(sample, start, length):
                        plays.append(Start(tick: tick, sample: sample, start: start, length: length))
                        lastKind = 1
                    case let .queue(sample, start, length):
                        queues.append(Start(tick: tick, sample: sample, start: start, length: length))
                        lastKind = 2
                    case let .loop(start, length):
                        if lastKind == 1 { plays[plays.count - 1].loop = (start, length) }
                        if lastKind == 2 { queues[queues.count - 1].loop = (start, length) }
                    case .mute:
                        break
                }
            }
        }
        return (plays, queues)
    }

    private static func startedSamples(_ trace: HippelProgramTrace) -> [Int] {
        let (plays, queues) = starts(trace)
        var seen: [Int] = []
        for start in (plays + queues).sorted(by: { $0.tick < $1.tick }) where !seen.contains(start.sample) {
            seen.append(start.sample)
        }
        return seen
    }

    private static func shape(of trace: HippelProgramTrace, module: HippelModule) -> Shape {
        let (plays, queues) = starts(trace)
        let valid = { (start: Start) in module.samples.indices.contains(start.sample) && start.length > 0 }
        guard plays.allSatisfy(valid), queues.allSatisfy(valid) else { return .silent }
        let windows = queues.filter { module.samples[$0.sample].data.count != $0.length || $0.start != 0 }
        if let first = windows.first, plays.allSatisfy({ $0.tick <= first.tick }) {
            // A sample played before a still window too long to tune as a
            // wavetable frame is a chain like any other: a rendering keeps
            // the sound in front, which the window alone would drop. A window
            // that tunes becomes a bank with that sound as its attack, and
            // moving windows are slides.
            let still = windows.allSatisfy { $0.sample == first.sample && $0.start == first.start && $0.length == first.length }
            if still, HippelSlideMapper.frameTuning(windowLength: first.length) == nil,
               plays.contains(where: { $0.sample != first.sample || $0.start != first.start }) {
                return .baked
            }
            return .window(first)
        }
        switch (plays.count, queues.count) {
            case (0, 0):
                return .silent
            case (1, 0):
                return .pcm(plays[0])
            case (0, _) where Set(queues.map(\.sample)).count == 1:
                return .pcm(queues[0])
            default:
                // Repeated restarts of the same sample at the same place
                // (an E7 retrigger) still make one sample.
                let distinct = Set((plays + queues).map { "\($0.sample):\($0.start)" })
                return distinct.count == 1 && queues.isEmpty ? .pcm(plays[0]) : .baked
        }
    }

    // MARK: - Pitch

    private enum PitchShape {
        case constant(HippelProgramPlan.Pitch)
        case arpeggio(base: Int, x: Int, y: Int, dropped: String?)
        /// A fast pitch cycle that no arpeggio plays exactly, as the
        /// arpeggio of its notes.
        case chord(base: Int, x: Int, y: Int, reason: String)
        case approximated(HippelProgramPlan.Pitch, String)
        case varyingFixed
    }

    /// The pitch a plan plays and its arpeggio, if any.
    private static func resolved(_ shape: PitchShape, lane: [UInt8]) -> (HippelProgramPlan.Pitch, HippelProgramPlan.Arpeggio?) {
        switch shape {
            case let .constant(pitch), let .approximated(pitch, _): (pitch, nil)
            case let .arpeggio(base, x, y, _), let .chord(base, x, y, _): (.relative(base), .init(x: x, y: y))
            case .varyingFixed: (.fixed(Int(lane.first ?? 0) & 0x7f), nil)
        }
    }

    /// The detune, in cents, that a program's vibrato leaves on it, traced
    /// at `note`. COSO's version 3 vibrato swings from its depth down to zero
    /// and back around half the depth, starting at the top, so one of speed
    /// 0 keeps the period depth / 2048 above the table's: 66 cents flat for
    /// depth 80. A running one swings evenly, but the replay rounds each
    /// offset down to a whole period, which centres it half a period sharp:
    /// 6 cents at period 150, where a tracker vibrato centres on the note.
    /// The audible ticks without a running vibrato count with their most
    /// common offset, those with one with their own. `sounding`, the share of
    /// the program's notes still playing at each tick, weighs the ticks: a
    /// note cut short hears only the vibrato's first swing. Without it the
    /// swing counts over whole cycles. `held` when no vibrato sounds.
    static func vibratoDetune(_ trace: HippelProgramTrace, module: HippelModule, note: Int,
                              audible: Int, sounding: [Double]? = nil) -> (cents: Double, held: Bool) {
        let periods = module.variant.periods
        var counts: [Int: Int] = [:]
        var stillTicks: [Int] = []
        var swing: [Double] = []
        var swingTicks: [Int] = []
        for (index, tick) in trace.ticks.prefix(audible).enumerated() where tick.volume > 0 && tick.period > 0 {
            let transpose = Int(tick.transpose)
            let played = (transpose < 0x80 ? transpose + note : transpose) & 0x7f
            let table = periods[min(played, periods.count - 1)]
            let cents = 1200 * log2(Double(table) / Double(tick.period))
            if tick.vibrato == nil {
                counts[Int(cents.rounded()), default: 0] += 1
                stillTicks.append(index)
            } else if abs(cents) < 150 {
                swing.append(cents)
                swingTicks.append(index)
            }
        }
        let still = counts.values.reduce(0, +)
        let held = counts.max { ($0.value, -abs($0.key)) < ($1.value, -abs($1.key)) }?.key ?? 0
        if let sounding {
            let weight = { (tick: Int) in tick < sounding.count ? sounding[tick] : 0 }
            let stillWeight = stillTicks.map(weight).reduce(0, +)
            let swingWeights = swingTicks.map(weight)
            let swingWeight = swingWeights.reduce(0, +)
            guard stillWeight + swingWeight > 0 else { return (0, true) }
            let swingSum = zip(swing, swingWeights).map { $0 * $1 }.reduce(0, +)
            return ((Double(held) * stillWeight + swingSum) / (stillWeight + swingWeight), swingWeight == 0)
        }
        // The swing's mean over its last whole cycles: a partial one would
        // lean to one side.
        if swing.count >= 4, let cycle = (2...min(128, swing.count / 2)).first(where: { cycle in
            let whole = swing.count / cycle * cycle
            return (swing.count - whole + cycle..<swing.count).allSatisfy { swing[$0] == swing[$0 - cycle] }
        }) {
            swing = Array(swing.suffix(swing.count / cycle * cycle))
        }
        guard still + swing.count > 0 else { return (0, true) }
        return ((Double(held * still) + swing.reduce(0, +)) / Double(still + swing.count), swing.isEmpty)
    }

    /// The host plays a sample cell's period against its note's
    /// equal-tempered period rounded to a whole period, so each note sounds as
    /// far off Paula's pitch as that rounding: 3 cents sharp at D-4, 10 flat
    /// at G-5. The cents that tune a program's notes back to the period
    /// table on average, weighed by how often each starts it.
    static func periodRoundingCents(_ module: HippelModule, pitch: HippelProgramPlan.Pitch, notes: [Int: Int]) -> Double {
        let periods = module.variant.periods
        var total = 0.0
        var count = 0
        for (note, uses) in notes {
            let index: Int = switch pitch {
                case let .relative(offset): (offset + note) & 0x7f
                case let .fixed(index): index & 0x7f
            }
            guard let cellNote = HippelSongBuilder.note(forPeriod: periods[min(index, periods.count - 1)]) else { continue }
            let exact = 214 * pow(2, Double(60 - cellNote.midiNote) / 12)
            total += Double(uses) * 1200 * log2(exact / Double(cellNote.amigaPeriod))
            count += uses
        }
        return count > 0 ? total / Double(count) : 0
    }

    /// How loud Paula plays `start` on each of the first `ticks` ticks, at
    /// the traced periods and volumes: the RMS of the bytes it reads, zero
    /// once a one-shot sample has ended.
    private static func loudness(of start: Start, data: [Int8], trace: HippelProgramTrace, ticks: Int) -> [Double] {
        var squares = [Double](repeating: 0, count: data.count + 1)
        for (index, byte) in data.enumerated() { squares[index + 1] = squares[index] + Double(byte) * Double(byte) }
        func energy(_ from: Int, _ to: Int) -> Double {
            let lower = min(max(0, from), data.count)
            return squares[min(max(lower, to), data.count)] - squares[lower]
        }
        let loop = start.loop.flatMap { $0.length > 2 && $0.start >= 0 ? $0 : nil }
        // The energy of the stream's bytes `from..<to` after the start: the
        // sample, then its loop over and over.
        func played(_ from: Int, _ to: Int) -> Double {
            var total = energy(start.start + from, start.start + min(to, start.length))
            guard let loop, to > start.length else { return total }
            let first = max(from, start.length) - start.length
            let last = to - start.length
            let cycle = loop.length
            if first / cycle == (last - 1) / cycle {
                return total + energy(loop.start + first % cycle, loop.start + (last - 1) % cycle + 1)
            }
            total += energy(loop.start + first % cycle, loop.start + cycle)
            total += Double((last - 1) / cycle - first / cycle - 1) * energy(loop.start, loop.start + cycle)
            return total + energy(loop.start, loop.start + (last - 1) % cycle + 1)
        }
        var result = [Double](repeating: 0, count: max(0, ticks))
        var position = 0.0
        for tick in min(start.tick, result.count)..<min(result.count, trace.ticks.count) {
            let period = trace.ticks[tick].period
            guard period > 0 else { continue }
            let next = position + HippelModule.paulaClock / Double(period) / 50
            let from = Int(position)
            let to = max(from + 1, Int(next))
            result[tick] = (played(from, to) / Double(to - from)).squareRoot() / 128 * Double(min(64, trace.ticks[tick].volume)) / 64
            position = next
        }
        return result
    }

    /// The share of notes still sounding at each tick, from how many notes
    /// last how many ticks.
    static func soundingShare(_ lengths: [Int: Int]) -> [Double]? {
        let total = lengths.values.reduce(0, +)
        guard total > 0, let longest = lengths.keys.max() else { return nil }
        var remaining = total
        var share: [Double] = []
        share.reserveCapacity(longest)
        for tick in 0..<longest {
            share.append(Double(remaining) / Double(total))
            remaining -= lengths[tick + 1] ?? 0
        }
        return share
    }

    private static func fixedAttackNote(_ ticks: Int) -> String {
        "a \(ticks)-tick fixed-pitch attack dropped"
    }

    private static func analysePitch(_ lane: [UInt8]) -> PitchShape {
        guard let first = lane.first else { return .constant(.relative(0)) }
        if lane.allSatisfy({ $0 == first }) {
            return .constant(first >= 0x80 ? .fixed(Int(first & 0x7f)) : .relative(Int(first)))
        }
        if lane.allSatisfy({ $0 >= 0x80 }) { return .varyingFixed }

        // Settle on the relative tail; a fixed-pitch attack in front of it
        // only colours the first ticks.
        let tailStart = (lane.lastIndex { $0 >= 0x80 } ?? -1) + 1
        let tail = Array(lane[min(tailStart, lane.count - 1)...]).map(Int.init)
        let dropped = tailStart > 0 ? fixedAttackNote(tailStart) : nil
        if tail.allSatisfy({ $0 == tail[0] }) {
            return .approximated(.relative(tail[0]), dropped ?? "pitch sequence approximated")
        }
        // A three-step cycle is the tracker arpeggio, which plays its base
        // note on the ticks that are multiples of three since the trigger.
        if tail.count >= 3, tail.indices.allSatisfy({ $0 < 3 || tail[$0] == tail[$0 - 3] }) {
            func step(_ phase: Int) -> Int { tail[((phase - tailStart) % 3 + 3) % 3] }
            let base = step(0)
            let x = step(1) - base
            let y = step(2) - base
            if (0...15).contains(x), (0...15).contains(y) {
                return .arpeggio(base: base, x: x, y: y, dropped: dropped)
            }
        }
        // Otherwise keep the value the sequence ends on, or failing a steady
        // end the notes of a fast cycle or the most frequent value.
        let lastChange = (tail.indices.last { $0 > 0 && tail[$0] != tail[$0 - 1] } ?? 0)
        if tail.count - lastChange >= 4 {
            return .approximated(.relative(tail[lastChange]), "a \(tailStart + lastChange)-tick pitch attack dropped")
        }
        if let chord = chord(of: tail) {
            return .chord(base: chord.base, x: chord.x, y: chord.y,
                          reason: "a \(chord.cycle)-tick pitch cycle approximated")
        }
        let counts = Dictionary(tail.map { ($0, 1) }, uniquingKeysWith: +)
        let common = counts.max { ($0.value, -$0.key) < ($1.value, -$1.key) }!.key
        return .approximated(.relative(common), "pitch sequence approximated by its most frequent transpose")
    }

    /// The notes of a pitch sequence that ends cycling fast through a few
    /// transposes, as a tracker arpeggio: the lowest, and those above it the
    /// cycle spends most ticks on, octaves folded onto a lower note when
    /// there are more than three. The order of the notes is lost, not the
    /// chord they make. Nil for a cycle slow enough to be heard as a melody
    /// (runs over two ticks on average), of more than four notes, or wider
    /// than 15 semitones.
    private static func chord(of tail: [Int]) -> (base: Int, x: Int, y: Int, cycle: Int)? {
        guard tail.count >= 8, let cycle = (2...min(16, tail.count / 2)).first(where: { cycle in
            let checked = max(2 * cycle, tail.count / 2)
            return (tail.count - checked + cycle..<tail.count).allSatisfy { tail[$0] == tail[$0 - cycle] }
        }) else { return nil }
        let ring = Array(tail.suffix(cycle))
        let changes = ring.indices.filter { ring[$0] != ring[($0 + 1) % cycle] }.count
        guard changes > 0, cycle <= 2 * changes else { return nil }
        var ticks: [Int: Int] = [:]
        for value in ring { ticks[value, default: 0] += 1 }
        if ticks.count > 3 {
            var folded: [Int: Int] = [:]
            for value in ticks.keys.sorted() {
                if let root = folded.keys.first(where: { value > $0 && (value - $0) % 12 == 0 }) {
                    folded[root]! += ticks[value]!
                } else {
                    folded[value] = ticks[value]!
                }
            }
            ticks = folded
        }
        guard ticks.count <= 4 else { return nil }
        let notes = ticks.sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }.prefix(3).map(\.key).sorted()
        guard notes.count >= 2, let base = notes.first, let top = notes.last, top - base <= 15 else { return nil }
        if notes.count == 2 {
            // Two notes: the arpeggio's third step repeats the busier one.
            let x = top - base
            return (base, x, ticks[top]! > ticks[base]! ? x : 0, cycle)
        }
        return (base, notes[1] - base, notes[2] - base, cycle)
    }

    // MARK: - Volume

    /// The volume sequence as a stepped envelope: Paula changes the volume
    /// once a tick, so every change is a pair of points at its tick, the old
    /// value held up to it and the new one from it, where a single point
    /// would ramp across the tick before. A tail that repeats becomes the
    /// envelope loop; a steady tail holds the last point.
    static func volumeEnvelope(_ volumes: [Int]) -> SampleVolumeEnvelope? {
        let values = volumes.map { min(64, max(0, $0)) }
        guard let first = values.first, !values.allSatisfy({ $0 == 64 }) else { return nil }
        let count = values.count
        var best: (start: Int, period: Int)?
        if count >= 2 {
            for period in 1...min(64, count / 2) {
                var start = count - period
                while start > 0, values[start - 1] == values[start - 1 + period] { start -= 1 }
                guard count - start >= 2 * period else { continue }
                if best == nil || start + period < best!.start + best!.period { best = (start, period) }
            }
        }
        let loopStart = best?.start ?? count - 1
        let period = best?.period ?? 1
        let end = min(count - 1, loopStart + period)

        var points = [SampleVolumeEnvelopePoint(tick: 0, value: UInt8(first))]
        if end >= 1 {
            for tick in 1...end where values[tick] != values[tick - 1] {
                points.append(.init(tick: tick, value: UInt8(values[tick - 1])))
                points.append(.init(tick: tick, value: UInt8(values[tick])))
            }
        }
        guard period > 1 else { return SampleVolumeEnvelope(points: points) }
        for tick in [loopStart, end] where !points.contains(where: { $0.tick == tick }) {
            let insertAt = points.firstIndex { $0.tick > tick } ?? points.count
            points.insert(.init(tick: tick, value: UInt8(values[tick])), at: insertAt)
        }
        // A change at a loop bound has two points there: the loop runs from
        // and to the new value.
        let startPoint = points.lastIndex { $0.tick == loopStart }!
        let endPoint = points.lastIndex { $0.tick == end }!
        return SampleVolumeEnvelope(points: points, loop: SampleVolumeEnvelopeLoop(startPoint: startPoint, endPoint: endPoint))
    }

    private static func envelopeSignature(_ envelope: SampleVolumeEnvelope?) -> [Int] {
        guard let envelope else { return [] }
        return envelope.points.flatMap { [$0.tick, Int($0.value)] } + [envelope.loop?.startPoint ?? -1, envelope.loop?.endPoint ?? -1]
    }

    // MARK: - Rendering

    struct Rendering {
        var frames: [Float]
        var rate: Double
        /// The repeating loop the program ends on, when it holds still.
        var loop: SampleLoop?
        /// The volume the frames leave to the instrument: the sequence past
        /// the rendered ticks, relative to the volume the loop is rendered
        /// at, or all of it for a rendering at full volume; nil while it
        /// holds that volume.
        var envelope: SampleVolumeEnvelope?
    }

    /// Plays the program's Paula calls into one sample at the highest rate it
    /// uses, Paula style (no interpolation), volume included: it then plays
    /// as Paula did on any target, envelopes or not. A program that ends
    /// holding a sample loop at a steady period renders at that period's
    /// rate times the largest power of two within Paula's highest rate
    /// instead: every byte of the loop then lasts a whole number of frames,
    /// which keeps Paula's steps under the engine's linear interpolation,
    /// and the rendering loops the repetition, so it lasts as long as any
    /// note. The loop sounds at the loudest volume the note reaches after
    /// the rendered ticks, and an envelope carries the volume sequence on
    /// from there. With `fullVolume` the frames play at volume 64 and the
    /// whole sequence becomes the envelope, which keeps its timing when the
    /// rendering is transposed to another note; on the host only, as the
    /// OCS player has no sample envelopes.
    static func bake(_ trace: HippelProgramTrace, module: HippelModule, tickLimit: Int,
                     fullVolume: Bool = false) -> Rendering {
        let audibleTicks = (trace.ticks.lastIndex { $0.volume > 0 } ?? -1) + 1
        let ticks = Array(trace.ticks.prefix(min(tickLimit, audibleTicks)))
        let fastest = ticks.map { HippelModule.paulaClock / Double(max(1, $0.period)) }.max() ?? rootSampleRate
        var rate = min(28_867, max(8_000, fastest.rounded()))
        // The trace runs as long as the program's longest note: one that is
        // still for its last ticks holds still for every note.
        var held: (period: Int, length: Int, scale: Int, volume: Int)?
        var lastChange = -1
        if let last = trace.ticks.last, last.volume > 0, last.period > 0, let lastRendered = ticks.last {
            var paula = HippelPaulaVoice()
            for tick in trace.ticks { paula.apply(tick.paula) }
            lastChange = trace.ticks.lastIndex { !$0.paula.isEmpty || $0.period != last.period } ?? -1
            if let loop = paula.finalLoop, lastChange < ticks.count - 1 {
                let loopRate = HippelModule.paulaClock / Double(last.period)
                var scale = 1
                while loopRate * Double(scale * 2) <= 28_867 { scale *= 2 }
                let loudest = trace.ticks[ticks.count...].map(\.volume).max() ?? 0
                held = (last.period, loop.length, scale, fullVolume ? 64 : min(64, max(lastRendered.volume, loudest)))
                rate = loopRate * Double(scale)
            }
        }
        var paula = HippelPaulaVoice()
        var output: [Float] = []
        var carry = 0.0
        // The first frame from which the output repeats with the loop.
        var steadyFrame: Int?
        let lastVolumeChange = fullVolume ? -1 : held.map { held in ticks.lastIndex { $0.volume != held.volume } ?? -1 } ?? -1
        for (index, tick) in ticks.enumerated() {
            paula.apply(tick.paula)
            carry += rate / module.tickRate
            let frameCount = Int(carry)
            carry -= Double(frameCount)
            paula.render(frameCount: frameCount, period: tick.period, volume: fullVolume ? 64 : tick.volume, rate: rate,
                         samples: module.samples, into: &output)
            if held != nil, steadyFrame == nil, index > lastChange, index > lastVolumeChange, paula.repeating != nil {
                steadyFrame = output.count
            }
        }
        let rendered = output.count
        if let held {
            // Hold on until Paula has repeated the loop twice, and loop the
            // first repetition if the second matches it.
            let repetition = held.length * held.scale
            let limit = rendered + 2 * repetition + module.samples.reduce(0) { max($0, $1.data.count) } * held.scale
            while steadyFrame.map({ output.count - $0 < 2 * repetition }) ?? true, output.count < limit {
                paula.render(frameCount: 1, period: held.period, volume: held.volume, rate: rate,
                             samples: module.samples, into: &output)
                if steadyFrame == nil, paula.repeating != nil { steadyFrame = output.count }
            }
            if let steadyFrame, output.count - steadyFrame >= 2 * repetition {
                let end = output.count - repetition
                if (0..<repetition).allSatisfy({ output[end - repetition + $0] == output[end + $0] }) {
                    let tail = trace.ticks[ticks.count...].map { ($0.volume * 64 + held.volume / 2) / held.volume }
                    return Rendering(frames: Array(output.prefix(end)), rate: rate,
                                     loop: SampleLoop(startFrame: end - repetition, endFrame: end),
                                     envelope: fullVolume ? volumeEnvelope(trace.ticks.map(\.volume))
                                         : volumeEnvelope(Array(repeating: 64, count: ticks.count) + tail))
                }
            }
            output.removeSubrange(rendered...)
        }
        let audible = (output.lastIndex { $0 != 0 } ?? -1) + 1
        return Rendering(frames: Array(output.prefix(audible)), rate: rate, loop: nil,
                         envelope: fullVolume ? volumeEnvelope(ticks.map(\.volume)) : nil)
    }

    // MARK: - Names

    static func sampleName(_ module: HippelModule, _ index: Int) -> String {
        guard module.samples.indices.contains(index) else { return "Sample \(index)" }
        var name = module.samples[index].name
        if let colon = name.lastIndex(where: { $0 == ":" || $0 == "/" }) { name = String(name[name.index(after: colon)...]) }
        if let dot = name.lastIndex(of: "."), name.distance(from: dot, to: name.endIndex) <= 5, dot != name.startIndex {
            name = String(name[..<dot])
        }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? String(format: "Sample %02d", index) : name
    }

    static func noteName(_ module: HippelModule, _ index: Int) -> String {
        let periods = module.variant.periods
        let period = periods[min(max(0, index), periods.count - 1)]
        return HippelSongBuilder.note(forPeriod: period)?.trackerName ?? "period \(period)"
    }

    private static func orderedUnique(_ values: [Int]) -> [Int] {
        var seen = Set<Int>()
        return values.filter { seen.insert($0).inserted }
    }

    private static func color(_ sample: Int) -> InstrumentColor {
        let order = InstrumentColor.automaticAssignmentOrder
        return order[sample % order.count]
    }
}

/// Stable identifiers, so converting the same module twice yields the same file.
struct HippelDeterministicIDs {
    private var counter = 1

    mutating func next() -> UUID {
        defer { counter += 1 }
        return UUID(uuidString: String(format: "48495050-454C-494D-504F-%012X", counter))!
    }
}
