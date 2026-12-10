# SID demos: Pulse Runner, Glide Path, Ring Station and Digi Break

Four bundled demo projects for the C64 target (File > Open Demo Project).
Each is an original composition. The first three use the three chip voices
alone; Digi Break adds the sample voice. All sound is the SID instruments
and the computed samples defined in the generators, so the projects ship no
recordings and no third-party material.

| Project | Chip | Length | Shows |
| --- | --- | --- | --- |
| **Pulse Runner** | 6581 | 384 rows at speed 6, 46.0 s | The instrument model without a single pattern effect: a pulse lead with a width sweep and delayed vibrato, a sawtooth bass that claims the filter and sweeps it shut on every note, and a third voice that is drum kit (absolute-pitch step sequences) and chord player (looping step sequences) in turn. |
| **Glide Path** | 8580 | 384 rows at groove 7+5, 46.0 s | The effect column: one theme played plain, then glided (`3xx`) with vibrato (`4xy`), then tied (`L00`), cut (`ECx`) and delayed (`EDx`), then bent with slow portamento and slides (`2xx`). The chords change from spelled-out notes to `0xy` arpeggios, and the bass scoops and dives. |
| **Ring Station** | 6581 | 320 rows at speed 5, 32.3 s | Oscillator modulation and song flow: bells whose triangle is ring modulated by the bass voice, a sawtooth hard synced to the tune while slides sweep its own pitch through a band-pass filter, an order that repeats, a ritardando with `Fxx`, and a `Bxx` jump that loops the song past its intro. |
| **Digi Break** | 6581 | 384 rows at speed 6, 46.0 s | The sample voice: a kick, a snare and a hat clocked through the volume register at 8 kHz, retuned by their notes, next to a filtered bass, a sawtooth lead and chord stabs on the chip. In the fourth pattern the drums move to a chip voice and the sample voice holds a looped choir tone, cut short with `ECx` and stopped with a note off. |

Regenerate the projects into the app bundle:

```bash
swiftc -O -parse-as-library -module-name SIDDemos \
    Sources/PaulincheCore/*.swift Studies/FactoryDemos/DemoKit.swift Studies/SIDDemos/*.swift \
    -o .build/studies/compose-sid-demos
.build/studies/compose-sid-demos
```

The generator refuses to write a song that the SID compiler reports any issue
for. The output is deterministic; `BundledDemoProjectTests` checks the
features each demo relies on.

To check a demo against the 6510 player, export it and compare the register
writes of the whole song in VICE:

```bash
swift run paulinche export-sid-test "Sources/PaulincheIO/Resources/Glide Path.paulinche" --output /tmp/glide-path.sid-test
make -C /tmp/glide-path.sid-test parity
```

Measured on 2026-12-10 (VICE 3.10, cycle target 2,200, limit 3,000 per call):

| Project | Calls | Writes | Worst call | Mean | Calls over the target |
| --- | --- | --- | --- | --- | --- |
| Pulse Runner | 2,336 | 59,885 | 2,271 | 1,111 | 108 |
| Glide Path | 2,336 | 59,816 | 2,668 | 1,372 | 168 |
| Ring Station | 1,652 | 42,353 | 2,416 | 966 | 2 |
| Digi Break | 2,336 | 57,891 | 2,450 | 1,091 | 54 |

All four match the host kernel write for write. Glide Path is the expensive
one by design: it bends all three voices while it triggers notes with hard
restart.

For Digi Break the columns count the player's own work. On top of it the
sample voice wrote 212,169 values for 180 samples, none of them late, and
its interrupts stretched the longest call to 4,358 cycles and the longest
hard-restart gap from 300 to 567 cycles.

The numbers are those of the player with pulse and filter tables. The mean
fell by 17 to 50 cycles; the worst call rose, because a trigger now loads a
table place for the pulse width, and resonance, mode and a table place for
the filter. Pulse Runner, whose worst
call triggers three voices and claims the filter, went from 2,195 to 2,271
cycles and is over the target on 108 calls.
