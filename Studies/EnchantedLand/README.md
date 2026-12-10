# Enchanted Land: Hippel transfer study

Converts Jochen Hippel's *Enchanted Land* title music (COSO module
`enchanted land (1).hipc`, sub-song 1) into a native Cornucopia song. It also
writes a remix that adds Cornucopia-native modulation on top. The goal is to
measure how close Cornucopia's chip instruments come to Hippel's player, and
where they fall short.

The generated `.paulinche` files and `Renders/` contain Hippel's composition
and samples. They are git-ignored on purpose. Only the converter belongs in
this public repository.

## Build and run

```bash
swiftc -O -parse-as-library -module-name EnchantedLandStudy \
    Sources/PaulincheCore/*.swift Studies/EnchantedLand/*.swift \
    -o .build/studies/enchanted-land
.build/studies/enchanted-land \
    "$HOME/Documents/late/retroplayer/retrotunes/Hippel/Jochen Hippel/Amiga/enchanted land (1).hipc"
```

The converter writes `Enchanted Land - Hippel Transfer.paulinche` and
`Enchanted Land - Cornucopia Remix.paulinche` here and prints the mapping
report. Its output is deterministic.

## How the transfer works

| Hippel (default COSO player) | Cornucopia |
| --- | --- |
| Track reader: positions, per-voice row speeds, note and instrument transposes | One pass replayed on the row grid; 99 positions become 72 distinct 32-row patterns, speed 4, tempo 125 |
| Program = volume sequence + frequency sequence | One instrument per used pair; fixed-pitch attacks get one variant per trigger note (Boom Drum x7) |
| E2 sample hit, then E5 slide | PCM attack (`WavetableAttack`, no crossfade) handing over to the bank |
| E5/E6 slide: looped window moving through a long sample | Window bank (`WavetableWindowBank`): one frame per visited tick, up to 256, frame size = window length, plus a hold-end timbre sweep |
| Frequency transposes and volume table, each with its own speed and loop | One step sequence (pitch and volume lanes on a shared clock), fitted exactly where 32 steps allow |
| Period-proportional triangle vibrato with delay | Triangle vibrato, rate `50 * speed / (2 * depth)` Hz |
| Legato note (bit 7) | `L00` tie: no retrigger, the pitch lands on tick 0 |
| Proportional portamento | `1xx`/`2xx` at the note's period |
| Position fade (`Fx` command) | Volume column on notes and on held voices at position starts |
| Silent program (V11) | `EC0` note cut |

The window pitch follows from Paula: a window of `W` bytes at Hippel note `n`
becomes Cornucopia note `n + 24 + 12 * log2(64 / W)`, minus 17.6 cents
(`fineTuneCents -18`). That is the offset between the Paula clock and equal
temperament. PCM uses the MOD importer's C-4 = 16 574 Hz root.

`HippelVoiceSimulator` replays the default COSO player's `ParseEffects`/`RunEffects`
tick by tick. That includes the one silent tick NostalgicPlayer produces when
E5 mutes the channel. The port follows retroplayer's NostalgicPlayer-parity
bridge (MIT, NostalgicPlayer). Other player variants (identified by a checksum)
and the frequency commands E4/E7/E9 are rejected rather than guessed.

## Transferred instruments

| Instrument | Hippel program | Representation |
| --- | --- | --- |
| Boom Drum (7 variants) | V00/F00 | 2-tick fixed-pitch PCM attack, 34x256 B window bank, 1 frame / tick |
| Snare, Snare Ghost | V01/F01, V12/F01 | PCM, fixed G#3 |
| Low Boom | V03/F03 | 16x256 B window bank, 1 frame / tick |
| Glass Line (+ Soft, Swell, Swell Slow) | V02/V06/V13/V14 with F02 | 253x16 B window bank over 29 slide positions, 1 frame / tick |
| Rising Pad | V05/F05 | 154x64 B window bank, all 153 slide positions |
| Chiff Lead | V07/F07 | 1-tick noise attack (exact at G-3 only), 7x64 B window bank |
| Arp 7-12-15 / 7-12-14 / 7-12-16 | V08 with F08/F09/F11 | 8x32 B window bank, 8-step arpeggio sequence, exact |
| Swell Lead | V09/F10 | 250x64 B window bank, forward then backward slide; the macro holds entries for 2 ticks beyond its 160-tick one-shot |
| Echo Lead | V10/F13 | 155x32 B window bank, all 154 positions; 38-step volume sequence approximated as 32 x 10 ticks (mean error 1.1/63) |

## Validation (2026-11-20)

The reference is retroplayer's NostalgicPlayer renderer
(`tools/HippelReferenceRenderer`, .NET 11 with `DOTNET_ROLL_FORWARD=Major`).
The transfer was rendered with `paulinche render-project-stereo`, at
full stereo separation and matched level. Full length, 253.4 s, 20 ms frames:

| Comparison | Third-octave spectral distance | Chroma correlation (median / 10th percentile) |
| --- | ---: | ---: |
| Transfer vs. original | **1.32 dB** | **0.991 / 0.931** |
| First transfer (32-frame banks, `Gxx` legato) vs. original | 1.55 dB | 0.988 / 0.918 |
| Original vs. itself shifted by one tick (20 ms) | 1.97 dB | 0.982 |
| Original vs. itself shifted by one row | 4.82 dB | 0.858 |

The transfer deviates from the original less than the original deviates from
itself after a single-tick shift. The window banks and `L00` ties brought it
closer still. The RMS envelope correlates at 0.993. Cornucopia renders 6.1 dB
quieter than NostalgicPlayer throughout; that is a mixer gain convention, not
a conversion error.

Target Lab reports both projects as OCS-feasible (status WARNING only for
Paula rates above 22 kHz, which the original uses too): 7.6 of 20 raster
lines, 146 KB (transfer) and 257 KB (remix) of chip RAM. Overlapping slide
windows ship as one shared source span; the glass line's 253 frames, for
example, take 2 KB instead of 4 KB.

FS-UAE (A500 PAL, Kickstart 1.3) compares two 1024-tick excerpts of the
transfer tick by tick against the Swift OCS reference (`make ocs-parity`):

- Positions 3 to 10: glass line, swells and rising pad, with 504 `L00` ties
  and window banks up to 154 frames. Every tick matches; at most 22 raster
  lines (target 20, hard ceiling 30).
- Positions 31 to 38: drums, leads and arpeggios, 354 triggers. Every tick
  matches once the sixteen `1xx` rows are removed (at most 21 raster lines).
  With them, the known one-unit period-slide rounding difference between the
  reference and the player appears (also seen in `bo_traps.mod`); ties and
  window banks are not involved.

An excerpt seeds the instrument on each channel's first note, so it starts
like the full song at that position.

The CLI caps renders at 180 s. The listening files in `Renders/` therefore
join two renders. The second starts two positions early, and that lead-in is
trimmed, so held voices cross the join intact. A constant +6 dB gain matches
the original's level; there is no other processing.

## Remix

Notes, timing and the Hippel sample material are unchanged. Every addition is
an ordinary instrument, song-bank or pattern setting:

- **Acid arps:** the Hippel window feeds a 32-frame resonant low-pass bank
  (cutoff 0.7 to 16 harmonics, Q 3.2, DFT-baked, so every frame stays
  periodic). Song Bank Motion opens and closes it in eight-position waves and
  closes it during the fade-out.
- **Glass line family:** song-wide bank drift through its slide frames.
  It sweeps once through the intro, then follows a twelve-position wave
  instead of restarting at every position.
- **Drums:** pitch punch of +7 st over 70 ms (Boom Drum) and +12 st over
  50 ms (Low Boom). The snares get +/-30 cent and 12 % per-hit variance.
- **Chiff lead:** third-harmonic ring modulation (55 %) baked into its slide
  frames, plus a 30 ms pitch blip.
- **Long leads:** delayed 0.35 st vibrato fading in over 0.6 s, plus a 0.6 Hz
  frame-scan shimmer across a sixth of the slide bank.
- **Rising pad** stays as transferred: a rhythmic `H` gate on this sustained
  bass made every sixteenth sound re-attacked, so it was removed.

The per-channel stems change by a median 4.7 to 7.5 dB spectrally.

## Gaps this study exposed

Cornucopia matches Hippel's sound and offers far more modulation. These are
the places where Hippel's sequencing was more expressive and the transfer had
to approximate, in suggested priority. Gaps 3 to 6 remain open:

1. **Sample-window banks.** *Done 2026-11-20.* A Hippel slide walks a window
   through a sample of any length (153 positions here). Window banks now hold
   up to 256 frames as offsets into one source, and OCS export shares
   overlapping windows instead of copying them.
2. **True legato.** *Done 2026-11-20.* Tone portamento acts from tick 1, so
   each of the 3 543 legato notes landed 20 ms late. The native `L00` tie
   changes pitch on tick 0 without retriggering, on the host and in the OCS
   player.
3. **Independent sequence lanes.** Pitch and volume share one clock, one loop
   and 32 steps; Hippel runs them independently (Echo Lead was approximated).
   The macro compiler already combines independent loops through their LCM.
4. **Waveform steps.** Hippel can switch sample or window per sequence step.
   Cornucopia allows only one PCM attack before the bank. A frame-index lane
   would cover this.
5. **Fixed-pitch attacks and steps.** Absolute Hippel notes keep a drum hit at
   one pitch while the body follows the note. Cornucopia needed seven Boom
   Drum variants for this, and Chiff Lead is exact at one note only.
6. **Arrangement transposes.** Hippel transposes tracks per position.
   Cornucopia has to duplicate patterns (99 positions became 72 patterns).
   This affects the workflow, not the sound.

## Files

- `HippelCOSOModule.swift`: COSO parser.
- `HippelSequencer.swift`: track reader and song timeline.
- `HippelVoiceSimulator.swift`: tick-accurate program trace.
- `StepSequenceFitter.swift`: lane packing into step sequences, deterministic IDs.
- `HippelInstrumentTransfer.swift`: trace to wavetable, attack or sample instrument.
- `HippelSongTransfer.swift`: patterns, legato, fades, portamento.
- `EnchantedLandVoicing.swift`: instrument names and colours.
- `EnchantedLandRemix.swift`: the modulation layer.
- `EnchantedLandStudy.swift`: command-line entry point.
