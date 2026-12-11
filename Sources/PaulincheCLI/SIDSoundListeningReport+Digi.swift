import Foundation
import PaulincheCore
import PaulincheEngine
import PaulincheIO

extension SIDSoundListeningReport {
    struct DigiEntry: Encodable {
        var number: Int
        var instrument: SampleInstrument
        var occurrences: Int
        var recorded: String
        var fitted: String
    }

    static func digiCards(imported: SIDTuneSoundImport, directory: URL, cards: inout [String], options: inout [String]) throws -> [DigiEntry] {
        guard let digi = imported.result.digi else { return [] }
        var entries: [DigiEntry] = []
        for (index, sound) in digi.sounds.enumerated() {
            fputs("Rendering digi \(index + 1)/\(digi.sounds.count)\n", stderr)
            let rendering = try SIDSoundAuditionRenderer.render(digi: digi, sound: index, settings: imported.result.settings)
            let number = imported.result.sounds.count + index + 1
            let original = String(format: "digi-%02d-recorded.wav", index + 1)
            let fitted = String(format: "digi-%02d-imported.wav", index + 1)
            var players: [String] = []
            for (name, label, frames) in [(original, "A · Ursprünglicher Digi-Strom", rendering.recorded),
                                          (fitted, "B · Importierte Sample-Stimme", rendering.fitted ?? [])] {
                let url = directory.appendingPathComponent(name)
                try WAVExporter.writeMonoPCM16WAV(samples: frames, sampleRate: SIDSoundAuditionRenderer.sampleRate, to: url)
                let data = try Data(contentsOf: url).base64EncodedString()
                players.append("<label>\(label)<audio controls preload=\"none\" src=\"data:audio/wav;base64,\(data)\"></audio></label>")
            }
            cards.append("""
            <article id="sound-\(number)" data-number="\(number)">
            <h2>\(number) · \(escape(sound.instrument.name))</h2>
            <p>Sample-Kanal 4 · \(sound.occurrences) Vorkommen · \(sound.instrument.frames.count) Samplewerte</p>
            <p class="muted">A spielt die ursprünglichen D418-Schreibzugriffe zyklusgenau auf einem isolierten SID.
            B spielt die auf die feste Samplerate des vorhandenen Sample-Players umgerechneten und erneut auf 4 Bit gepackten Werte.
            Beide laufen durch reSIDfp, ohne einzelne Lautheitsnormalisierung. Dies ist eine Konvertierung, keine bitgenaue Rekonstruktion.
            Nachbarstimmen und die Wirkung des Lautstärkeregisters auf sie fehlen in dieser Einzelprobe.</p>
            <div class="players">\(players.joined())</div>
            <div class="buttons"><button data-side="0">A hören</button><button data-side="1">B hören</button><button data-stop>Stop / Anfang</button><label><input type="checkbox" data-loop> Loop</label></div>
            </article>
            """)
            options.append("<option value=\"\(number)\">\(number) · \(escape(sound.instrument.name)) · Digi</option>")
            entries.append(DigiEntry(number: number, instrument: sound.instrument, occurrences: sound.occurrences, recorded: original, fitted: fitted))
        }
        return entries
    }
}
