import Foundation

/// The replayer's Paula writes, tick by tick, in the text format of
/// TFMXreplay's `tfmxtrace` tool (James Chapman, MIT licence), so the port
/// can be compared with traces of the original.
public enum TFMXTrace {
    /// `songNumber` is the sub-song's slot in the file (0-31). `variant` is
    /// pro, 1.5, masterblazer, xout, rocknroll, gemx, turrican2, t3small,
    /// hexuma, logical or dangerfreak; nil or anything else detects it.
    /// `mode` "mix" prints each tick's 7V mix block and "sid" the SID
    /// buffers, in hex, instead of the writes.
    public static func trace(
        mdat: Data, smpl: Data, songNumber: Int = 0, ticks: Int = 500,
        variant: String? = nil, mode: String? = nil, mixSetting: Int = 0
    ) throws -> String {
        let module = try TFMXModule(mdat: mdat, smpl: smpl)
        guard let subSong = module.subSongs.first(where: { $0.number == songNumber }) else {
            throw TFMXImportError.noSubSong(songNumber)
        }
        let chosen = variant.flatMap(TFMXVariant.init(traceName:)) ?? TFMXVariant.detect(module)
        let paula = TFMXPaula(memory: module.smpl)
        let replayer = TFMXReplayer(module: module, behaviour: TFMXBehaviour(chosen, module: module), paula: paula)
        replayer.log = []
        replayer.setMixSetting(mixSetting)
        replayer.start(subSong)

        var out = "variant \(chosen.rawValue) subsong \(subSong.number)\nstart\n"
        func printWrites() {
            for write in replayer.log ?? [] {
                out += " \(write.voice) \(write.register.rawValue) \(String(write.value, radix: 16, uppercase: true))\n"
            }
        }
        func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
            bytes.map { String(format: "%02x", $0) }.joined()
        }
        printWrites()
        var tick = 0
        while tick < ticks, !replayer.ended {
            replayer.log = []
            replayer.tick()
            paula.advance(replayer.tickSeconds())
            switch mode {
                case "sid":
                    out += hex(paula.memory[4..<min(0x404, paula.memory.count)]) + "\n"
                case "mix":
                    out += hex(paula.mixNext.map { UInt8(bitPattern: $0) }) + "\n"
                default:
                    let blocks = (0..<4).map { String(paula.channels[$0].blockStarts) }.joined(separator: " ")
                    out += "tick \(tick) line \(replayer.line) blocks \(blocks)\n"
                    printWrites()
            }
            tick += 1
        }
        return out
    }
}

extension TFMXVariant {
    /// The names `tfmxtrace` takes.
    init?(traceName: String) {
        switch traceName {
            case "pro": self = .pro
            case "1.5": self = .fifteen
            case "masterblazer": self = .masterblazer
            case "xout": self = .xOut
            case "rocknroll": self = .rockNRoll
            case "gemx": self = .gemX
            case "turrican2": self = .turrican2
            case "t3small": self = .turrican3Small
            case "hexuma": self = .hexuma
            case "logical": self = .logical
            case "dangerfreak": self = .dangerFreak
            default: return nil
        }
    }
}
