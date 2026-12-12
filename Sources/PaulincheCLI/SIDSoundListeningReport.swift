import Foundation
import PaulincheCore
import PaulincheEngine
import PaulincheIO

/// Offline listening artifacts only; no tune or generated audio belongs in the repository.
enum SIDSoundListeningReport {
    struct PitchExperiment: Encodable {
        var prototype: SIDPitchCurvePrototype
        var exampleScore: SIDFitScore?
        var reuseScore: SIDFitScore
        var reuseOccurrences: Int
        var rawPitchBytes: Int
    }

    struct Entry: Encodable {
        var number: Int
        var instrument: SIDInstrument
        var startFrame: Int
        var voice: Int
        var note: Int
        var heldCalls: Int
        var recorded: String
        var fitted: String?
        var score: SIDFitScore
        var performanceScore: SIDFitScore
        var pitchSlides: [SIDReperformance.PitchSlide]
        var legatoNotes: [SIDReperformance.LegatoNote]
        var performed: String?
        var pitchExperiment: PitchExperiment?
    }

    struct Manifest: Encodable {
        var formatVersion = 3
        var audioBitDepth = 16
        var title: String
        var sourceSHA256: String
        var generatedAt: String
        var subtune: Int
        var frameCount: Int
        var chipModel: SIDChipModel
        var sampleRate: Double
        var sounds: [Entry]
        var digiSounds: [DigiEntry] = []
    }

    static func write(imported: SIDTuneSoundImport, sourceSHA256: String, to directory: URL, studiesPitchCurves: Bool = false) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let result = imported.result
        var entries: [Entry] = []
        var cards: [String] = []
        var options: [String] = []
        let performances = studiesPitchCurves ? SIDTraceSegmenter.performances(in: imported.recording.capture) : []
        var firstPrototype: Int?
        var firstLongSweep: Int?
        for (index, sound) in result.sounds.enumerated() {
            fputs("Rendering sound \(index + 1)/\(result.sounds.count)\n", stderr)
            let rendered = try SIDSoundAuditionRenderer.render(sound: sound, settings: result.settings)
            let stem = String(format: "sound-%02d", index + 1)
            let recorded = stem + "-recorded.wav"
            let fitted = rendered.fitted == nil ? nil : stem + "-imported.wav"
            func audio(_ samples: [Float], name: String, label: String) throws -> String {
                let url = directory.appendingPathComponent(name)
                try WAVExporter.writeMonoPCM16WAV(samples: samples, sampleRate: SIDSoundAuditionRenderer.sampleRate, to: url)
                let data = try Data(contentsOf: url).base64EncodedString()
                return "<label>\(label)<audio controls preload=\"none\" src=\"data:audio/wav;base64,\(data)\"></audio></label>"
            }
            let recordingPlayer = try audio(rendered.recorded, name: recorded, label: "A · Originalaufnahme, isoliert")
            let importPlayer = try rendered.fitted.map { try audio($0, name: fitted!, label: "B · Aktueller Instrumentimport") }
                ?? "<p>Instrument konnte nicht kompiliert werden.</p>"
            var performancePlayer = ""
            var performed: String?
            var experiment: PitchExperiment?
            var prototypeFrames: [SIDRegisterFrame] = []
            if studiesPitchCurves, sound.examplePitchSlides.isEmpty, sound.exampleLegatoNotes.isEmpty,
               let prototype = SIDPitchCurvePrototype(sound: sound, tuningOffset: result.tuningOffset) {
                let rendering = try SIDSoundAuditionRenderer.render(sound: sound, settings: result.settings, pitchPrototype: prototype)
                if let samples = rendering.fitted {
                    performed = stem + "-pitch-prototype.wav"
                    performancePlayer = try audio(samples, name: performed!, label: "C · Pitch und Hüllkurvenwechsel, noch ohne C64-Export")
                    prototypeFrames = SIDSoundAudition(sound: sound, settings: result.settings, pitchPrototype: prototype).fitted
                        .map { Array($0.frames.dropFirst(SIDSoundAudition.leadCalls)) } ?? []
                    var reuseScore = SIDFitScore()
                    var reuseOccurrences = 0
                    for note in result.notes where note.instrument == index {
                        guard note.frame != sound.example.startFrame || note.voice != sound.example.voice,
                              let performance = performances.first(where: { $0.startFrame == note.frame && $0.voice == note.voice }),
                              let score = prototype.score(performance: performance, midiNote: note.midiNote,
                                                          settings: result.settings, tuningOffset: result.tuningOffset) else { continue }
                        reuseScore = reuseScore + score
                        reuseOccurrences += 1
                    }
                    experiment = PitchExperiment(
                        prototype: prototype,
                        exampleScore: prototype.score(performance: sound.example, midiNote: sound.exampleNote,
                                                      settings: result.settings, tuningOffset: result.tuningOffset),
                        reuseScore: reuseScore, reuseOccurrences: reuseOccurrences, rawPitchBytes: sound.example.frames.count * 2
                    )
                    if firstPrototype == nil { firstPrototype = index + 1 }
                    if firstLongSweep == nil, sound.example.heldFrames >= 64, sound.score.pitch.share < 0.5 {
                        firstLongSweep = index + 1
                    }
                }
            } else if (!sound.examplePitchSlides.isEmpty || !sound.exampleLegatoNotes.isEmpty) {
                let rendering = try SIDSoundAuditionRenderer.render(sound: sound, settings: result.settings, includesPerformanceSlides: true)
                if let samples = rendering.fitted {
                    performed = stem + "-performed.wav"
                    performancePlayer = try audio(samples, name: performed!, label: "C · Instrument mit rekonstruierter Spielbewegung")
                    prototypeFrames = SIDSoundAudition(sound: sound, settings: result.settings, includesPerformanceSlides: true).fitted
                        .map { Array($0.frames.dropFirst(SIDSoundAudition.leadCalls)) } ?? []
                }
            }
            let audition = SIDSoundAudition(sound: sound, settings: result.settings)
            let originalFrames = Array(audition.recorded.frames.dropFirst(SIDSoundAudition.leadCalls))
            let fittedFrames = audition.fitted.map { Array($0.frames.dropFirst(SIDSoundAudition.leadCalls)) } ?? []
            let voice = sound.example.voice
            let plots = plot(
                title: "Tonhöhe · SID-Frequenzregister", original: originalFrames.map { Double($0.voice(voice).frequency) },
                fitted: fittedFrames.map { Double($0.voice(voice).frequency) },
                prototype: prototypeFrames.map { Double($0.voice(voice).frequency) }
            ) + plot(
                title: "Pulsbreite · Registerwert", original: originalFrames.map { Double($0.voice(voice).pulseWidth) },
                fitted: fittedFrames.map { Double($0.voice(voice).pulseWidth) }
            )
            var limits = SIDSoundAudition.limits(of: sound).map { limit in
                switch limit {
                    case .partnerVoiceMissing: "Ring/Sync: Die benötigte Nachbarstimme fehlt bei dieser isolierten Hörprobe."
                    case .tablesStartOver: "Fortlaufende Tabellen starten hier von vorn; im Song kann ihre Phase anders sein."
                }
            }
            if sound.hasFreeFilter { limits.append("Der unabhängig laufende Songfilter ist nicht als Instrumentprogramm rekonstruiert.") }
            if let first = sound.example.frames.first?.voice,
               sound.example.frames.contains(where: {
                   $0.voice.attackDecay != first.attackDecay || $0.voice.sustainRelease != first.sustainRelease
               }) {
                limits.append(experiment == nil
                    ? "Die Aufnahme ändert ADSR-Register während des Sounds. Das feste Instrument rekonstruiert diese Wechsel nicht."
                    : "C rekonstruiert zusätzlich die gemessenen ADSR-Wechsel des Beispiels, einschließlich des Ausklangs. B behält die feste Instrumenthüllkurve. Diese Erweiterung ist ebenfalls experimentell und nicht exportierbar.")
            }
            if sound.hasTruncatedSequence {
                limits.append(sound.instrument.sequence.loopStart == nil
                    ? "Die Schrittsequenz passt nicht in das Instrument. Ihr Anfang wird abgespielt, danach bleibt der letzte Schritt stehen."
                    : "Das Arpeggio läuft in einer Schleife. Die Tonhöhenänderung ist angenähert.")
            }
            let scores: [(String, SIDFitScore.Part)] = [
                ("Stimme", sound.score.voice), ("Pitch", sound.score.pitch), ("Puls", sound.score.pulseWidth),
                ("Hüllkurve", sound.score.envelope), ("Control", sound.score.control), ("Filter", sound.score.filter),
            ]
            if (!sound.examplePitchSlides.isEmpty || !sound.exampleLegatoNotes.isEmpty) {
                limits.append("C enthält erkannte Performance-Slides und gegebenenfalls innere Legato-Noten; B ist das reine Instrument. Diese Spielbewegungen werden nicht in das Instrument gespeichert.")
                for change in sound.exampleLegatoNotes {
                    limits.append("Innere Note: MIDI \(change.midiNote) ab Call \(change.firstCall), ohne neuen Anschlag. Startnote: MIDI \(sound.exampleNote).")
                }
                if sound.examplePitchSlides.count > 8 {
                    limits.append("C enthält \(sound.examplePitchSlides.count) Slide-Abschnitte, einschließlich der wiederholten kleinen Bewegung nach dem Notenwechsel. Die ersten acht Abschnitte stehen hier; der vollständige Ablauf liegt im Manifest.")
                }
                for slide in sound.examplePitchSlides.prefix(8) {
                    limits.append("Slide ab Call \(slide.firstCall), Dauer \(slide.calls) Calls: \(slide.rate)/16 Halbton pro Schritt, alle \(slide.stride ?? 1) Calls.")
                }
                if let boundary = sound.exampleLegatoNotes.map(\.firstCall).max(),
                   boundary < min(sound.example.heldFrames, originalFrames.count, prototypeFrames.count) {
                    let tail = boundary..<min(sound.example.heldFrames, originalFrames.count, prototypeFrames.count)
                    let matches = tail.filter { call in
                        guard let wanted = SIDPitchMeasure.pitch(frequency: originalFrames[call].voice(voice).frequency),
                              let played = SIDPitchMeasure.pitch(frequency: prototypeFrames[call].voice(voice).frequency) else { return false }
                        return abs(played - (wanted - result.tuningOffset)) <= SIDFitScore.pitchTolerance
                    }.count
                    if matches < tail.count {
                        limits.append("Die Modulation der Haltephase ist noch nicht vollständig rekonstruiert: C trifft nach der inneren Note \(matches) von \(tail.count) Pitch-Calls. Der getrennte Glide und Notenwechsel lösen diesen verbleibenden Fit-Fehler noch nicht.")
                    } else {
                        limits.append("C trifft nach der inneren Note alle \(tail.count) Pitch-Calls der Haltephase dieses Beispiels, einschließlich der wiederholten kleinen Bewegung. Das ist eine Pitch-Messung, keine Aussage über Pulsbreite oder den gesamten Klang.")
                    }
                }
            }
            if let experiment {
                let curve = experiment.prototype.curve
                let own = experiment.exampleScore.map { String(format: "%.0f %%", $0.pitch.share * 100) } ?? "–"
                let reuse = experiment.reuseOccurrences == 0 ? "keine weiteren Vorkommen" : String(format: "%.0f %%", experiment.reuseScore.pitch.share * 100)
                limits.append("C trennt Pitch und Control-Schritte: \(curve.lanes.count) verschachtelte Phase(n), \(curve.lanes.reduce(0) { $0 + $1.segments.count }) Segmente. Vorgeschlagene Pitch-Nutzdaten: \(curve.proposedByteCount) statt \(experiment.rawPitchBytes) Bytes für rohe 16-Bit-Werte; Playercode und Laufzeitkosten sind noch nicht gemessen.")
                limits.append("Pitch-Treffer C: \(own) auf diesem Fit-Beispiel; \(reuse) auf \(experiment.reuseOccurrences) weiteren Vorkommen desselben importierten Sounds. Gemessen nur während gehaltener Calls. Andere Vorkommen wurden ohne erneutes Fitten mit derselben Kurve und ihrer jeweiligen Note gespielt.")
                limits.append("Experiment: Die Kurve ist am Beispiel gelernt; ihre Wiederverwendung ist noch keine verlässliche Instrumentrekonstruktion. C wird weder in Projekte noch in C64-Exporte übernommen. Die übrigen Instrumentparameter bleiben gefittet, Nachbarstimmen fehlen weiterhin.")
            }
            let meters = scores.map { label, part in
                let value = part.compared == 0 ? "–" : String(format: "%.0f %%", part.share * 100)
                return "<span>\(label) <strong>\(value)</strong></span>"
            }.joined()
            let notes = limits.map { "<li>\(escape($0))</li>" }.joined()
            let seconds = Double(sound.example.startFrame) * (Double(SIDTargetProfile.c64PAL.cyclesPerPlayerCall) / Double(SIDTargetProfile.c64PAL.clockHz))
            cards.append("""
            <article id="sound-\(index + 1)" data-number="\(index + 1)">
            <h2>\(index + 1) · \(escape(sound.instrument.name))</h2>
            <p class="muted">Stimme \(voice + 1) · MIDI \(sound.exampleNote) · Call \(sound.example.startFrame) (\(String(format: "%.2f", seconds)) s) · \(sound.occurrences) Vorkommen · Beispiel \(sound.example.frames.count) Calls</p>
            <div class="scores">\(meters)</div>
            <p class="muted">Messwerte über die Vorkommen im Song; keine Bewertung nur dieser isolierten Hörprobe.</p>
            <div class="players">\(recordingPlayer)\(importPlayer)\(performancePlayer)</div>
            <div class="buttons"><button data-side="0">A hören</button><button data-side="1">B hören</button>\(performancePlayer.isEmpty ? "" : "<button data-side=\"2\">C hören</button>")<button data-stop>Stop / Anfang</button><label><input type="checkbox" data-loop> Loop</label></div>
            <p class="muted">A/B/C wechselt an derselben Zeitposition. Keine individuelle Lautheitsnormalisierung.</p>
            \(plots)<ul class="limits">\(notes)</ul>
            </article>
            """)
            let suffix = experiment != nil ? " · Pitch-Entwurf" : (sound.examplePitchSlides.isEmpty ? "" : " · Spielbewegung")
            options.append("<option value=\"\(index + 1)\">\(index + 1) · \(escape(sound.instrument.name))\(suffix)</option>")
            entries.append(Entry(
                number: index + 1, instrument: sound.instrument, startFrame: sound.example.startFrame,
                voice: voice, note: sound.exampleNote, heldCalls: sound.example.heldFrames,
                recorded: recorded, fitted: fitted, score: sound.score,
                performanceScore: sound.performanceScore, pitchSlides: sound.examplePitchSlides, legatoNotes: sound.exampleLegatoNotes, performed: performed,
                pitchExperiment: experiment
            ))
        }
        let digiEntries = try digiCards(imported: imported, directory: directory, cards: &cards, options: &options)
        let stamp = ISO8601DateFormatter().string(from: Date())
        let manifest = Manifest(
            title: imported.title, sourceSHA256: sourceSHA256, generatedAt: stamp,
            subtune: imported.recording.song, frameCount: result.frameCount, chipModel: result.settings.chipModel,
            sampleRate: SIDSoundAuditionRenderer.sampleRate, sounds: entries, digiSounds: digiEntries
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
        let highlighted = digiEntries.first?.number ?? firstLongSweep ?? firstPrototype ?? ((result.sounds.firstIndex { !$0.examplePitchSlides.isEmpty }
            ?? result.sounds.firstIndex { $0.hasTruncatedSequence } ?? 0) + 1)
        // Sound selection is CSS-only, including embedded viewers that block scripts.
        let picks = options.enumerated().map { index, option in
            let number = index + 1
            let label = option.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            return "<label for=\"pick-\(number)\">\(label)</label>"
        }.joined()
        let radios = options.indices.map { index in
            let n = index + 1
            return "<input class=\"sound-radio\" type=\"radio\" name=\"sound\" id=\"pick-\(n)\"\(n == highlighted ? " checked" : "")>"
        }.joined()
        let selectionStyle = options.indices.map { index in
            let n = index + 1
            return "#pick-\(n):checked~.cards>#sound-\(n){display:block}#pick-\(n):checked~.intro label[for=\"pick-\(n)\"]{background:var(--primary,Highlight);color:var(--primary-foreground,HighlightText)}"
        }.joined()
        let page = """
        <!doctype html><html lang="de"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(imported.title)) · SID Hörvergleich</title>
        <style>
        :root{color-scheme:light dark;font-family:var(--font-sans,system-ui);color:var(--foreground,CanvasText);--a:#20a4a0;--b:#db8c20;--c:#a57ee9}
        *{box-sizing:border-box}body{margin:0}main{max-width:1000px;margin:auto}h1{font-size:1.6rem;margin-bottom:.5rem}h2{font-size:1.15rem}p,li{line-height:1.55}.muted{color:var(--muted-foreground,GrayText);font-size:.86rem}
        article,.intro{background:var(--card,light-dark(#f5f6f7,#20242b));border:1px solid var(--border,light-dark(#d5d9de,#3d4652));border-radius:var(--radius,12px);padding:16px;margin:16px 0}
        .players{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px}audio{display:block;width:100%;margin-top:8px}label,button,select{font:inherit;font-size:.9rem}button,select{padding:9px;border-radius:6px;border:1px solid var(--border,GrayText);background:var(--secondary,ButtonFace);color:var(--foreground,ButtonText)}select{max-width:100%}.buttons,.scores{display:flex;flex-wrap:wrap;gap:12px;align-items:center;margin:14px 0}.scores span{font-size:.8rem}.scores strong{display:block;font-size:1.15rem}.limits{font-size:.85rem;padding-left:20px}
        figure{margin:18px 0}figcaption{font-size:.8rem;margin-bottom:6px}svg{width:100%;height:130px;border:1px solid var(--border,GrayText);border-radius:6px}.a{stroke:var(--a)}.b{stroke:var(--b)}.c{stroke:var(--c)}.legend{font-size:.85rem}.legend .la{color:var(--a)}.legend .lb{color:var(--b)}.legend .lc{color:var(--c)}[hidden]{display:none!important}@media(max-width:550px){.players{grid-template-columns:1fr}}
        .sound-radio{position:absolute;width:1px;height:1px;opacity:0}
        .sound-list{display:flex;flex-wrap:wrap;gap:6px;max-height:210px;overflow:auto;padding:8px}.sound-list label{cursor:pointer;padding:8px;border:1px solid var(--border,GrayText);border-radius:6px}
        .cards>article{display:none}
        \(selectionStyle)
        </style><main><h1>\(escape(imported.title)) · SID Hörvergleich</h1>
        <p>\(escape(imported.recording.header.info.author)) · Subtune \(imported.recording.song) · \(result.sounds.count) SID + \(digiEntries.count) Digi-Sounds · \(result.settings.chipModel.rawValue)</p>
        \(radios)<div class="intro"><strong>Original → aktueller Import</strong>
        <p>Dieser Report hält den Importstand dieses Durchlaufs fest. Für Vorher/Nachher-Vergleiche bleibt jeder Durchlauf in einem eigenen Ordner erhalten. A rekonstruiert die isolierte Stimme aus der Aufnahme, B spielt das gefittete Instrument über unseren Kernel. Beide werden mit reSIDfp gerendert. Wo eine Spielbewegung getrennt erkannt wurde, spielt C das Instrument mit dieser Bewegung; B bleibt das reine Instrument.</p>
        \(studiesPitchCurves ? "<p><strong>Pitch-Experiment aktiv:</strong> Bei passenden abgeschnittenen Sounds spielt C eine kompakte Pitch-Kurve über denselben Kernel. Das ist eine Hörstudie ohne C64-Export; B bleibt der tatsächliche Importstand. Die Beispiel- und Wiederverwendungsmessungen stehen beim jeweiligen Sound.</p>" : "")
        <p class="muted">Beide starten aus Ruhe. Die Aufnahme enthält hier Zustände pro Call, keine originalen Schreibabstände innerhalb eines Calls. Vorherige Noten und Nachbarstimmen fehlen. Die Aufnahme behält die Originalstimmung; der Import ist auf 440 Hz bezogen. Eine bessere Gesamt-Re-Performance ist nicht automatisch ein besseres Einzelinstrument.</p>
        <strong>Sound auswählen</strong><div class="sound-list">\(picks)</div>
        <p class="legend"><b class="la">━━ A · Aufnahme</b> &nbsp; <b class="lb">┄┄ B · Instrument</b> &nbsp; <b class="lc">━━ C · Spielbewegung / Entwurf</b> · Kurven ohne Glättung; X = Calls ab Beispielbeginn, Y = Registerwert.</p></div>
        <div class="cards">\(cards.joined(separator: "\n"))</div>
        <p class="muted">Erzeugt \(stamp) · SHA-256 der SID-Datei: \(sourceSHA256). WAVs und Instrumentparameter liegen zusätzlich neben dieser eigenständig abspielbaren HTML-Datei.</p>
        </main><script>
        const audios=[...document.querySelectorAll('audio')];
        audios.forEach(a=>a.addEventListener('play',()=>audios.forEach(b=>{if(a!==b)b.pause()})));
        document.querySelectorAll('article').forEach(card=>{
          const pair=[...card.querySelectorAll('audio')];let position=0;
          pair.forEach(a=>{a.addEventListener('timeupdate',()=>{if(!a.paused)position=a.currentTime});a.addEventListener('seeked',()=>position=a.currentTime)});
          card.querySelectorAll('[data-side]').forEach(button=>button.onclick=async()=>{
            const target=pair[Number(button.dataset.side)];if(!target)return;
            const current=pair.find(a=>!a.paused);if(current)position=current.currentTime;
            pair.forEach(a=>a.pause());
            if(target.readyState===0){target.load();await new Promise((ok,fail)=>{target.addEventListener('loadedmetadata',ok,{once:true});target.addEventListener('error',fail,{once:true})})}
            target.currentTime=position<target.duration?position:0;
            try{await target.play()}catch(e){button.textContent='Wiedergabe fehlgeschlagen'}
          });
          card.querySelector('[data-stop]').onclick=()=>{pair.forEach(a=>{a.pause();a.currentTime=0});position=0};
          card.querySelector('[data-loop]').onchange=e=>pair.forEach(a=>a.loop=e.target.checked);
        });
        document.querySelectorAll('.sound-radio').forEach(r=>r.addEventListener('change',()=>audios.forEach(a=>a.pause())));
        </script></html>
        """
        try page.write(to: directory.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    }

    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func plot(title: String, original: [Double], fitted: [Double], prototype: [Double] = []) -> String {
        let all = original + fitted + prototype
        let low = all.min() ?? 0
        let high = max(low + 1, all.max() ?? 1)
        let count = max(2, max(original.count, max(fitted.count, prototype.count)))
        func line(_ values: [Double], css: String) -> String {
            let points = values.enumerated().map { index, value in
                String(format: "%.2f,%.2f", 12 + Double(index) * 616 / Double(count - 1), 116 - (value - low) * 104 / (high - low))
            }.joined(separator: " ")
            return "<polyline class=\"\(css)\" points=\"\(points)\" fill=\"none\" stroke-width=\"1.5\" \(css == "b" ? "stroke-dasharray=\"5 3\"" : "")/>"
        }
        return "<figure><figcaption>\(title) · Y \(Int(low))…\(Int(high)) · X 0…\(count - 1)</figcaption><svg viewBox=\"0 0 640 128\" role=\"img\" aria-label=\"\(title), Aufnahme und Import\">\(line(original, css: "a"))\(line(fitted, css: "b"))\(line(prototype, css: "c"))</svg></figure>"
    }
}
