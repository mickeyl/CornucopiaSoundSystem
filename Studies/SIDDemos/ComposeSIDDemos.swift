import Foundation

// Compile alongside Sources/PaulincheCore/*.swift and the factory demo kit
// (see README.md).
@main
enum ComposeSIDDemos {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let usage = "Usage: compose-sid-demos [OUTPUT-DIRECTORY]"
        if arguments == ["--help"] || arguments == ["-h"] {
            print(usage)
            print("Writes 'Pulse Runner.paulinche', 'Glide Path.paulinche', 'Ring Station.paulinche' and 'Digi Break.paulinche'")
            print("(default: Sources/PaulincheIO/Resources).")
            return
        }
        guard arguments.count <= 1, arguments.first?.hasPrefix("-") != true else {
            FileHandle.standardError.write(Data("\(usage)\n".utf8))
            Foundation.exit(2)
        }
        let directory = URL(fileURLWithPath: arguments.first ?? "Sources/PaulincheIO/Resources", isDirectory: true)
        let demos = [
            (PulseRunner.title, PulseRunner.make()),
            (GlidePath.title, GlidePath.make()),
            (RingStation.title, RingStation.make()),
            (DigiBreak.title, DigiBreak.make()),
        ]
        do {
            for (title, song) in demos {
                let compilation = SIDProgramCompiler.compile(song: song)
                // A bundled demo raises no warning either.
                guard compilation.program != nil, compilation.issues.isEmpty else {
                    FileHandle.standardError.write(Data("compose-sid-demos: \(title) does not compile cleanly: \(compilation.issues)\n".utf8))
                    Foundation.exit(1)
                }
                let data = try PaulincheProjectCodec.encode(song)
                let decoded = try PaulincheProjectCodec.decode(data)
                precondition(decoded == song, "codec round trip changed \(title)")
                let url = directory.appendingPathComponent("\(title).paulinche")
                try data.write(to: url, options: .atomic)
                let rows = song.patterns.reduce(0) { $0 + $1.rows.count }
                print("Saved \(url.path): \(song.orders.count) orders, \(rows) pattern rows, \(song.instruments.count) instruments")
            }
        } catch {
            FileHandle.standardError.write(Data("compose-sid-demos: \(error)\n".utf8))
            Foundation.exit(1)
        }
    }
}
