import Foundation

/// The replayer builds TFMX songs were written for. Every game shipped its
/// own build, and they differ in a set of independent switches
/// (`TFMXBehaviour`). Detection and switches follow TFMXreplay by James
/// Chapman (MIT licence), `docs/TFMX-format.md` section 14.
enum TFMXVariant: Int, CaseIterable, Sendable {
    /// TFMX Pro and 7V: Apidya, B.C. Kid, most later games.
    case pro = 1
    /// TFMX 1.5: Turrican 1.
    case fifteen
    /// Masterblazer, Z-Out.
    case masterblazer
    /// X-Out, Fly Harder, Abandoned Places.
    case xOut
    /// Rock'n'Roll (1989).
    case rockNRoll
    /// GemX, Monkey Island: Pro-like, with older volume timing.
    case gemX
    /// Turrican 2: Pro for its 7V title, GemX-like for the small 4-voice build.
    case turrican2
    /// Turrican 3's small loading-music build.
    case turrican3Small
    /// Hexuma: Pro, but macro vibrato never reaches the hardware voices.
    case hexuma
    /// Logical: GemX-like, with pattern fade and track mute.
    case logical
    /// Danger Freak (1989): X-Out-like, but DMA starts at once.
    case dangerFreak

    var name: String {
        switch self {
            case .pro: "TFMX Pro"
            case .fifteen: "TFMX 1.5 (Turrican)"
            case .masterblazer: "Masterblazer"
            case .xOut: "X-Out"
            case .rockNRoll: "Rock'n'Roll"
            case .gemX: "GemX"
            case .turrican2: "Turrican 2"
            case .turrican3Small: "Turrican 3 (small)"
            case .hexuma: "Hexuma"
            case .logical: "Logical"
            case .dangerFreak: "Danger Freak"
        }
    }

    /// Songs that can't be told from their contents, by mdat checksum
    /// (modland's names), each checked by TFMXreplay against its game.
    private static let knownSongs: [UInt64: TFMXVariant] = [
        0x0EA0_827F_2A56_176D: .turrican2, // turrican 2 level 0-intro
        0xB065_F19B_B820_7C76: .turrican2, // turrican 2 level 1-desert
        0xDC74_42D5_4C21_0DD9: .turrican2, // turrican 2 level 2-cave
        0x7B86_7913_AD9F_A782: .turrican2, // turrican 2 level 3-flight
        0x144B_1ABF_0E85_3D75: .turrican2, // turrican 2 level 4-factory
        0x2D77_7853_0349_2C7B: .turrican2, // turrican 2 level 5-aliens
        0x1176_4AF4_AFF8_2D15: .turrican2, // turrican 2 loading
        0xB521_C066_ED2A_D597: .turrican3Small, // turrican 3 loader
        0x747B_C347_5AB7_9E79: .hexuma, // hexuma-house
        0xC40D_799D_8DC5_7214: .hexuma, // hexuma-title
        0xA9CE_5D9B_57BE_0DC7: .hexuma, // hexuma-ice
        0xFF13_A431_5D65_9C12: .hexuma, // hexuma-mine
        0xEF07_2A9D_FFE7_66A7: .hexuma, // hexuma-ocean
        0xBDC8_1052_8105_4FA0: .hexuma, // hexuma-robot
        0x5E47_EB9A_0E35_7E86: .hexuma, // hexuma-stoneage
        0xC141_B7FD_DF75_EE3A: .masterblazer, // masterblazer intro
        0x3313_9DC6_0B7C_E354: .masterblazer, // z-out
        0xF9A1_F31B_42A5_E3ED: .masterblazer, // z-out level 2
        0x103F_D5E1_829D_5F5B: .masterblazer, // z-out level 3
        0x929A_49EF_EE90_760D: .masterblazer, // z-out level 4
        0x54CA_05DA_D14C_2F49: .masterblazer, // z-out level 5
        0xFCA2_DB4D_7D67_7E36: .masterblazer, // z-out level 6
        0x668A_930D_C707_D3DF: .rockNRoll, // rocknroll-intro
        0x9CBE_EBC3_7F5C_4ADE: .fifteen, // turrican bonus
        0x8E14_2DD8_4510_48F6: .logical, // logical-titelmusic
        0x6A9B_0FB6_9D84_CC4D: .logical, // logical-choosemusic
        0xE151_5405_A6AC_22DC: .logical, // logical-levelmusic1
        0xF9A6_3869_7B1C_9AEB: .logical, // logical-levelmusic2
        0x0C8B_D2FF_0413_2506: .logical, // logical-levelmusic3
        0x3CC0_0FA7_FF2F_BA76: .logical, // logical-levelmusic4
        0x4F15_8ECB_9B28_BCD8: .dangerFreak, // danger freak
        0x9D33_CE11_1A23_4864: .dangerFreak, // danger freak-1
        0x0C48_F952_3A28_B6DC: .dangerFreak, // danger freak-2
    ]

    /// Picks a build from the song's checksum and format features.
    static func detect(_ module: TFMXModule) -> TFMXVariant {
        if let known = knownSongs[module.checksum] { return known }
        if module.magic == .odd { return .rockNRoll }
        if module.magic == .lowerCase { return .masterblazer }
        if module.hasSevenVoices { return .pro }
        // 00 with a volume is ignored by most builds, so only songs written
        // for GemX's and Monkey Island's build use it much.
        if module.dmaOffVolumes >= 10 { return .gemX }
        if module.packed { return .pro }
        if !module.hasNoteWait { return .xOut }
        return .fifteen
    }
}

/// What 00 (DMA off) does with a non-zero `b2b3`.
enum TFMXDMAOffVolume: Sendable {
    case ignored
    /// `b2` = 0: volume = velocity × 3 + `b3`; otherwise `b3` (GemX, Monkey Island).
    case voice
    /// `b2b3` goes to Paula's VOL at once (Masterblazer).
    case paula
}

/// The behaviours in which the replayer builds differ.
struct TFMXBehaviour: Sendable {
    var dmaOffVolume = TFMXDMAOffVolume.ignored
    /// Macros run before tracks within a tick (Pro); otherwise tracks first.
    var macrosFirst = false
    /// VOL is written before the voice's macro runs, so a tick late.
    var volumeLate = false
    /// With `volumeLate`: effects run before the writes (1.5, X-Out), not
    /// between the volume and period writes (Rock'n'Roll).
    var effectsFirst = false
    /// With `volumeLate`: in the tick a note arrives the voice isn't updated.
    var noteTickSkips = false
    /// Pattern events reach a voice at its next update (Rock'n'Roll).
    var interleaved = false
    /// Starting a song reads row 0 at once (Pro); otherwise on the first tick.
    var startReadsRow = false
    /// 00/13 with `b1` ≠ 0 cut on the next tick, ending this one.
    var dmaOffDefer = false
    /// The first note command after 00 `b1` ≠ 0 doesn't end the tick.
    var noteAfterB1Continues = false
    /// Trackstep EFFE0001 honours its count (otherwise it always jumps).
    var effe1Count = false
    var setPrevNoteEnds = false
    var setPeriodEnds = false
    /// Vibrato, portamento and finetune scale the period (otherwise add).
    var scaledEffects = false
    var vibratoEven = false
    var addBeginSweep = false
    var effe4Fade = false
    var faFade = false
    var splitJumps = false
    var playMacro = false
    var sid = false
    var sidFilterCarry = false
    var sidEffectsGate = false
    var mixSetting = 18
    /// 01 with `b1` = 0 holds the effects back until the next tick.
    var dmaOnDelaysEffects = false
    /// BPM sets only the CIA timer's high byte: 7093 / BPM (1.5).
    var bpmCoarse = false
    /// No BPM mode: a tempo ≥ 16 is speed (tempo − 16) at 50 Hz (X-Out).
    var noBPM = false
    var dmaWaitFromCommand = false
    var f7Time = false
    var volumeOnChange = false
    var noteSkipsEffects = false
    var noMacroJumps = false
    var noLock = false
    var noMacroVibrato = false
    var trackMute = false
    var noteSameTick = false
    var noteResetsEffects = false
    var loopExitEnds = false
    var portaFromDest = false
    var periods48 = false
    var faLineJump = false
    var envOvershoot = false
    var dmaOnImmediate = false

    /// 7V songs whose games set their mixer to something other than 18.
    private static let mixSettings: [UInt64: Int] = [
        0x4A19_44EE_4E8F_9F5C: 20, // turrican 3 intro (the game's jukebox)
        0xC40D_799D_8DC5_7214: 14, // hexuma-title
        0x7250_9D77_915C_7004: 16, // bundesliga manager-title
        0x63A0_7B49_0AE3_D90A: 13, // bckid-titel (the game's jukebox)
        0x79D9_8BA3_9100_F0C0: 17, // apidya (end)
    ]

    /// Files whose track mute words their games' own copies don't have.
    private static let ignoreMute: Set<UInt64> = [
        0xFA6B_D6B1_5CCE_8DDE, // softwaremanager-titel2
        0x488F_DB2C_B86A_BD6E, // bifi2-ongame
    ]

    init(_ requested: TFMXVariant, module: TFMXModule) {
        mixSetting = Self.mixSettings[module.checksum] ?? 18
        // Turrican 2's small 4-voice build is GemX's generation but defers
        // the 00 b1 cut; Logical's is GemX's too, with FA and track mute.
        let turrican2Small = requested == .turrican2 && !module.hasSevenVoices
        let logical = requested == .logical
        let variant: TFMXVariant = turrican2Small || logical ? .gemX : requested
        switch variant {
            case .pro, .gemX, .turrican2, .turrican3Small, .hexuma, .logical:
                macrosFirst = true
                startReadsRow = true
                dmaOffDefer = true
                noteAfterB1Continues = true
                effe1Count = true
                setPrevNoteEnds = true
                scaledEffects = true
                addBeginSweep = true
                effe4Fade = true
                splitJumps = true
                playMacro = true
                sid = true
                sidFilterCarry = variant != .gemX
                sidEffectsGate = variant != .gemX || turrican2Small
                dmaOnDelaysEffects = variant != .turrican2
                dmaWaitFromCommand = true
                f7Time = true
                noteSkipsEffects = variant != .gemX && variant != .turrican2
                noMacroVibrato = variant == .hexuma
                faFade = variant != .gemX || logical
                trackMute = variant == .pro || logical
                if variant == .turrican3Small {
                    addBeginSweep = false
                    noMacroJumps = true
                    noLock = true
                    splitJumps = false
                }
                if variant == .gemX {
                    volumeLate = true
                    effectsFirst = true
                    dmaOffDefer = false
                    dmaOnDelaysEffects = false
                    dmaWaitFromCommand = false
                    playMacro = false
                    dmaOffVolume = .voice
                    if turrican2Small {
                        dmaOffDefer = true
                        dmaOffVolume = .ignored
                    }
                }
            case .fifteen:
                bpmCoarse = true
                volumeLate = true
                effectsFirst = true
                effe4Fade = true
                faFade = true
                splitJumps = true
            case .masterblazer:
                volumeLate = true
                effectsFirst = true
                startReadsRow = true
                noteAfterB1Continues = true
                effe1Count = true
                setPrevNoteEnds = true
                scaledEffects = true
                effe4Fade = true
                faFade = true
                splitJumps = true
                volumeOnChange = true
                dmaOffVolume = .paula
                f7Time = true
                trackMute = true
            case .xOut, .rockNRoll, .dangerFreak:
                noBPM = true
                volumeLate = true
                setPrevNoteEnds = true
                setPeriodEnds = variant == .rockNRoll
                effectsFirst = variant != .rockNRoll
                noteTickSkips = variant != .rockNRoll
                interleaved = variant == .rockNRoll
                portaFromDest = variant == .rockNRoll
                vibratoEven = true
                faFade = true
                trackMute = variant == .rockNRoll
                if variant == .dangerFreak {
                    volumeLate = false
                    noteTickSkips = false
                    effectsFirst = true
                    noteSameTick = true
                    dmaOnImmediate = true
                    noteResetsEffects = true
                    envOvershoot = true
                    loopExitEnds = true
                    periods48 = true
                    portaFromDest = true
                    faLineJump = true
                    trackMute = true
                }
        }
        if Self.ignoreMute.contains(module.checksum) { trackMute = false }
    }
}
