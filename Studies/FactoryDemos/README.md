# Factory demos: Glass Tide and Tied Lines

Two bundled demo projects (File > Open Demo Project) that show the native
`L00` tie and sample-window-bank features. Both are original four-channel
compositions. All sound is computed in `DemoKit.swift`; there are no
recordings or third-party samples.

| Project | Length | Shows |
| --- | --- | --- |
| **Glass Tide** | 384 rows at speed 5, 38.4 s | Every voice is a sample-window bank: a 150-frame pad and an 80-frame opening-saw bass, each with one window per tick. A 100-frame arpeggio walks a 48-sample window in 4-sample steps through one cycle on the pattern clock, shipped as one shared span on OCS. The drums are scanned grains and noise. |
| **Tied Lines** | 448 rows at speed 4, 35.8 s | A rolling sixteenth line, first retriggered on every row, then tied with `L00`: its 160-frame scan and delayed vibrato run through the phrase. A lead mixes ties with `Gxx` glides, and the arpeggio ties across chord changes without restarting its sequence. |

Regenerate both projects into the app bundle:

```bash
swiftc -O -parse-as-library -module-name FactoryDemos \
    Sources/PaulincheCore/*.swift Studies/FactoryDemos/*.swift \
    -o .build/studies/compose-factory-demos
.build/studies/compose-factory-demos
```

The output is deterministic; `BundledDemoProjectTests` checks the features
each demo relies on.
