# SID Target Implementation Plan

**Date:** 2026-12-09, revised 2026-12-11  
**Status:** Implementation contract. Phases 0 to 7 are done; the license is decided (GPL from version 2.0 on). Phase 8 is in progress: the export plays in VICE from the app, the contract v1 effects are in, four demo songs are bundled, the C64 target check estimates call cost and memory, the sample voice plays on host and target, a factory library of 50 chip instruments is in and patterns are stored packed. Phase 8 is complete but for the listening checks only the owner can make. Phase 9 is done: a song exports as a `.sid` file. Phase 10 has its first version: the sounds of a `.sid` file import as instruments, measured against the recording, and the first model growth the measurements asked for is in (a fine tune per instrument). The import ends in the SID Sound Lab, which lists the sounds with their scores and plays recording and instrument side by side. The further growth is open. See the dated "Phase N outcomes" sections.  
**Audience:** A fresh implementation context. Read this file together with `AGENTS.md` before editing.

## Mission

Extend CornucopiaSoundSystem with a first-class Commodore 64 SID target while preserving the finished four-channel OCS product exactly as it is.

The goal is not a loosely SID-flavoured software synth. The goal is a tracker target whose macOS playback executes the same deterministic player contract that can be exported to a real C64/6510 music routine. In the same way that OCS songs compile to a real 68000 player and are verified on an emulated Amiga, SID songs must compile to real C64 target routines and be verified in an emulator.

## Binding product decisions

These are decisions already made with the product owner. Do not reopen them unless a hard technical contradiction is discovered.

1. **Target per song, not mixed songs.** A project is either an Amiga OCS project or a C64 SID project. A SID project holds `.sid` instruments for its three chip voices and `.sample` instruments for its sample voice; `.wavetable` instruments and Paula semantics do not exist in it.
2. **SID export is a core requirement.** It is not a later bonus. Architecture, timing, persistence and feature gating must be export-aware from the first milestone.
3. **Fixed voice mapping, four channels (owner decision 2026-12-10).** SID songs have exactly four tracker channels from the first milestone. Channel 0 drives SID voice 1, channel 1 voice 2, channel 2 voice 3. Channel 3 is the **sample voice**, a 4-bit digi played through the shared `$D418` volume register. No dynamic voice stealing. The sample voice has low implementation priority: the song model, the compiled program and the kernel carry it from the start, its audible driver lands late (Phase 8). See "Sample voice".
4. **PAL first.** Implement the PAL C64 target first. NTSC is a later target profile, not an afterthought in the data model.
5. **One player call per frame in v1.** True multispeed means multiple evenly spaced player calls per frame and is explicitly out of scope for the first persistent format. Instrument sequence speed may still be expressed as a number of player calls per step.
6. **A SID instrument is a small program, not static settings.** It must model waveform/pitch/gate sequencing, pulse-width motion, vibrato/glide and filter interaction. A plain waveform+ADSR preset model would repeat the failed `sidmachine` assumption.
7. **One host playback kernel.** There must not be one host reference interpreter plus a second host realtime interpreter that merely tries to match it. The compiled-program kernel is the semantic source of truth; the realtime renderer only executes its register-write output through reSIDfp.
8. **Ordered writes, not just end-of-tick state, are the parity contract.** SID behavior depends on the order of control, ADSR and test-bit writes within a player call.
9. **No HVSC extraction dependency.** HVSC mining is a later optional Trace Lab. The tracker and factory instruments must be useful before any HVSC pipeline exists.
10. **Licensing direction accepted.** The owner is willing to publish future combined versions under GPL because reSIDfp/libresidfp is GPL. Existing MIT releases remain MIT. Do not copy GPL code into the tree until license/notice handling has been done in the same or a preceding commit.
11. **OCS is feature-complete.** Per `AGENTS.md`, do not destabilize, redesign or “improve” the OCS player while adding SID. Changes to shared code must be behavior-preserving and covered by golden tests.

## Verified external facts

These were checked while writing this revised plan:

- PAL C64: 985,248 Hz CPU clock, 312 raster lines × 63 cycles = **19,656 cycles/frame**, frame rate ≈ **50.125 Hz**.
- NTSC C64 reference for later: 1,022,727 Hz, 263 lines × 65 cycles = **17,095 cycles/frame**, frame rate ≈ **59.826 Hz**.
- Current standalone upstream is `libsidplayfp/libresidfp`, GPL-2.0-or-later. Tag `v1.3.0` is commit `5393471a02a505ff43aa710148b2d35289b72c31` dated 2026-11-13. Prefer that tag over copying a reSIDfp snapshot out of another project.
- `residfp` exposes direct register writes plus cycle-based clocking (`write`, `clock`, `setChipModel`, `setSamplingParameters`). It does not expose per-voice mute or per-voice level metering.
- Homebrew has `tass64` 1.60.3243 (alias `64tass`) and `vice` 3.10. `xa` is already installed locally, but `tass64` is the preferred new assembler unless the Phase-0 spike finds a blocking problem.
- VICE `x64sc` supports `-limitcycles`, `-console`, `-warp`, `-autostart`, and a `dump` sound device (`-sounddev dump -soundarg <path>`) that writes SID register writes as elapsed-cycle/register/value lines. Use this as the primary register-write trace source.
- `outSIDer` commit `406a24c7a0cdab995a7b6374b27f93d7b7e0a2dc` is GPL-3.0-or-later. It is useful as behavioral prior art, but do not copy its implementation wholesale. In particular, it uses nominal 50/60 Hz timing (`clock / 50`) rather than exact C64 frame cycles; this plan deliberately uses exact frame cycles.
- On a real SID there is **no per-voice volume register**. There is only per-voice envelope sustain and the shared `$D418` master-volume nibble.

## Current architectural facts

- `PaulincheSong` is largely target-neutral: channel count, tempo/speed, groove, order entries with repeats, patterns and instrument references (`Sources/PaulincheCore/Song.swift`).
- `SongPlaybackMode` currently means Paulinche-native vs MOD-compatible interpretation. **Do not abuse it as the sound-target selector.**
- `Instrument` is a closed enum with only `.sample` and `.wavetable` (`Sources/PaulincheCore/Instrument.swift`). `.wavetable` is pattern-matched roughly 95 times across the codebase, including app model, realtime/offline renderers, OCS exporters, Target Lab and hardware projection. Adding `.sid` is therefore a cross-cutting migration, not a local model change.
- `RealtimePlaybackEngine` is a reusable always-hot AVAudioEngine host, but it directly instantiates, stores and copies `RealtimeSongRenderer` (`Sources/PaulincheEngine/RealtimePlaybackEngine.swift`).
- `RealtimeSongRenderer` combines arrangement walking, row timing, MOD effects and Paula/sample/wavetable voice rendering. It is not a generic tracker backend.
- `RealtimePlaybackEngine` currently pulls `renderStereoOne()` per output frame and expects additional renderer surface such as metronome state, metering, live `updateSong`, stereo separation and wavetable-headroom setters.
- `updateSong` is applied inside the audio render cycle after pending state is swapped. SID compilation must never happen there.
- OCS export quality comes from three pieces that SID should copy conceptually, not textually:
  - a deterministic reference (`Sources/PaulincheCore/OCSPlaybackReference.swift`),
  - Target Lab compilation/validation (`Sources/PaulincheCore/TargetLab.swift`),
  - generated assembly plus bounded trace and parity comparison (`Sources/PaulincheIO/OCSTestProjectExporter.swift`).
- `make test` is plain `swift test`; `AGENTS.md` limits unfiltered full-suite runs to once per local calendar day behind `.build/.paulinche-full-test-$(date +%F)`.

## Target timing and song clock

### Hardware timing

For PAL SID songs:

- one player call happens once per C64 frame;
- one player-call tick is exactly **19,656 cycles** in chip-clock domain;
- nominal host rendering must derive from 985,248 Hz, not from a rounded 50 Hz constant.

For NTSC later, use 1,022,727 Hz and 17,095 cycles/frame. Do not expose NTSC in the first UI milestone.

### Host timing consequences

SID songs do not use the ProTracker `tempo` clock in v1:

- `speed` means player calls per row;
- groove remains valid because it varies the number of player calls per row;
- `Fxx` with values `< $20` may change speed once effect support exists;
- `Fxx >= $20` is unsupported and must be a Target Lab error;
- the song's `tempo` field is ignored for SID playback timing.

Add target-aware timing helpers rather than changing existing OCS behavior. Consumers that must be audited include count-in/metronome time, arrangement/timeline position, row preview, BPM display, song settings, playback elapsed time and waveform-lane caches.

## Core contract

### Sound target and SID settings

Add a persisted target discriminator to `PaulincheSong`, for example:

```swift
public enum SoundTarget: String, Codable, CaseIterable, Sendable {
    case amigaOCS
    case commodoreSID
}
```

Rules:

- Existing projects decode as `.amigaOCS` when the key is absent.
- SID projects have exactly four channels: three chip voices and the sample voice.
- Target conversion is not a silent toggle. In v1 it is sufficient to require creating a new project of the desired target.
- Command-level operations (create, import, paste, drop, duplicate, library insertion) must enforce instrument/target compatibility. Target Lab validation alone is too late.

Add song-global SID settings rather than spreading machine-global properties across instruments:

```swift
public struct SIDSongSettings: Codable, Equatable, Sendable {
    public var chipModel: SIDChipModel          // mos6581 or csg8580, one chip for the whole song
    public var masterVolume: Int                // 0...15, written to shared $D418
    public var hardRestart: SIDHardRestartMode  // initially off or short300
}
```

`chipModel` must not be per instrument: one physical chip cannot be 6581 on one voice and 8580 on another. It is a composition/emulation choice for the whole song. Export profiles may additionally record which chip model the parity run used.

### SID instrument model

Add `.sid(SIDInstrument)` to `Instrument` only when the model below exists. Keep it `Codable`, `Equatable`, `Sendable`, bounded and explicit. Suggested shape:

```swift
public struct SIDInstrument: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var color: InstrumentColor?
    public var adsr: SIDADSR
    public var baseWaveform: SIDWaveformMask
    public var filterRouted: Bool
    public var pulseWidth: Int                  // 0...4095
    public var pulseTable: SIDPulseTable?
    public var vibrato: SIDVibrato?
    public var glide: SIDGlide?
    public var sequence: SIDStepSequence
    public var filterProgram: SIDFilterProgram?
    public var provenance: SIDInstrumentProvenance?
}
```

Do not include `outputLevel` or per-instrument chip model. They are not exportable hardware concepts.

`SIDStepSequence` is not the existing `InstrumentStepSequence`. The existing type is a useful UI/model reference but only has pitch and volume lanes. SID steps need at least:

- waveform bits,
- gate,
- ring,
- sync,
- relative semitone or absolute-note semantics,
- loop/end behavior,
- player calls per step.

Keep table lengths bounded and validate them during compilation. Version the format conservatively; do not persist speculative multispeed fields that v1 cannot execute.

### Compiled program

Before realtime UI integration, define an immutable compiled representation in `PaulincheCore`:

- target profile constants,
- integer pitch/frequency tables or interpolation data,
- compiled instrument tables,
- compiled pattern/order stream,
- numeric effect opcodes,
- bounded loop/flow data,
- source-position metadata for telemetry and diagnostics,
- memory/event statistics.

This representation must be close to what the 6510 player consumes. Assembly generation must not reverse-engineer high-level UI objects.

### One allocation-free player kernel

Implement a single host-side kernel, conceptually:

```swift
struct SIDPlayerKernel {
    mutating func advancePlayerCall(into output: inout SIDPlayerCallBuffer)
}
```

Rules:

- It consumes the compiled program, not the high-level mutable song.
- It has fixed per-voice state and performs no steady-state allocation.
- The output buffer is preallocated and bounded.
- It emits ordered write events plus transport metadata.
- The trace reference is a thin wrapper around this kernel.
- The offline and realtime audio renderers use this same kernel.
- `SIDVoiceDriver`/reSIDfp glue holds no sequencing, waveform-program or effect logic.

The 6510 player is necessarily a separate implementation, but it is generated/written against exactly this contract and validated write-for-write. There must not be a third, independently invented host sequencer.

### Ordered write events

A player call emits an ordered list roughly shaped as:

```swift
public struct SIDRegisterWrite {
    public var substep: UInt8          // ordering within the call
    public var delayCyclesBefore: UInt16 // nonzero only for contract-defined scheduled operations
    public var register: UInt8          // 0x00...0x18
    public var value: UInt8
}
```

Interpretation:

- Writes with zero delay are an atomic ordered batch for parity purposes; ordinary 6510 instruction spacing of a few cycles is not modeled initially.
- A nonzero delay is part of the contract and must be reproduced by host and target. The initial use is hard restart.
- The exact canonical ordering is part of the player ABI. A simple initial order is voice 0, voice 1, voice 2, then shared filter/master writes.
- In the first trace build, prefer canonical writes every player call so every frame is visible in VICE's dump. Redundancy elimination is a later optimization and requires a new parity fixture.

This is tick/write-order parity, not claim of full instruction-cycle-identical audio. That is consistent with the OCS parity culture and keeps the first contract implementable.

### Hard restart

Hard restart is a song-global driver behavior, not per instrument, matching common C64 driver practice and outSIDer's global model.

Initial modes:

```swift
public enum SIDHardRestartMode: String, Codable, Sendable {
    case off
    case short300
}
```

`short300` means:

1. At the player call containing the note trigger, write reset ADSR and the test-bit/reset control state for newly triggered voices in fixed voice order.
2. Wait exactly 300 chip cycles after the contract-defined end of that reset group.
3. Write frequency, pulse width, final ADSR and gate-on control state for those voices in fixed voice order.

Because tracker triggers only occur on player-call boundaries, simultaneous voices share the same 300-cycle restart window; this does not multiply by three. No next-row or next-pattern lookahead is required. Tick-count or next-note pre-roll hard restart is explicitly deferred and must not be silently introduced.

The early minimal 6510 player must prove this exact behavior before the feature is enabled in Target Lab.

### Pitch arithmetic

Pitch must be integer-only in the shared contract:

- Keep intermediate pitch in a fixed integer domain (for example cents or fixed-point semitones).
- Apply pitch components in one documented order. Initial order: base note → instrument transpose if any → sequence offset/absolute sequence note → arpeggio → slide/glide → vibrato.
- Convert to the 16-bit SID frequency register only at the end.
- Use identical generated lookup/interpolation data in host and 6510 player; no floating point on the target.
- PAL 985,248 Hz overflows the frequency register above MIDI note 106 (`MIDI 107` already needs more than 65,535). Target Lab must reject out-of-range notes after transposition/sequence/effect composition.

Do not copy ProTracker period semantics blindly. SID frequency registers are linear in frequency, so slide/glide semantics need an explicit fixed-point definition before implementation.

## Sample voice

Channel 3 of a SID song plays sample instruments. It was specified before the first phase so that none had to be reopened, and implemented in Phase 8; "Phase 8 outcomes" holds the measured numbers and where the driver differs from this section's first draft.

### Technique

- Playback is the classic volume-register digi: an NMI from CIA 2 timer A writes one 4-bit sample value into the low nibble of `$D418` per timer underflow.
- The player keeps a shadow of the `$D418` high nibble (filter mode, voice 3 off). The NMI handler writes `sample nibble | shadow`. While a sample plays, the frame player updates the shadow and does not write `$D418` itself; a filter-mode change reaches the chip with the next sample, at most one sample period later. The kernel emits its `$D418` write in every call all the same: withholding it while a sample plays is the business of the two frame players (6510 and host runtime), so the kernel stays free of stream state.
- While no sample plays, the timer is stopped and `$D418` carries `masterVolume` as in a three-voice song. A sample ends by restoring `masterVolume` one period after its last value.
- Pitch is a CIA timer latch per note, taken from a generated table (`SIDSampleVoice.periods`), identical on host and target: 123 cycles (8,010 Hz) at the sample's root note, divided by `2^(semitones / 12)`, from 36 semitones below the root to 2 above. There is no interpolation and no period slide.
- Sample data is stored 4-bit, two values per byte. Target Lab accounts for it in the memory budget. One-shot and forward loop are supported. Tuning, output level and default volume are folded into the packed data; volume envelope and variance have no counterpart and are left out with a warning (owner of the decision: Phase 8, because a sample imported from an OCS song should still play).

### Consequences that are hardware facts, not bugs

- `$D418` scales the whole chip mix. While a sample plays, the three chip voices are amplitude-modulated by the sample values. This is how volume-register digis sound on a C64, and reSIDfp reproduces it, so host playback tells the truth.
- A 6581 reproduces volume-register digis at a usable level. A stock 8580 plays them very quietly. Target Lab warns when a song with `chipModel = csg8580` uses the sample voice. Boost tricks that sacrifice a chip voice are not part of v1.
- The NMI steals CPU time from the frame player: 51 or 55 cycles per value with the vector in RAM (the first draft said 30 to 45), so about 43 % of the CPU at 8 kHz and 48 % at the top rate. The target check reports the share and the longest stretched call.
- The 300-cycle hard-restart gap is exact only while no sample plays. With an active sample the NMI stretches it by its own handler time for every sample that falls into the gap. The contract states this as a bounded tolerance rather than modelling NMI phase in the kernel.

### Contract shape

- The kernel does not emit sample values as register writes. A player call carries at most one `SIDSampleCommand` in its transport metadata: start (sample index, note; the timer latch follows from the note through the generated table) or stop. The sample stream itself is a deterministic function of that command: one value every `latch + 1` cycles from the trigger point.
- Parity compares two things separately: the ordered player writes with all sample-stream `$D418` writes removed, and the sample stream as a sequence of values plus its period.
- Supported on channel 3 in v1: note trigger, instrument selection, note off and `ECx` note cut. Every other effect on channel 3 is a hard error.
- A cell on channels 0 to 2 that references a sample instrument, and a cell on channel 3 that references a SID instrument, are rejected by the editing commands and are Target Lab errors.
- A note outside a sample's range (36 semitones below its root to 2 above) with the sample named in the cell is a compile error. A note without an instrument plays the remembered sample and is clamped to the range, the same way on host and target.

## Volume, mute and metering policy

The hardware reality constrains the product:

- There is no exportable per-voice volume.
- `outputLevel` is rejected as a persistent instrument property.
- `Cxx`, `Axy` and `7xy` are unsupported hard errors in SID v1 unless a future design maps them explicitly to sustain or shared master volume.
- Song-global `masterVolume` is legal because it maps to `$D418` and affects the whole chip. The sample voice borrows that same nibble while a sample plays; see "Sample voice".

Mute/solo are host-only monitor operations, not song semantics. Implement them in the host write-application layer by suppressing waveform bits for muted/non-solo voices while allowing the underlying player state to continue. Do not claim this is a target feature.

Per-channel metering cannot be exact from one mixed chip because reSIDfp exposes no per-voice output taps. In v1 derive channel activity/levels from kernel state (gate, waveform, sequence/envelope stage approximation), clearly treating them as activity meters rather than exact audio amplitude. Do not run three independent SID chips: that would break shared-filter semantics and misrepresent the sound.

## Filter policy

The SID has one shared filter. v1 uses a deterministic ownership rule:

- Every instrument has a `filterRouted` bit controlling its voice bit in `$D417`.
- An instrument may carry a `filterProgram`.
- The newest gate-on voice whose instrument has a filter program becomes filter owner while its gate remains on.
- A later filtered trigger steals ownership.
- When the owner gates off, ownership clears; it does not retroactively fall back to an older voice.
- With no owner, static song/target filter defaults remain in effect.
- The kernel resolves at most one owner per player call and writes `$D415`-`$D418` once per call in the canonical shared-write phase.
- Target Lab warns when overlapping filtered notes contend for ownership; it may remain a warning rather than an error because the rule is deterministic.

Initial `SIDFilterProgram` should be small: static cutoff/resonance/mode plus a bounded linear cutoff sweep per player call. Envelope-like or table-driven filter motion is a later contract extension.

## Effect support plan

Implement effects only when they have target semantics and parity fixtures. Do not silently ignore unsupported commands.

### Contract v0 bring-up subset

Enough for the first host/target parity player:

- sequential row/order flow,
- note trigger and release,
- instrument selection,
- waveform/gate sequence,
- ADSR,
- static pulse width,
- fixed pitch,
- speed/groove row timing.

### Contract v1 musical subset

Candidates, each requiring a focused fixture:

| Effect | SID semantics |
| --- | --- |
| `0xy` | arpeggio semitone offsets |
| `1xx` / `2xx` | pitch slide up/down in the documented fixed-point frequency domain |
| `3xx` | tone portamento |
| `4xy` | vibrato |
| `Bxx` / `Dxx` | position jump / pattern break |
| `ECx` | note cut |
| `EDx` | note delay |
| `Fxx` for `< $20` | speed change |
| `L00` | legato tie |

### Explicitly rejected or deferred in v1

- `Fxx >= $20` tempo: hard error.
- `Cxx`, `Axy`, `7xy`: hard error because per-voice volume is not hardware-representable.
- `9xx` and other sample/Paula-specific effects: hard error.
- `E6x` pattern loop, `E9x` retrigger, `Gxx` precise glide: defer until their exact fixed-point/flow semantics are specified and fixture-tested.
- True multispeed player calls: deferred format/driver feature.

## Realtime audio architecture

### reSIDfp scheduling

Use a cycle-domain FIFO design inspired by the behavior of outSIDer, but implement it originally:

- preallocate temporary chip buffers and a bounded float/int16 FIFO at prepare time;
- maintain fractional `cyclesPerSample` accumulation;
- clock reSIDfp in chunks up to the next player-call or contract write event;
- apply ordered write events at their scheduled cycle positions;
- copy produced chip samples into the FIFO;
- pop exactly one host sample per `renderStereoOne()` initially.

This preserves the existing render-engine shape without changing every output path at once. If profiling later justifies block rendering, add it as a deliberately measured optimization rather than a semantic rewrite.

### Playback-engine integration

`RealtimePlaybackEngine` currently hardcodes `RealtimeSongRenderer`. Introduce the narrowest safe backend boundary that preserves OCS behavior and realtime performance.

Required approach:

1. Before the first shared-code change, add a deterministic PCM hash/golden fixture for representative OCS realtime/offline rendering. There currently is no such obvious bit-exact PCM baseline in `Tests/PaulincheEngineTests`.
2. Implement and test `SIDSongRenderer` standalone/offline first.
3. Introduce a backend enum/adapter inside `RealtimePlaybackEngine` selected once at `play(...)` time. Avoid per-sample existential dispatch if profiling shows cost.
4. Implement the full engine-facing surface or explicit no-op equivalents: position, row progress, levels, active tones, completion, reference timing, loop controls, mute/solo, metronome enable/sample generation, metering interval, stereo separation and wavetable-headroom setter compatibility.
5. Never compile SID programs in the audio render callback. `updateSong` must hand over an already compiled immutable program snapshot, or a caller-side/background compile must complete before the swap is committed.
6. Prewarm reSIDfp off the audio thread. Treat construction, filter-table setup and `setSamplingParameters` as non-realtime operations. Catch C++/bridge failures at the boundary.
7. Give `CResidfp` the same kind of debug optimization treatment already used for Core/Engine in `Package.swift`; an unoptimized C++ chip emulator in debug builds will distort performance measurements.
8. Register any new audio engine with the shared audio-output-device routing infrastructure.

Acceptance constraint: existing OCS realtime rendering must remain bit-identical for representative fixtures unless a deliberate, documented bug fix is being made.

## C64 export architecture

Export is a first-class milestone and must arrive before UI-scale investment, not after it.

### Toolchain

Default choices after the local availability check:

- assembler: `tass64` from Homebrew (formula name `tass64`, binary may be `64tass` or `tass64`; verify in Phase 0),
- emulator: `x64sc` from Homebrew `vice`,
- fallback assembler only if needed: `xa`,
- trace source: VICE `dump` sound device.

Add `make sid-tools-install` and `make sid-tools-check` when implementing the exporter.

### Player ABI

Define this in the first minimal player, not after the UI exists:

- player logic is relocatable/generated for a chosen load address;
- standalone `.prg` may include a BASIC stub, while the music player itself follows a clean embedding ABI;
- canonical embedding layout: `init` at load address + 0 and `play` at load address + 3;
- default music load address candidate: `$1000`; standalone runnable packaging may differ because of the BASIC stub;
- zero-page usage must be small, fixed and documented;
- the initial `.prg` uses raster/frame-synchronized `play` calls.

The 6510 player must be original project code. Do not port outSIDer's GPL-3.0-or-later C++ logic literally into assembly.

### Cycle budget

Use explicit profile fields rather than informal raster language:

- soft target: ≤ 2,200 cycles per player call worst case (1,500 until 2026-12-10; raised by owner decision after the Phase 4 measurements, see "Phase 8 outcomes");
- initial hard maximum: ≤ 3,000 cycles per player call worst case;
- measure with the display enabled and no sprites unless the export harness states otherwise;
- include the 300-cycle hard-restart window in the worst-case accounting;
- measure with a CIA timer or another deterministic on-target method and report in the generated parity artifacts.

These numbers are initial guardrails, not claims about what every demo or game would budget. Adjust them only with measurement evidence and update this file. First measurements are in "Phase 4 outcomes": the limit holds, the target is exceeded on calls that trigger two or three voices with hard restart.

### Trace and parity

Primary trace path:

1. Run the exported bounded player in `x64sc` with `-sounddev dump -soundarg <file>`.
2. Bound the run with `-limitcycles` and warp mode when compatible.
3. Parse elapsed-cycle/register/value lines.
4. Group writes into player calls and compare ordered register/value sequences against the host reference.
5. Verify contract-defined delays such as `short300` according to explicit tolerances or exact cycle expectations.

Keep an optional RAM/monitor trace for transport metadata (order/pattern/row/call) if write clustering alone is insufficient. A trace-only end-of-call marker may be added if needed, but it must be part of the trace build contract and absent or harmless in interactive builds.

Create `Docs/sid-host-playback-parity.md` once the first harness exists. Keep it synchronized like `Docs/ocs-host-playback-parity.md`.

### Exported-player license

The generated `.prg`/`.sid` contains the 6510 player code in user artifacts. Therefore:

- write the 6510 player as original Cornucopia code;
- license that player template permissively (prefer MIT) or include an explicit output exception before public release;
- keep GPL reSIDfp code host-only; it is not part of the exported player;
- generated song data remains the user's musical content.

Do not defer this decision until after exports have been distributed.

## Licensing plan

Before copying or vendoring libresidfp:

1. Confirm the owner's exact outbound license for future combined releases. Recommended implementation default: GPL-3.0-or-later, which is compatible with libresidfp's GPL-2.0-or-later and preserves the option to adapt GPL-3.0 outSIDer ideas later.
2. Pin upstream `libresidfp` to tag `v1.3.0` unless a newer reviewed release is deliberately chosen.
3. Update `LICENSE`, `README.md`'s license section, `THIRD_PARTY_NOTICES.md`, and `Scripts/release-macos.py` so app bundles carry the correct license texts.
4. Keep a clear target boundary: `PaulincheCore`, the compiled program, the kernel and the 6510 player can remain original permissively licensed code; `CResidfp` and any adapter that must link it are the GPL-contaminated host-side portion.
5. Treat outSIDer as behavioral reference only by default. Copying or closely adapting its code is a separate decision because it is GPL-3.0-or-later.

Unresolved product question: GPL third-party code effectively rules out Apple App Store distribution. Direct macOS distribution remains viable. Confirm before public packaging.

### Licensing outcome (2026-12-10)

Owner decision: CornucopiaSoundSystem 2.0 becomes GPL as a whole, so that it is license-compatible with libresidfp.

Implemented as **GPL-3.0-or-later**, the default this plan recommended; the owner confirmed version 3 or later on 2026-12-10.

- `LICENSE` is the unmodified GPL 3 text; `README.md` carries the copyright line, the "version 3 or later" grant and the note that versions up to 1.1.0 were MIT.
- `Sources/CResidfp/libresidfp` keeps its own `COPYING` (GPL 2 text) and `AUTHORS`; `THIRD_PARTY_NOTICES.md` names tag, commit and authors; `Scripts/release-macos.py` copies both files into the app bundle next to the other notices.
- **The 6510 player stays MIT.** `SIDPlayer.asm` and `SIDStandalone.asm` become part of every exported program. Their headers carry the full MIT text and say why: music exported with them must stay its author's to license. MIT code inside a GPL project is unproblematic.
- **The exported 68000 player is MIT as well** (owner decision 2026-12-10). The assembly templates in `OCSTestProjectExporter` are written out with the MIT notice from `ExportedPlayerLicense` at the top of `asm/player.asm` and `asm/echo.asm`; `README.md` states it. Exported OCS programs therefore contain no GPL code.
- **Before a release:** GPL 3 section 6 wants the corresponding source offered with every binary. The download page must link the exact source revision next to the app. App Store distribution is not compatible with the GPL; direct distribution is, and the owner confirmed that the app will not go to the App Store.
- The version number itself is not bumped yet; that belongs to the release.

## Phased implementation plan

Each phase should land as a small, reviewable commit or commit series. Do not merge all phases as one large change.

### Phase 0 — license, golden baseline, toolchain and contract freeze

Deliverables:

- License/notice decision and files prepared before vendoring GPL code.
- Deterministic OCS PCM golden fixture that can detect accidental host-renderer changes.
- Pin libresidfp revision and vendoring layout.
- Install/evaluate `tass64` and `x64sc`.
- Minimal hand-written 6510 assembly program assembled to `.prg`, run in VICE, with a `-sounddev dump` trace extracted automatically.
- Minimal hard-restart timing experiment proving that a 300-cycle two-phase restart can be represented in the player call within budget.
- Write exact outcomes back into this file.

Exit criteria:

- No open question about which assembler/emulator/libresidfp revision is used.
- Automatic register-dump extraction works for a trivial player.
- OCS golden baseline exists before shared playback/model code is touched.

#### Phase 0 outcomes (2026-12-10)

- **Assembler:** 64tass 1.60.3243 (Homebrew formula `tass64`, binary `64tass`). No blocking problem; `xa` is not needed.
- **Emulator:** VICE 3.10 `x64sc`. Headless invocation: `-default -console -silent -pal -warp -debugcart -limitcycles <n> -sounddev dump -soundarg <file> -autostartprgmode 1 -autostart <prg>`. A run including KERNAL boot takes about one second.
- **Run end:** the program writes its status to `$d7ff`; `-debugcart` exits the emulator with it. `-limitcycles` only guards against a hang.
- **Trace:** the dump lists one `<cycle delta> <register> <value>` line per write, in order. Writes to the unused registers `$1e`/`$1f` are recorded and inert, so they serve as the end-of-call marker of the trace build.
- **Cost measurement:** CIA 1 timer A runs across the call and its raw value is the marker payload. An empty first call yields the overhead to subtract (23 cycles in the spike).
- **Hard restart:** reset group, exact 300-cycle gap and trigger group fit one call; measured gap 300 cycles, call cost 363 cycles. The delay loop must not cross a page; the player asserts that at assembly time.
- **Call position:** the trace build calls `play` at raster line `$fb`. From there no badline occurs for about 6,800 cycles. Called on lines 56 to 58 the same code measured a 343-cycle gap. The exact-gap contract therefore holds for a call below the display; a caller inside the display accepts a stretch of 43 cycles per badline.
- **libresidfp:** tag `v1.3.0` = `5393471a02a505ff43aa710148b2d35289b72c31`, confirmed against the upstream repository. Vendoring layout: upstream sources unmodified under `Sources/CResidfp/libresidfp/`, the C bridge next to them in `Sources/CResidfp/`, its public header in `Sources/CResidfp/include/`.
- **OCS golden baseline:** `OCSGoldenPCMTests` (PaulincheEngineTests) hashes the raw Float32 output of `OfflineRenderer` and `RealtimeSongRenderer` for four fixtures. Run `swift test --filter OCSGoldenPCMTests` before and after every shared-code change.
- **Reproduce:** `make sid-tools-install`, `make sid-tools-check`, `make sid-spike`. Details in `Studies/SIDToolchainSpike/README.md`.
- **License:** decided on 2026-12-10, see "Licensing outcome".

### Phase 1 — standalone libresidfp bridge

Deliverables:

- `CResidfp` target compiling on macOS with SwiftPM.
- Small C API suitable for Swift ownership.
- Swift smoke executable or unit test that renders simple triangle/saw/pulse output offline.
- Correct PAL constants encoded in one place.

Exit criteria:

- Deterministic non-silent PCM for all basic waveforms.
- 6581 and 8580 selectable globally.
- No crashes/NaNs.
- Construction/preparation is measurably off the render path.
- Debug-build performance is usable.

Do not integrate AVAudioEngine yet.

#### Phase 1 outcomes (2026-12-10)

Files: `Sources/CResidfp/` (`libresidfp/` upstream copy, `generated/` configure-time headers, `include/CResidfp.h`, `CResidfp.cpp`, `VENDORING.md`), `Sources/PaulincheEngine/ResidfpChip.swift`. Tests: `ResidfpChipTests`.

- libresidfp 1.3.0 compiles unmodified as a SwiftPM C++ target; the package language standard is C++17. Two headers that upstream's `configure` generates are checked in with fixed values; `VENDORING.md` says which and how to update.
- The C interface is six functions around one opaque chip: create, destroy, reset, write, clock, version. No C++ exception crosses it. `clock` refuses a buffer that cannot be guaranteed to hold the result instead of overrunning it.
- The chip resamples itself to the host rate with reSIDfp's sinc resampler (`RESAMPLE`).
- PAL constants come from `SIDTargetProfile.c64PAL` only.
- Triangle, sawtooth, pulse and noise sound on both models; the same writes give the same samples; 6581 and 8580 differ; reset silences.
- **Measured, debug build** (the target is compiled with `-O2` there): the first chip of a process takes about 110 ms to build because it computes the filter tables; every later one under 1 ms. Five seconds of audio at 48 kHz render in 0.25 s (6581) or 0.18 s (8580), about 5 % of one core. Consequence for Phase 6: build the first chip off the audio thread, well before playback.
- **Measured resampler ratio:** reSIDfp produces about 0.03 % more samples than clock and sample rate say (11,028 instead of 11,025 for a quarter second at 44.1 kHz). Inaudible as pitch, but over five minutes it is 80 ms. Song position must therefore come from the kernel's call count, never from counted samples. Buffer bounds on both sides of the bridge leave room for it.

### Phase 2 — song target, SID model and migration boundaries

Deliverables:

- `SoundTarget` on `PaulincheSong` with backward-compatible decoding.
- Song-global `SIDSongSettings`.
- `.sid(SIDInstrument)` model and Codable round-trip tests.
- Command/model enforcement of the no-mixed-target rule.
- Inventory and explicit policy for every `.wavetable` pattern-match site touched by the new enum case.
- SID project creation gated until playback exists.

Required policies:

- OCS exporters and `OCSPlaybackReferencePlayer` reject non-OCS songs at their public entry points.
- Inner OCS paths may treat `.sid` as inert only when the entry point cannot be reached; do not silently render them as wavetables.
- Hardware/control-surface projection must degrade to a localized generic/unsupported state rather than crashing or inventing sample-editor semantics.
- Existing `.paulinche` fixtures decode unchanged.

Do not build the full editor yet.

#### Phase 2 outcomes (2026-12-10)

Model, all in `PaulincheCore`:

- `SoundTarget` and `SIDVoiceLayout` (`SoundTarget.swift`). `PaulincheSong.soundTarget` is set at creation and has no public setter; `sidSettings` holds `SIDSongSettings`. Both keys are written only for SID songs, so OCS projects keep their file shape.
- `SIDSongSettings` additionally carries `idleFilter`, the filter state while no instrument owns the filter.
- `SIDInstrument` with `SIDADSR`, `SIDWaveformMask`, `SIDStepSequence` (1 to 32 steps, 1 to 16 calls per step, optional loop start), `SIDPulseWidthProgram`, `SIDVibrato` and `SIDFilterProgram`.
- A sequence step names its waveform or inherits the instrument's `baseWaveform`, and takes its pitch relative to the tracker note or as an absolute MIDI note.
- Deviations from the suggested shape: `glide` and `provenance` are not in the model yet. Glide enters together with its fixed-point definition and the tone-portamento effect; provenance enters with the first producer of captured instruments.
- `SIDVibrato` is specified by additions only (`delayCalls`, `halfPeriodCalls`, `step` in 1/256 semitone) so the 6510 player needs no multiplication.

Policy for every site that matches on `Instrument`:

| Site | Policy for `.sid` |
| --- | --- |
| `TargetLabAnalyzer` | error finding "Sound target" for any non-OCS song, error finding per SID instrument; no package is compiled |
| `OCSPackageExporter`, `OCSTestProjectExporter` | `validateSoundTarget` throws `unsupportedSoundTarget` at both public entry points |
| `OCSPlaybackReferencePlayer.traceOnePass` | empty trace for a non-OCS song |
| `OfflineRenderer.render` | no audio for a non-OCS song |
| `RealtimePlaybackEngine.play` | throws `RealtimePlaybackEngineError.unsupportedSoundTarget` until Phase 6 adds the backend |
| `InstrumentAuditionEngine` | `noteOn` ignores SID instruments; inner voice paths are inert |
| `RealtimeSongRenderer`, `OfflineRenderer` voices, variance randomizer | inert, unreachable through the entries above |
| Waveform lanes, ghost flags | empty lane; a flag without natural end |
| `ControlSurfaceProjector` | read-only instrument scene of kind `.sid` without parameters; the MK2 mapper draws it with the kit's plain layout until PaulincheSurfaceKit gets SID pages (Phase 7, needs a CompleteControl change) |
| App model and views | rename and colour work; audition, output level and encoder edits are refused; the editor shows a localized placeholder |

Enforcement of the target rule: `SoundTarget.accepts(_:)` guards `appendInstrument` and `importSampleInstruments` in `PaulincheCommandExecutor`, the only two ways an instrument enters a song. `SIDVoiceLayout.accepts(_:onChannel:)` states the per-channel rule; the SID compiler enforces it as an error in Phase 3, the editing commands enforce it in Phase 7 when SID songs become editable.

SID project creation stays gated simply because no command or UI creates a SID song yet.

### Phase 3 — compiled program, player kernel and reference trace

Deliverables:

- `SIDCompiledProgram` compiler in `PaulincheCore`.
- `SIDTargetProfile` now, not in a later export phase.
- Allocation-free `SIDPlayerKernel` consuming the compiled program.
- Ordered write-event buffer and transport metadata.
- `SIDPlaybackReferencePlayer` as a thin trace-producing wrapper around the kernel.
- Integer pitch-conversion contract and range validation.
- Unit tests for row/order/repeat/flow walking and minimal note triggers.

Exit criteria:

- Can trace one simple four-channel song player-call by player-call, with channel 3 producing sample commands.
- Emits ordered writes, not just final state.
- Handles order repeats and at least basic `Bxx`/`Dxx` according to the chosen subset or rejects them explicitly.
- Produces explicit unsupported-feature errors rather than silent drops.
- No audio integration is required yet.

#### Phase 3 outcomes (2026-12-10)

Files, all in `PaulincheCore`: `SIDTargetProfile`, `SIDFrequencyTable`, `SIDCompiledProgram`, `SIDProgramCompiler` with `SIDCompileIssue`, `SIDRegisterWrite` (registers, write, call buffer, transport), `SIDPlayerKernel`, `SIDPlaybackReference`. Tests: `SIDFrequencyTableTests`, `SIDProgramCompilerTests`, `SIDPlayerKernelTests`.

**Pitch (question 2).** Pitch is an integer count of 1/256 semitones above MIDI note 0. `SIDFrequencyTable` holds 192 entries: the octave MIDI 84 to 95 at 1/16 semitone, generated from the profile clock. Conversion takes `pitch >> 4`, splits it into octave and entry, and shifts the entry: right with round-to-nearest below the reference octave, left by one above it. No multiplication, no floating point, the same numbers on both sides. Pitches clamp to `0...maximumPitch`; on PAL the highest note is MIDI 106. Composition order in v0: tracker note, then the step's relative offset or absolute note, then vibrato, then clamp. Slides and arpeggio add their terms in the documented order when they arrive.

**Vibrato, pulse sweep, filter sweep.** All three are additions and comparisons only. Vibrato: after `delayCalls`, add or subtract `step` per call; the first leg lasts `halfPeriodCalls / 2` calls, every later leg `halfPeriodCalls`. Pulse sweep: move by `speed` per call, clamp at the bound reached and reverse. Filter sweep: move by `speed` toward `target`, clamp there. A program does not advance in the call that triggers its note.

**Write order (question 3), frozen as player ABI v0.**

1. Trigger preamble, only for voices that got a note in this call, in voice order. With `short300`: attack/decay = 0, sustain/release = 0, control = `$08`. With `off`: control = the first step's value without the gate.
2. With `short300` and at least one triggered voice: the 300-cycle gap, carried as `delayCyclesBefore` on the next write.
3. Canonical group, written on every call: per voice frequency low, frequency high, pulse low, pulse high, attack/decay, sustain/release, control; then `$15`, `$16`, `$17`, `$18`. A voice that never played writes zeros.

That is 25 writes on a plain call and at most 34. The position in the list is the order; there is no separate substep field.

**Row and order flow (question 5).** A row lasts `speed` calls, or the groove step of its position in the row stream. `Fxx` below `$20` takes effect on its own row; the groove overrides it while present. `OrderEntry.repeatCount` is honoured: only a pattern that ends on its own is repeated, `Bxx` and `Dxx` leave the slot. `Bxx` targets must exist (compile error otherwise); `Dxx` is decoded from decimal digits at compile time and clamped to the target pattern at run time. After the last order the song wraps to order 0. The transport counts passes: running off the end and a `Bxx` to the current or an earlier order each close one. `traceOnePass` ends there.

**Instrument memory.** The instrument column selects the instrument of the next note. The sounding note keeps the instrument it was triggered with. A note on a voice without a selected instrument is counted in `droppedTriggers`, not played.

**Filter ownership** as specified above, with one addition: a note that retriggers the owning voice with an instrument without a filter program ends the ownership.

**Supported effects in v0:** `Fxx` (1 to 31), `Bxx`, `Dxx`, `I00` note off. Every other command, the volume column, `Fxx` at or above `$20` and `F00` are compile errors with pattern, row and channel.

**Sample voice.** Channel 3 compiles; a note yields `SIDSampleCommand.start(sample, midiNote)` and a note off `.stop` in the call's transport. The timer latch follows from the note through the Phase 8 table. The compiler reports the "not rendered yet" warning and the 8580 warning.

**Not yet covered:** the kernel copies an instrument record per voice per call, which retains its step array. That is free of allocation but not of reference counting; Phase 5 measures it and flattens the step storage if the audio thread shows it.

### Phase 4 — minimal original 6510 player and early parity harness

This phase intentionally comes before host/UI scale-out.

Deliverables:

- Original MIT-licensed/permissively licensed 6510 player skeleton implementing the v0 contract.
- Generated song data for one minimal fixture.
- Player ABI: load layout, init/play entries, zero-page use.
- Basic export package with `.prg`, Makefile/readme/run scripts.
- VICE write-dump comparator against the Swift kernel trace.
- CPU-cost measurement.
- One hard-restart `short300` proof fixture.

Exit criteria:

- One note, one waveform sequence and one release match write-for-write.
- Hard-restart ordering/delay matches the contract.
- Worst measured player-call cost is inside the provisional budget or the budget/implementation is corrected before proceeding.
- `Docs/sid-host-playback-parity.md` exists.

Do not start the full editor before this phase proves the contract is target-implementable.

#### Phase 4 outcomes (2026-12-10)

Files: `Sources/PaulincheIO/Resources/SIDPlayer.asm` (the player), `SIDStandalone.asm` (BASIC stub, frame loop, trace build), `sid_parity.py` (comparator); `SIDSongDataWriter`, `SIDReferenceTraceText`, `SIDTestProjectExporter` in `PaulincheIO`; `SIDPlayerParityFixtures` in `PaulincheCore`. CLI: `make-sid-parity-projects`, `export-sid-test`. Make: `sid-parity-projects`, `sid-parity-fixtures`, `sid-parity PROJECT=/path/song.paulinche`. Proof and measurements: `Docs/sid-host-playback-parity.md`.

**Scope.** The player implements everything the kernel does, not only the bring-up subset: step sequences, pulse sweep, vibrato, filter sweep and ownership, the pitch conversion with clamping, speed, groove, order repeats, `Bxx`, `Dxx`, note off, both hard restart modes. There is therefore no player capability gate at export; whatever compiles, plays. The sample voice is the exception: its cells steer the song and write nothing.

**Result.** Five fixtures, 375 calls, 9,617 writes and 62 hard restart gaps match the kernel exactly. The comparator was checked with three deliberate faults.

**Player ABI v0 (question 1).**

- `init` at load address + 0, `play` at + 3, default load address `$1000`. `play` is called once per PAL frame.
- Zero page: four bytes from `PLAYER_ZP`, default `$fb` to `$fe`, used only inside the two calls. All other state lives behind the code (86 bytes).
- The player takes and masks no interrupt and touches no timer.
- Size: 1,685 bytes of code, tables and state. Fixed song data on top: the 192-entry frequency table (384 bytes) and one ready frequency per whole note (214 bytes).
- Load address and zero page are assembler symbols (`PLAYER_BASE`, `PLAYER_ZP`); a song's settings are assembler constants in `song-config.asm`, so a song without hard restart or groove does not carry their code.
- The hard restart needs its branches inside one page. The write routine therefore sits at the start of the player, and the assembler refuses a layout that breaks this.

**Data layout.** Instrument tables are structures of arrays indexed by instrument number; number 0 is "none" and holds zeros, which is what an untouched voice writes. A step is three bytes: control, pitch plus 64, absolute flag. A pattern is 16 bytes per row, four per cell: instrument, note, effect, argument. Patterns are not packed yet; a pattern is limited to 256 rows, which the compiler now checks.

**Cost (cycle budget).** Worst measured call 1,991 cycles: three voices triggered with hard restart. Three sounding voices without movement take 702. The limit of 3,000 holds; the target of 1,500 holds for every call without a trigger and is exceeded when two or three voices trigger together, because the 300-cycle gap is dead time inside the call. Decision for now: keep both numbers and keep reporting calls over the target. The gap cannot absorb the computation, since that is not constant-time; spreading the hard restart over two calls would, at the price of a different contract. Unpacked rows cost about 45 cycles per empty cell on a row's first call; packing them is Phase 8 work and saves memory first.

**Badlines.** The gap is exact where `standalone.asm` calls the player, at raster line `$fb`. A host that calls `play` across a badline stretches it by up to 43 cycles. This is a property of the caller, stated in the exported README.

### Phase 5 — host chip runtime and offline audio vertical slice

Deliverables:

- `SIDVoiceDriver`/chip runtime that only applies kernel write events to reSIDfp.
- Cycle-domain FIFO scheduling.
- Waveform sequence, ADSR, hard restart, static PW and simple pitch.
- Initial PW sweep/vibrato/glide only after their fixed-point semantics are specified.
- Standalone deterministic offline renderer driven by the same kernel.

Exit criteria:

- A simple authored SID instrument renders musically useful audio.
- Contract write events align with reference traces.
- No allocations in steady-state rendering after prepare.
- Repeated offline renders are deterministic.
- Mute-write suppression can be layered without touching sequencing logic.

Still no app integration required.

#### Phase 5 outcomes (2026-12-10)

Files, all in `PaulincheEngine`: `SIDChipEmulation` (protocol), `SIDChipRuntime`, `SIDOfflineRenderer`, `ResidfpChip`. Tests: `SIDChipRuntimeTests`, `ResidfpChipTests`. CLI: `render-project` renders SID projects to WAV.

- `SIDChipRuntime` is generic over the chip. It runs the kernel once per 19,656 cycles, applies each write on its contract cycle (call start plus the delays in front of it), clocks the chip from one write to the next in chunks of at most 1,024 cycles and hands out samples one by one. It holds no musical logic.
- A recording chip proves the schedule: every write of the reference trace arrives on its cycle, including those 300 cycles into a call.
- Host mute is a mask on the write path: a muted voice keeps its gate and loses its waveform bits. The kernel does not know about it.
- All buffers are sized at construction; `nextSample` allocates nothing.
- Renders are repeatable sample for sample, with the recording chip and with reSIDfp.
- `SIDOfflineRenderer.render(song:sampleRate:)` compiles, builds a reSIDfp chip and renders one run through the arrangement.

Not done in this phase and owed to Phase 6: the kernel's per-call instrument copies were not profiled on an audio thread (see "Phase 3 outcomes"); output gain staging and the 6581's DC offset are passed through as the chip delivers them; the sample voice is silent.

### Phase 6 — realtime/offline playback integration

Deliverables:

- `SIDSongRenderer` implementing the complete playback-engine-facing contract or explicit documented equivalents.
- Backend selection in `RealtimePlaybackEngine` based on `song.soundTarget`.
- WAV/offline rendering for SID songs.
- Host-only mute/solo write suppression.
- Reference-state activity meters.
- Target-aware count-in/metronome/timeline timing.
- Compiled-program live-update path that never compiles inside the render callback.

Exit criteria:

- Play a SID arrangement in the app; the three chip voices sound, the sample voice still reports its "not rendered yet" warning.
- Start, stop, pause/resume, arrangement/pattern loop, mute/solo and metronome work.
- OCS golden PCM fixture remains unchanged.
- Performance smoke shows no new main-audio-thread stalls.

#### Phase 6 outcomes (2026-12-10)

Files: `SIDHostTransport` (Core); `SIDSongRenderer`, `SIDVoiceActivityMeter`, `RealtimeSongRendering`, `SIDPlaybackError` (Engine). Tests: `SIDHostTransportTests`, `SIDPlaybackTimingTests` (Core); `SIDSongRendererTests`, `SIDVoiceActivityMeterTests`, `SIDRealtimePlaybackTests` (Engine).

- **Backend choice.** `RealtimePlaybackEngine.play` picks the renderer by `song.soundTarget`: `RealtimeSongRenderer` for OCS, `SIDSongRenderer<ResidfpChip>` for SID. The render cycle is one generic function, so each backend runs its own statically bound copy; the protocol `RealtimeSongRendering` is only used as an existential once per cycle. The OCS loop body is unchanged and the golden PCM test still passes.
- **Host transport lives in the kernel, as a default-neutral option.** `SIDHostTransport` (start order, end order, loop mode) and a start row. Its default is the exported player's endless whole arrangement, and a test compares the two write for write; the five VICE parity fixtures pass unchanged. Loop off ends the song after the last order of the range (`isFinished`), arrangement loop wraps inside the range, pattern loop stays on the current order and follows jumps and breaks, all as on the OCS host. Range and loop mode may change while the song plays. A start inside a pattern recalls the instrument columns before it and keeps the groove phase. One deliberate difference from the OCS host: a pattern break that wraps the range keeps its row, as the 6510 player does.
- **Reference clock.** `SIDCallTransport.hostLoops` counts host loop wraps; the renderer restarts `referenceElapsedSeconds` and `referenceOrigin` when it changes, never on `Bxx`.
- **Live edits.** `updateSong` compiles on the calling thread (1.1 ms for 64 patterns of 64 rows) and hands the audio thread a finished program; `SIDPlayerKernel.replaceProgram` keeps position and sounding notes where the new tables still hold them. An edit that does not compile leaves the last good program playing. The engine keeps the last four programs alive so the audio thread never frees one. A changed chip model arrives with a chip that was built on the calling thread; the player rewrites every register on every call, so the new chip holds the full state one call later and only the envelopes start over. Not carried over: a voice whose instrument moved to another table slot plays the new occupant until its next trigger.
- **Mute and solo** are the write mask of Phase 5, driven by the channel mix; meters and reported tones follow it.
- **Meters are activity meters.** `SIDVoiceActivityMeter` follows gate and ADSR from the register writes (nominal attack times, exponential fall), scaled by master volume; waveform, pulse width and filter do not enter. One voice at full sustain reads 0.7. The sample voice reads 0 until it is rendered.
- **Level.** Three voices at full sustain peak at about 0.58 of full scale out of reSIDfp, for both chip models, with a DC mean below 0.02. The renderer halves that, so the default master gain of 2 returns the chip's own level and leaves the soft clip to filter resonance.
- **Timing.** `PlaybackTiming.tickSeconds(of:)`, `playbackRowSeconds(soundTarget:…)` and `playerFrameRate(soundTarget:)` make count-in beats, `PlaybackTimelineBuilder`, `PatternRowTimeline`, the pattern-preview stop time, the audition arpeggio clock and the groove BPM readout follow the C64 frame (19,656 cycles) for SID songs. OCS values are unchanged. reSIDfp's resampler runs about 0.03 % slow against the nominal ratio (see "Phase 1 outcomes"), so a three-minute song ends some 50 ms after its timeline says; position always comes from the kernel, so display and sound stay together.
- **Cost.** A 512-frame block at 44.1 kHz takes 0.72 ms on average with the 6581 and 0.52 ms with the 8580 (budget 11.6 ms), worst block 4.1 ms on the very first one. The first chip of a model costs about 110 ms for its filter tables; the app builds one off the main thread when a SID project opens and when Play is pressed (`RealtimePlaybackEngine.prewarm(for:)`).
- **In the app.** A SID project opens, plays, stops at its end and shows moving meters and position; checked with the launch automation on `sid-parity-modulation`.

The three gaps this phase left (silent row and cell audition, OCS readouts in Song Settings, no way to create a SID project) are closed in Phase 7.

### Phase 7 — SID project/instrument UI and hardware degradation

Deliverables:

- New-project target choice; explicit non-destructive target rules.
- SID instrument editor, split into small files per user conventions.
- Waveform/step-sequence editor based conceptually on the existing step-sequence UI, but with SID lanes.
- Song-global chip model, master volume and hard-restart settings.
- Target-aware command availability and validation messaging.
- Graceful generic CompleteControl/KONTROL/MASCHINE projection for SID instruments; dedicated hardware SID pages are explicitly later.
- Localization in English and German; no hardcoded user-visible strings.

Exit criteria:

- User can create and edit a useful SID instrument.
- Live audition uses the real kernel+driver path.
- Existing OCS instruments/editors are not visually or behaviorally regressed.

#### Phase 7 outcomes (2026-12-10)

Files: `SIDProjectTemplate`, `SIDInstrument+Normalized`, `SIDProgramCompiler+Audition` (Core); `SIDAuditionEngine`, `SIDAuditionRenderer`, `SIDAuditionVoiceAllocator` (Engine); in the app `SIDInstrumentEditorView` with one file per card (`SIDOscillatorCard`, `SIDEnvelopeCard`, `SIDPulseSweepCard`, `SIDVibratoCard`, `SIDFilterRoutingCard`, `SIDFilterProgramCard`, `SIDStepSequenceCard`, `SIDStepSequenceRow`), the shared pieces `SIDRegisterRow`, `SIDWaveformPicker`, `SIDWaveformGlyph`, `SIDFilterSettingEditor`, `SIDEnvelopeCurve`, `SIDCallTime`, `SIDInstrumentEdit`, the Song Settings parts `SIDChipSettingsCard`, `SIDIdleFilterCard`, `SIDTimingReadout`, and `SIDStrings`, `SIDCompileIssueDescription`, `SIDInstrumentSummary`. Tests: `SIDProjectTemplateTests`, `SIDInstrumentNormalizationTests`, `SIDHostCellTests` (Core); `SIDAuditionEngineTests`, `SIDStarterInstrumentTests` (Engine); `SIDEditingAppTests` (App).

- **Creating a project.** File > New C64 SID Project (Shift-Command-N) starts from `SIDProjectTemplate.song()`: four channels and six starter instruments. The target of a song is fixed at creation; nothing converts a song in place.
- **Per-voice rules at entry.** Channels 1 to 3 take SID instruments, channel 4 takes samples. Note entry refuses the wrong kind with a status message, and instrument stepping skips it. Pasted cells are not filtered; the compiler catches them with a located message.
- **Instruments follow the target.** "New Synth Instrument" creates a SID instrument in a SID song (the menu and the popover say so) and a wavetable in an OCS song.
- **One funnel per kind of edit.** `PaulincheAppModel.updateSIDInstrument(at:continuous:_:)` and `setSIDSongSettings(continuous:_:)` are the only writers. Both run the result through `normalized()`, which clamps every value and widens the sweep bounds around a moved pulse width, so no edit leaves the song uncompilable. Slider drags arrive as `continuous` and become one undo step (350 ms grouping).
- **Instrument editor.** Voice (oscillator, envelope), Modulation (pulse sweep, vibrato), Filter (routing, program), Sequence (step table with waveform, gate, ring, sync, relative or fixed pitch, loop point, step length). Register values stay raw; next to each stands what it means on the chip: nominal envelope times, duty in percent, sweep cycle time, vibrato rate and depth in cents. Nominal envelope times now live in `SIDADSR` and are shared with the activity meter.
- **Song Settings.** A SID song shows speed, groove and the C64 timing (rows per second, call rate) and hides tempo, the playback mode and the OCS readout. New cards: chip model, master volume, hard restart, idle filter.
- **Audition.** `SIDAuditionEngine` plays SID instruments from the Mac keyboard, MIDI, the instrument shortcut and pattern note, row and cell auditions. It is the real path: `SIDPlayerKernel.playHostCell(_:onVoice:)` plays a cell at the next player call as if the row had held it, on an audition program (`SIDProgramCompiler.compileAudition`) that carries the song's instruments and chip settings over one empty row. It has a chip of its own with three voices, so it never takes a voice from the playing song; a real C64 could not do that, which is accepted for a composing aid. A new note takes the voice released longest ago; with all three held it takes over the oldest note. An instrument edit reaches a held note; a chip model change restarts from silence. The chip rests while nothing sounds. Latency is up to one player call (20 ms) on top of the audio buffer. Host cells are host-only: the exported player and the parity fixtures are untouched (all five still `parity ok` with unchanged numbers).
- **Target check.** For a SID song the "Check Target" command compiles the song for the SID player and reports the result in the status line. Target Lab, OCS packaging and OCS export stay OCS-only and refuse a SID song.
- **Hardware.** The control surface shows a SID instrument read-only (name, step count) in the plain layout; encoders do nothing on it. Dedicated SID pages need PaulincheSurfaceKit work in CompleteControl and are not part of this phase.

Known gaps after Phase 7: the sample voice is still silent (Phase 8); the MASCHINE pads and the instrument library preview do not audition SID instruments; a timed audition holds its gate for one second regardless of the instrument; ring and sync in an audition take whatever note sits on the neighbouring audition voice; the editor has no preset menu and no copy/paste of a whole instrument; the existing Song Settings and instrument list texts outside the SID table are not localized (they were not before).

#### Phase 7 addition: pictures and preview of SID instruments in the list (2026-12-11)

A SID instrument had an empty strip and dead preview buttons in the instrument list. Now the strip shows the instrument's preview note and the play button and Return play that note.

- **One note for both.** `SIDInstrumentPreview` (Engine) names it: C-4, held 36 player calls, shown 14 more after the release, one second in all. The picture is that note rendered through `compileAudition`, the kernel and reSIDfp under the song's chip settings, so it is the sound and not a drawing of the settings; the button plays the same note on the chip audition (`AuditionVoiceID.instrumentPreview`) and the playhead runs on the clock across the strip. An instrument that never opens the gate keeps a flat strip and a disabled button.
- **Rendering.** 11,025 Hz, six settling calls thrown away and a 20 Hz high-pass, because setting the volume moves the chip's resting level. About 50 ms per instrument in a debug build. `SIDInstrumentPreviewStore` (App) renders off the main actor, one at a time, keyed by instrument id; a row asks through `.task(id:)`, so a dragged slider drops the renders it has overtaken, and a rename renders nothing.
- **Drawing.** On the scale of one voice (a quarter of the chip's), with the display level taken below the loudest hundredth of the columns: the click of a gate or of the filter changing hands is often the loudest thing in a note and left the note a thin line. Each column reaches half a period of the note to either side; without that a low, smooth wave beats against the pixels.
- **Seen in the pictures.** A filtered instrument's release is heard through the song's idle filter, because ownership clears when the owner gates off (the ownership rule under "Filter policy", in kernel and player). In the pictures of filtered pads that is a step at the release. It is the contract, not a fault of the picture; whether a release should keep the filter is an open question for the instrument model.
- **Checks.** `swift test --filter 'SIDInstrumentPreview'`; `SIDInstrumentPreviewStoreTests` writes a sheet of all factory instruments into `$TMPDIR/paulinche-sid-preview-qa`, in both appearances. Looked at in the running app with Ring Station.
- **Not done.** The library browser and the MASCHINE pads still do not audition SID instruments; the hardware displays show no picture. A ring or sync instrument is pictured without its source voice.

### Phase 8 — feature expansion, factory content and full export productization

Deliverables:

- Contract v1 effects one at a time, each with host/reference/6510 parity fixtures.
- `SIDTestProjectExporter` productization in `PaulincheIO`.
- Sample voice, after the three-voice export is productized: host NMI-stream emulation in the chip runtime, the 6510 NMI handler, 4-bit sample packing, the timer-latch table, the two-part parity comparison and the Target Lab budget rules from "Sample voice".
- Export UI/CLI integration.
- Factory library of at least 20-50 handcrafted SID instruments before any HVSC work.
- One or more small demo SID songs.
- Documented unsupported-effect matrix.
- Expanded cycle/memory validation in Target Lab.

Exit criteria:

- Export a small fixture and a musical demo, first with three chip voices, then with the sample voice.
- Run them in `x64sc`.
- Compare ordered write traces against the Swift kernel.
- No parity fixture regresses.
- Target Lab catches unsupported content before export.

#### Phase 8 outcomes (2026-12-10, in progress)

**Owner decisions.** The soft cycle target is 2,200 per call (was 1,500). Phase 4 measured 1,991 for three voices triggering with hard restart, 300 of which are the restart gap; 1,500 was only ever met by calls without a trigger, so it flagged every busy row of every song and told nobody anything. The hard limit of 3,000 is unchanged. The project is GPL-3.0-or-later, the exported 68000 player is MIT like the 6510 player, and there will be no App Store build; see "Licensing outcome".

**Display (showcase).** `SIDShowcase.asm` (MIT, exported as `showcase.asm`) is a text-mode display around the unchanged frame loop of `standalone.asm`: song title, chip and speed, order and row, and per chip voice the note, the tracker's instrument number, the waveform bits of its control register and a bar that follows the gate. The border is grey while `play` runs, so the band in the lower border is the call's cost; a line counts its raster lines, now and at its peak. The fourth line is the sample voice with a bar that is lit while a sample plays. The display only reads the player's state labels and writes no SID register. `SHOWCASE=1` on the assembler command line switches it on; it lives between the BASIC stub and the player at `$1000`, so the player and the song sit at the same addresses in every build. `showcase-text.asm` is generated per song by `SIDShowcaseTextWriter`: title and info line reduced to the characters of the display, and the table from the player's instrument numbers back to the tracker's.

**Builds of an exported project.** `make` builds `build/song.prg` with the display, `make plain` the same song behind a blank screen, `make parity` and `make parity-showcase` the two trace builds. `make run` goes through `run-emulator.sh`, which finds `x64sc` (`VICE_BIN`, the `PATH`, Homebrew's and VICE's own folders) and starts it with `-pal`, reSID for the song's chip (`-sidenginemodel 256` or `257`, override with `SID_ENGINE_MODEL`) and the program injected into memory.

**Cadence check.** `parity.py` now also requires that consecutive player calls start one frame (19,656 cycles) apart, within 18 cycles; the raster poll of the frame loop accounts for 8. A wrapper that takes longer than a frame would otherwise play the right writes too slowly and still pass. `make sid-parity-fixtures` runs the five fixtures and the modulation fixture once more with the display on: same 160 calls, same 4,036 writes, same worst cost.

**App and CLI.** For a SID song the Target menu and the toolbar offer "Play in C64 Emulator" (Option-Command-R): `PaulincheAppModel.playSongInC64Emulator()` exports into `~/Library/Caches/Paulinche/C64 Preview/` and runs `make run` there. "Export C64 Test Project…" and "Export and Play in C64 Emulator…" do the same through a save panel. `ExportedProjectRunner` runs make with Homebrew's tool folders on the `PATH`, writes its output to `run.log` in the project, reports a failure with the last line a tool wrote, and ends the emulator of the previous run before it starts the next. `make sid-project-run PROJECT=…` and `paulinche export-sid-test … --run-emulator` do it from the shell.

**Emulator choice.** VICE's `x64sc`: cycle-exact, reSID for both chips, every option on the command line, and already the machine of the parity harness, so what plays is what was proven. Homebrew installs it (`make sid-tools-install`). The launcher starts VICE with its largest sound fragment and a 100 ms buffer (`-soundfragsize 4 -soundbufsize 100`): with the default fragment of 32 frames the emulator stalls for good in its sound output on a Bluetooth headset, the C64 stands still after the autostart, and nothing in the exported program is at fault. Found on 2026-12-10 with a headset as the default output; the earlier check had only looked at a headless run.

**Contract v1 effects.** `0xy`, `1xx`, `2xx`, `3xx`, `4xy`, `ECx`, `EDx` and `L00` are in the compiler, the kernel and the 6510 player; `Docs/sid-effects.md` is the reference and the matrix of what is refused. The decisions behind it:

- A voice has a 16-bit pitch of its own in 1/256 semitones (`v_note` and `v_fine` in the player). Slides and portamento move it and clamp it to the frequency table at once, so a slide that hit an end turns audibly on the next call instead of working off a hidden overshoot. Rates count sixteenths of a semitone, the table's resolution.
- The portamento compares the pitch with the target note, whose fraction is zero, which keeps the comparison to one byte in the common case.
- The effect vibrato is a triangle over 64 phases whose offset is computed from the phase (position times depth times two), not accumulated, so it cannot drift and vanishes when a row ends it. It shares the voice's bend with the instrument vibrato: the player adds and removes its offset there instead of summing two offsets on every call. A new note under a running effect vibrato keeps the vibrato's place; that was chosen over a restart because it costs a trigger two bytes less.
- Slides, portamento and vibrato rest on a row's first call, as in ProTracker.
- A note cut shuts the gate; a SID voice has no volume to cut.
- The sample voice refuses every voice effect but `ECx`.
- Effects run for the voices in rising order on both sides, because two delayed notes that claim the filter in one call must settle it the same way.

Cost: the effects add 117 to 182 cycles to the worst call of songs that do not use them (three hard-restart triggers: 2,173, target 2,200). Effect-heavy rows exceed the target and stay under the limit; `Docs/sid-host-playback-parity.md` has the numbers and how the first version's 470 to 580 extra cycles came down. Two new fixtures, `sid-parity-row-effects` and `sid-parity-pitch-effects`, bring the proof to 567 calls and 14,504 writes.

**Demo songs.** Three bundled projects open from File > Open Demo Project, grouped after the OCS ones: Pulse Runner (6581; instruments alone: width sweep, delayed vibrato, filter-swept bass, drums and looping chord sequences on one voice), Glide Path (8580, groove 7+5; one theme through the effect column) and Ring Station (6581; ring modulation, hard sync through a band-pass filter, order repeat, `Fxx` ritardando, `Bxx` jump past the intro). `Studies/SIDDemos` generates them and refuses a song the compiler reports any issue for; `BundledDemoProject.soundTarget` groups the menu. All three match the 6510 player write for write over the whole song in VICE: worst calls 2,251, 2,716 and 2,431 cycles, so every one of them exceeds the 2,200 target somewhere and none reaches the limit. They are the first whole songs through the harness, and their instruments are the seed of the factory library. A fourth, Digi Break (6581), came with the sample voice: sampled kick, snare and hat on channel 4 over bass, lead and chord stabs, and a pattern in which the drums move to a chip voice while the sample voice holds a looped choir tone. Its samples are computed by the generator at the storage rate (`SIDDemoSamples`).

**C64 target check.** `SIDTargetAnalyzer` (PaulincheIO) gives a SID song a report of its own, which the Target Lab popover shows for SID songs and `paulinche check-sid-target` prints: the compile issues, the estimated most expensive player call with its place, the mean and the number of calls over the target, and the memory of player and song data against the 48 KB between `$1000` and the I/O area. The estimate is `SIDCallCostEstimator`, a linear model over work counts per call fitted to 6,891 calls measured in VICE; `Docs/sid-call-cost.md` has the terms, the accuracy and how to renew the fit. The kernel reports four counts with every call for it (sounding, recomputed and bent voices, octave shifts), which mirror the 6510 player's dirty flag; they change no register write. The estimate of a song's worst call lay within 110 cycles of the measurement, also for songs the fit had not seen; the check works with a tolerance of 150, blocks only when the estimate less the tolerance exceeds the limit, and every `make parity` prints the estimate's error. Memory is exact: the data bytes are counted from the generated tables, and the player refuses to assemble beyond the 2,560 bytes reserved for it.

**Sample voice.** Channel 4 plays. The decisions, which answer question 7 of "Remaining implementation questions":

- **Rate and range.** A sample is stored at 8,010 Hz (period 123 cycles) for its root note. Notes reach 36 semitones down and 2 up (period 110, 8,957 Hz). The upper end is a badline matter: a badline holds the CPU for up to 43 cycles, a handler takes up to 55, and the next underflow must not arrive before the handler is done or a value is lost. A first attempt with 7 semitones up (period 82) lost and doubled values in VICE. More range upwards needs a storage rate per sample, not a faster timer; that is left for later.
- **Handler.** Two handlers take turns: `nmi_first` reads a byte and plays its high nibble, `nmi_second` plays the low one, advances the pointer and checks for end and loop. Each switches the vector to the other one, both write 33 cycles after the interrupt, and the read of the CIA's interrupt register, which re-arms the NMI, comes last, so an interrupt that arrives early enters the right handler. They cost 51 and 55 cycles through a RAM vector at `$FFFA` (the exported program runs with `$01 = $35`) and 7 more through the KERNAL's `$0318`, which is the player's default for hosts that keep the ROM. `nmi_end` hands the register back one period after a one-shot's last value.
- **No stable-timing variant.** The values jitter by an instruction's length and by badlines, up to about 50 cycles. At 8 kHz with four bits that is below what the technique resolves; a stable raster would cost a second timer and more cycles per value.
- **Hard-restart gap.** With a sample playing the gap is 300 cycles plus 51 to 55 for every value that falls into it. Parity checks exactly this bound (40 cycles of slack for a badline); the longest measured gap is 618 cycles.
- **Kernel.** `ECx` cuts a sample at call x and `EC0` keeps it from starting; a note with a note off in one cell stops. The kernel's transport carries start and stop, the stream is a function of them: values every period from the call's first cycle on the host, from the player's timer start on the target. The two differ by a constant the parity check does not look at, because it compares values, periods and the restore, not the phase against the frame.
- **Packing** (`SIDSamplePacker`). Windowed-sinc resampling to the storage rate with the tuning folded in; level is output level times default volume; values hang from the master volume so that a silent sample leaves the chip mix where it was; a one-shot fades back to the master volume over its last values so that handing the register back does not click; loops are aligned to bytes and keep an even length near the source's.
- **Host.** `SIDChipRuntime` owns a `SIDSampleStream`: it applies the stream's values between the player's writes on their cycles, turns the player's `$D418` write into the shadow while a sample plays and stops the stream when a program swap changes the samples. The voice's meter shows activity, not level. Mute and solo of channel 4 hold the register at the master volume.
- **Parity.** Trace builds tag a sample's start (its number) and its stop on the unused register `$1D`. `parity.py` splits the stream from the player's writes by these tags and compares both: values, mean period, the restore value, the stretched gap, and the cadence of calls. A value that comes one period late at a loop wrap under a badline is counted (`late_values`), not failed; it happens only on the top two semitones. `worst_cost` is the player's own work with the interrupts taken out (53 cycles per value), so it stays comparable with three-voice songs and with the estimate.
- **Cost and target check.** The player's own work for the sample voice is small: 45 cycles per call, 66 for a row, 85 for a start, 25 for a stop, counted rather than fitted. The interrupts are the real price. The check adds a note with the share of the CPU the sample voice takes while it plays and the longest call as the interrupts stretch it, and reserves 256 bytes more for the player (2,816 instead of 2,560).

Measured (VICE 3.10): `sid-parity-sample-voice` runs 96 calls with 15 samples and 8,763 values, two of them late, worst own cost 2,030 cycles (estimate 1,996), longest call 3,938 cycles, longest gap 618. The eight fixtures together are 663 calls and 16,870 player writes; the three-voice builds are byte for byte what they were. The fourth demo song, Digi Break (6581), plays 180 samples with 212,166 values, none late: worst own cost 2,478 (estimate 2,488), longest call 4,384, about 48 % of the CPU while a sample plays. Through reSIDfp the sampled kit alone renders at an RMS of 0.066 against 0.094 for the full arrangement, and nothing clips.

What this costs a song, and is said in the check and the documentation rather than hidden: the chip voices dip with every sample value, a stock 8580 plays samples very quietly, and a frame holds a player call of up to about 4,400 cycles, which a host program with a tight raster budget has to know.

**Factory library.** `SIDFactoryLibrary` (PaulincheCore, one file per category) holds 50 chip instruments: 7 leads, 7 basses, 6 keys, 5 pads, 7 chord and arpeggio voices, 10 drums and 8 effects. They are plain `SIDInstrument` values written by hand, not files and not extracted from anything; an entry gets a new id on every read and its category's colour. In a SID song the Instruments menu ("Add Factory SID Instrument") and a button next to the instrument list's plus offer them by category; `PaulincheAppModel.addSIDFactoryInstrument` appends through the import command, so the target rule and undo apply. `SIDFactoryLibrary.tourSong()` plays every instrument in a sixteen-row pattern of its own (ring and sync instruments over a carrier on the voice before); `make sid-factory-tour` saves it and runs it through the harness. Measured in VICE 3.10: 4,832 calls, 121,346 writes, write for write, worst call 1,810 cycles (estimate 1,822). Through reSIDfp every instrument sounds and none clips. One finding went into the content: triangle and pulse combined, the usual "hollow" lead, comes out of a 6581 some 10 dB below its neighbours, so the library's hollow lead is a plain square instead.

What the library is not yet: the file-based library browser of the sidebar does not list it (it scans folders for samples and instrument files), and there is no audition from the menu; an instrument is added and then played like any other.

The tour also shows what is left: its 800 rows take 15.5 KB of song data, because patterns are stored one byte per field and cell.

**Pattern packing.** A pattern in the exported song is no longer its cells, sixteen bytes a row. It is the addresses of its rows (low bytes and high bytes in two tables, so a row number indexes both), and a row is stored once for the whole song however often it occurs. A row is a mask byte and the fields of the cells that have any: two bits per voice, an effect half (argument, effect) and a note half (instrument, note), in that order, because the player must know a row's effect before it starts the note. `SIDPatternPacker` (PaulincheIO) writes it; `decode_row` and `sample_cell` in `SIDPlayer.asm` read it. The kernel and the compiled program are untouched: packing is a matter between the data writer and the 6510 player, and the harness proves it, write for write, for all eight fixtures, the four demo songs and the factory tour.

Three other layouts were measured on the five songs before this one was chosen. Row addresses alone (rows unpacked) leave 42 to 84 % of the old size, a dictionary of cells 23 to 35 % but only for songs with at most 255 distinct cells, which the 256 rows of Glide Path already use 103 of; addresses plus masked rows were estimated at 16 to 45 % and have no such limit. As built, the patterns take 17 % (factory tour) to 46 % (Glide Path) of what they took; the table shows all of a song's data, with its frequency tables, instruments and samples.

| Song | Song data before | after |
| --- | ---: | ---: |
| Pulse Runner | 5,009 | 1,872 |
| Glide Path | 4,993 | 2,797 |
| Ring Station | 3,983 | 1,713 |
| Digi Break (1.9 KB of samples) | 7,136 | 4,048 |
| Factory tour (800 rows) | 15,454 | 4,770 |

The decoding got shorter with it, because an empty cell is now two bits instead of four bytes to look at: the worst calls of the fixtures fell by 44 to 84 cycles (three hard-restart triggers 2,126 instead of 2,173, the pitch fixture 2,720 instead of 2,764), only the transport fixture rose by 6. Pulse Runner's worst call is now 2,195, under the target. The call-cost model was fitted again to 11,681 calls (the six fixtures without samples, the three demo songs without samples and the factory tour); its error on a song's worst call lies between 104 cycles too low and 54 too high, as before, and the counted additions of the sample voice were set again from the three songs with samples (55 per call, 55 for a row, 85 for a start, a stop 50 less than a fitted sample-voice cell). `Docs/sid-call-cost.md` and `Docs/sid-host-playback-parity.md` hold the numbers.

A song whose rows all differ grows by two bytes a row against the old layout at worst; no bundled song comes near that.

Phase 8 has nothing open in code. Not done, and the owner's to do: listening to the sample voice and the factory instruments on reSIDfp and in VICE, and clicking through the new menus.

### Phase 9 — optional PSID/.sid writer

Deliverables:

- PSID header/metadata writer around the proven player image.
- Correct init/play addresses, clock/model flags and speed bit semantics.
- Validation in a SID player/emulator.

Only start this after `.prg` parity exists. PSID packaging without a proven player is not progress.

#### Phase 9 outcomes (2026-12-10)

**The file.** `make sid` in an exported project builds `build/song.sid`: the 124-byte version 2 header (`SIDFileHeader`, written by the host as `sid-header.bin`) in front of the C64 image, which `sidfile.asm` (MIT) assembles as a program file, load address and all. One song, frame speed, PAL, the song's chip model; title from the song, cut to 32 Latin-1 characters; author and release are `<?>` until the song model has such fields.

**Two kinds.** A song without samples is a PSID: init at `$1000`, play at `$1003`, nothing but the proven player image. A song with samples is an RSID, because its timer interrupt needs the real machine: the image starts at `$0FA0` with an init that switches the KERNAL out, points the NMI vector at `$FFFA` to the player, takes the frame from a raster interrupt on line `$FB` (the line of `standalone.asm`, clear of badlines) and returns. `SIDTestProjectExporter.sidFileInitAddress` is the one place that address is defined; the Makefile hands it to the assembler.

**Validation.** `make check-sid` plays the file in `vsid` with VICE's register dump and compares the writes with the reference trace, up to 400 player calls: all registers in order for a PSID; all but the volume register for an RSID, where the sample voice owns it and its writes are counted. All eight fixtures, the four demo songs and the factory tour pass (ten PSID, three RSID). Pulse Runner and Digi Break were also rendered with `sidplayfp` (libsidplayfp), the other engine players are built on: both sound, Digi Break from its first bar of sampled drums on.

**Reach.** Target menu "Export SID File…" (builds in the caches through a second `ExportedProjectRunner`, so a playing emulator is left alone, then writes the file where the save panel says) and `make sid-file PROJECT=… [OUTPUT=…]`, which also runs the check. Both need 64tass, as playing in VICE does.

Not done: author and release fields in the song, a start page for players that relocate their driver (the header leaves it open, which the format allows), NTSC, and more than one song per file.

### Phase 10 — HVSC Trace Lab, explicitly optional

Do not start before Phase 8. This is a separate product surface.

Feasibility was surveyed on 2026-12-10; `Docs/sid-hvsc-import-feasibility.md` holds the findings and `Studies/HVSCSurvey` the scripts. In short: whole-song import is out of reach as a general feature, sound import is realistic, and it needed the instrument model to grow first (pulse table or direction and free-run, a filter table per step, a test-bit step flag). Only 19% of the easy tunes fitted the model as it was, 76% once pulse and filter can follow tables. That growth is done; see the outcomes below. A first version captures with `vsid` and needs no 6510 core in the app. Nothing from HVSC ships with the app.

Long-term goal:

- cycle/tick-accurate SID write traces,
- note/gate episode segmentation,
- pitch normalization,
- register-stream loop detection,
- coupling/digi/filter detection,
- dedup and confidence scoring,
- two output kinds:
  - `CapturedSIDPerformance` for faithful raw behavior,
  - normalized editable `SIDInstrument` approximation.

The key expectation management is: HVSC can yield many raw candidates, but not automatically tens of thousands of good playable presets. Driver-aware extraction should be preferred when a known player is recognized; trace-based inference is fallback.

#### Phase 10 groundwork outcomes (2026-12-10): tables, test bit, modulators

Done before the trace lab, because every sound an import yields has to fit the instrument model.

**Tables.** `SIDModulationTable` (PaulincheCore) replaces the pulse triangle sweep and the one linear filter sweep: 1 to 64 segments, each either a set (one call; a filter set brings resonance and mode with the cutoff) or a move (`delta` on each of 1 to 255 calls, 0 holds), an optional loop start, otherwise the last value stays. A value that leaves its range wraps like the register (12 bits, 11 bits). `SIDInstrument.pulseTable` and `SIDFilterProgram.table` are the two uses (`SIDPulseTable`, `SIDFilterTable`). A table rests in the call that starts it.

**Carrying on.** `continuesAcrossNotes` makes a table free-running. Pulse: a trigger keeps width and place when the voice was sounding with the same instrument; the table then advances in the trigger call too. Filter: a claiming trigger keeps cutoff, resonance, mode and place when the last program that ran on the filter was this instrument's, on whichever voice; the table moves only while a note holds the filter and rests in between. Another instrument's program starts everything over.

**Old projects.** `pulseWidthProgram` and `filterProgram.sweep` are still read and become tables that do exactly what the sweeps did (`SIDPulseTable.triangle`, `SIDFilterProgram.sweep`, which the factory instruments and the demo generators use as constructors). Proof: the eight older fixtures, the four demo songs and the factory tour of that time give byte-identical reference traces from their old project files.

**Test bit.** `SIDStepSequence.Step.test` sets bit 3 of the control register for the step. Nothing in the player changed for it. The hard restart writes the test bit as before.

**Ring and sync.** The compiler warns about a ring step without the triangle (`ringWithoutTriangle`), the target check notes a voice that asks for ring or sync while its source voice has never played (`modulationSourceSilent`), and the factory library has three silent modulators: no waveform, gate never open, so only the oscillator runs (`SIDStepSequence.opensGate` is false). They go on the voice before the ring or sync instrument. The tour plays them under Ring Bell.

**Compiled form and player.** Tables are song-wide rows (`SIDCompiledProgram.pulseRows`, `filterRows`): calls (0 sets), a 16-bit value or two's-complement delta, for the filter a parameter byte (resonance in the high nibble, mode in the low), and the next row, 0 ending the table on the rest row. Equal tables share their rows; a song holds 255 rows of each kind at most (`tooManyTableSegments`). The 6510 player reads `ptab_*` and `ftab_*`, an instrument its first row and that row's calls (`ins_pulse_row`, `ins_pulse_calls`, `ins_filter_row`, `ins_filter_calls`) and two flag bits for carrying on. Table code and the carry tests are assembled only for songs that use them (`SONG_PULSE_ROWS`, `SONG_FILTER_ROWS`, `SONG_PULSE_CARRIES`, `SONG_FILTER_CARRIES`).

**Editor.** The Modulation and Filter groups show a table as a curve over its first pass and loop, its length in milliseconds and one row per segment (Move or Set, value fields, the value reached, loop marker), with "Carry on across notes of this instrument" and a "Start From" menu of shapes. The step table has a Test column. Texts in `SID.strings`, both languages. `SIDInstrumentEditorLayoutTests` renders the editor with every table feature into `$TMPDIR/paulinche-sid-editor-qa` for a look without clicking.

**Factory library.** 58 instruments now: Free PWM Lead (a pulse table that carries on), Wobble Bass (a looping filter table that carries on), Long Opening Pad (a filter that opens over four seconds of notes), Vowel Keys (a filter row that changes the mode), Phase Kick (test bit on the first step) and the three modulators.

**Measured (VICE 3.10).** New fixture `sid-parity-tables`; nine fixtures, four demos and the tour match write for write. Songs without tables became cheaper (hard-restart fixture 2,126 to 2,110) because unused parts are not assembled; songs with tables pay 13 cycles per trigger and 34 per filter claim, which lifts Pulse Runner's worst call from 2,195 to 2,271, over the target of 2,200 on 108 calls. The call-cost fit is renewed (12,565 calls, 32 cycles RMS, worst call of a song between 59 too low and 98 too high); `Docs/sid-host-playback-parity.md` and `Docs/sid-call-cost.md` have the numbers. The full player is 2,555 bytes without samples; the target check reserves `$0A80`, plus `$0200` for the sample voice (the old sample reserve of `$0100` disagreed with the assembler's own size check).

**Still outside the model**, from the survey's list: envelope registers that change inside a note (15% of the surveyed tunes) and waveform programs longer than 32 steps (8%). Pattern effects that set pulse width or cutoff from the effect column do not exist either; a table is the only way to move them.

Not done: listening. Every check here is register writes and cycle counts; nobody has heard the five new instruments or the modulators on a 6581.

#### Phase 10 first version: sound import from a register trace (design and outcomes, 2026-12-11)

Scope: the sounds of a tune become `SIDInstrument`s. No song is transcribed.

**Pipeline.** Each stage is a type of its own in PaulincheCore, pure and testable without an emulator; only the recorder (PaulincheIO) runs `vsid`.

1. *Record.* `vsid -sounddev dump` gives every register write with its distance in cycles. The framer puts the writes on a grid of one PAL frame, with the frame boundary in the widest gap, and refuses a tune by measurement instead of by header: writes that fill the whole frame (a second call per frame, another call rate, sample playback) or a second chip.
2. *Segment.* A sound is one voice from a gate edge in the write stream (not in the frame-end state, so a restart inside one call counts) to the next. It keeps the voice's registers and the filter for each frame.
3. *Group.* Sounds with the same envelope whose control and pitch programs agree as far as the shorter one goes are one instrument. Pitch is measured against the note the sound rests on, noise against fixed notes. A tune's own tuning is taken out first.
4. *Fit.* Per group: envelope, step sequence (smallest of hold or loop, with calls per step), pulse table and filter table from the value series (runs of equal change, a loop where the changes repeat), vibrato, and whether pulse or filter restart with a note or carry on. A gate that closes at the same place in every note belongs to the instrument; one that follows the note length is the key.
5. *Play back and compare.* The fitted instruments play the tune's own notes through `SIDPlayerKernel`, at the frames and on the voices where the tune had them, and the kernel's registers are compared with the recording frame by frame. The share of matching frames is the confidence: measured, not estimated, per sound and for the whole tune.

**Result.** A SID project with the instruments, most used first, and one pattern per instrument that plays it at the note and length the tune used. The raw recording stays next to it (`CapturedSIDPerformance` per sound), and the command line renders recording and playback as two audio files for comparison.

**Not in this version.** Tied notes without a gate edge are one sound with a long pitch program. Envelope changes inside a note and slides are measured as mismatches, not modelled. A filter that moves on its own, independent of notes, is not assigned to an instrument.

**Built.** The stages as designed: `SIDTuneRecorder` (PaulincheIO, runs `vsid`), `SIDWriteFramer`, `SIDRegisterCapture`, `SIDTraceSegmenter`, `SIDSoundTraits`, `SIDSoundGrouping`, `SIDSoundFitter`, `SIDReperformance`, `SIDFitScore`, held together by `SIDSoundImport`. `SIDCaptureRenderer` (PaulincheEngine) plays a capture's writes through reSIDfp untouched, for the comparison by ear. Recording 60 seconds of a tune takes about 6 seconds.

**Rules the fit came to**, each because the score asked for it:

- The frame boundary is measured: it lies in the longest stretch of the frame's 19,656 cycles without a write. A tune with less than 6,000 quiet cycles, or with pauses of more than 4,500 cycles between the writes of a frame in more than 5% of the frames, is refused.
- A sound's note is its first tone that is not noise, so two lengths of one sound stay one sound; the instrument is then shifted to the note it rests on.
- Noise counts as fixed notes first. A second pass joins groups that agree once noise is read against the note (`noiseFollowsNote`).
- A closing gate belongs to the instrument only when every note of the sound closes it at the same call although the notes follow each other at different distances, or when it closes within two calls.
- Pulse and filter restart with the note when the first calls agree across the sound's notes, and carry on otherwise; a carried table is fitted to the longest run of notes on one voice.
- Carried pulse that shows no loop in the run is tried as one of two idioms: a counter in the low byte alone (a sawtooth 256 wide), or a triangle between two bounds with calls skipped in step with the song.
- Vibrato is searched once the pitch program has settled: delay, half period from whole periods, and the step that leaves the least error against what the frequency table can give.

**Reach.** `paulinche import-sid-sounds <file.sid> [--song N] [--seconds S] [--output song.paulinche] [--render folder] [--json] [--inspect N]`, `make sid-import-sounds SID=… [OUTPUT=…] [SONG=n] [DURATION=90] [RENDER=folder]`, and File > Import Sounds from SID File… in the app, which records off the main thread and opens the result as a new C64 song after the usual question about unsaved changes. The command prints the measured share per sound and part; `--inspect` puts one sound next to its playback call by call.

**Measured on the kernel's own instruments.** Each of the 55 factory instruments that open the gate, played as five notes of different pitch and length, comes back as one sound whose playback matches the recording in every compared call.

**Measured on HVSC #83** (`Studies/HVSCSurvey/soundimport.py`, 200 files drawn at random from the whole collection, seed 1, first song, 60 seconds each): 162 imported, 38 refused as not one call per frame (19%: multispeed, 60 Hz, samples, RSID timing), none failed. A tune yields 12 sounds at the median, 79 at most.

| Part | Calls that match | Median tune | Tunes at 80% or more | Tunes at 95% or more |
| --- | --- | --- | --- | --- |
| All registers | 69.9% | 73.3% | 37% | 7% |
| Voice registers (all but the filter) | 76.6% | 80.6% | 51% | 14% |
| Control (waveform, gate, ring, sync, test) | 99.7% | 100% | 99% | 98% |
| Envelope | 98.0% | 100% | 97% | 92% |
| Pitch (within an eighth of a semitone) | 82.9% | 86.6% | 65% | 27% |
| Pulse width | 88.2% | 98.9% | 82% | 62% |
| Filter (125 tunes use it) | 67.7% | 83.1% | 53% | 35% |

A call matches when control and envelope are equal and pitch, pulse width and cutoff lie within a small tolerance (32 pitch units, 256 for noise; 16 for width and cutoff). The comparison plays without hard restart.

**What the numbers say about the model.**

- Segmentation, grouping, waveform programs and envelopes work. The survey's fear that envelope registers changing inside a note would cost much (15% of tunes) does not show: 2% of the calls. A per-step envelope stays unbuilt.
- Pitch is the largest loss. 65% of its mismatches are less than half a semitone off: instruments detuned against each other, slides and vibratos that add to the frequency instead of the pitch. The rest are notes read wrongly, mostly where a tie or a slide starts a sound away from its note.
- The filter splits the tunes: for half of them it is right in more than 83% of the calls, for a tenth in less than 17%. The losses are filters that run on their own across the whole tune, independent of notes and instruments, which no instrument can own.
- Pulse width is good for most tunes and bad for a few, where one counter per voice runs across all instruments of that voice.

**Candidates for model growth**, in the order the measurements suggest: a fine tune per instrument; a slide segment in the step sequence, or a pitch table like the two others; a filter movement owned by the song instead of an instrument; a pulse counter owned by the voice. None is decided.

**Not done.** Nobody has listened to an import next to its recording; every number here is registers. The lab view in the app (the sound list with scores, the raw sound and the fitted one side by side) did not exist at this point: the app imported and opened the song. It was built on 2026-12-11, see below. Ties, second songs of a file beyond `--song`, NTSC tunes and everything the framer refuses are open. The menu command was built and not clicked.

#### Phase 10 model growth: fine tune per instrument (2026-12-11)

**Asked before building.** `SIDPitchStudy` (in the `--json` output of `import-sid-sounds`, summed up by the survey script) counts how many pitched calls one constant per instrument would bring in tune. On the sample above: 78.8% in tune as imported, 84.2% with the best offset in pitch per instrument, 83.4% with the best offset added to the frequency register, 84.3% with one per instrument and voice. So the constant is one of pitch and belongs to the instrument, and it is worth about a quarter of the pitch misses, not all of them.

**Model.** `SIDInstrument.fineTune`, in 1/256 semitone, half a semitone either way (`fineTuneRange`). It moves everything the instrument plays, fixed-pitch steps included, and the vibrato swings around it. Projects stored before have none and load untuned.

**Kernel and player.** The fine tune is where the bend of a note starts: a trigger loads it into what the vibrato moves (`vibratoOffset`, `v_vib` in the player, on top of an effect vibrato that runs on). Nothing else changed, so no later call pays for it. The player assembles the addition and the song carries `ins_tune_lo`/`ins_tune_hi` only when an instrument is tuned (`SONG_FINE_TUNES`). A live edit moves a running vibrato with its centre.

**Measured (VICE 3.10).** New fixture `sid-parity-fine-tune`; ten fixtures, four demos and the tour match write for write, and everything but the new fixture costs exactly the cycles it cost before. A tuned trigger costs 10 cycles more, and tuned notes take the general way through the frequency lookup, as a note under a vibrato does: the fixture's worst call, three tuned triggers at once, is 2,516 cycles. The call-cost fit is renewed with the fixture (12,693 calls, 33 cycles RMS, worst call of a song between 61 too low and 98 too high); a tuned instrument got no term of its own, its notes count as bent voices.

**Editor.** A Fine Tune row in the Oscillator card, in steps of a sixteenth of a semitone, which is what the frequency table can give, shown in cents.

**Import.** `SIDSoundFitter.fineTune(of:in:)`, two steps: the stretch of offsets that holds the most held calls in tune says roughly where the tuning is, and inside it the offset most calls rest on is taken exactly, unless that would lose calls the rough one kept (sounds of two tunings in one group). The vibrato is then fitted around it. Three other rules were measured and dropped: the median of resting tones (85.1% pitch), the most frequent offset alone (84.9%), and resting tones only with the closest among equals (83.7%). A tune's own tuning is taken out before: an instrument that is alone in a tune and off the note is a tune with a tuning of its own.

| Part | Calls that match | before | Median tune | before |
| --- | --- | --- | --- | --- |
| All registers | 72.1% | 69.9% | 75.2% | 73.3% |
| Voice registers | 79.0% | 76.6% | 83.9% | 80.6% |
| Pitch | 85.7% | 82.9% | 89.1% | 86.6% |

Tunes with 95% or more of all registers: 10% (7%). The other parts did not move.

**What it leaves.** 53% of the remaining pitch misses are still less than half a semitone off: slides and vibratos that add to the frequency. A slide segment or a pitch table is the next candidate. Two limits of the fit: an instrument tuned so far that its vibrato crosses the quarter tone reads as two notes and gets no vibrato, and a group that holds sounds of two tunings gets the offset between them instead of being split in two instruments.

**Not done.** Listening: nobody has heard a tuned instrument on either chip. No factory instrument uses the fine tune.

#### Phase 10: the Sound Lab in the app (2026-12-11)

**What it is.** File > Import Sounds from SID File no longer opens a song. A song that is not a C64 song is closed first through the ordinary unsaved-changes decision, leaving an empty C64 song; cancelling that decision means no recording starts. The lab window opens as soon as the recording starts and covers its old or empty content with the progress. What the import finds does not touch the open C64 song until one of the lab's two commands is used.

- The head shows title and credits of the tune, what was recorded (sounds, seconds, subtune, chip), the share of calls for the voice registers and with the filter, the parts, and the import's remarks in words. "Record Again" repeats the recording with another subtune or length (30, 60, 90 or 180 s).
- "Compare the Whole Tune" renders the recording and `SIDSoundImport.playback()` and offers both to the ear.
- Each sound is a row: a checkbox, how the tune uses it (notes, most frequent note, how long held), the share of its voice registers, the parts, and two strips, "Recording" and "Instrument".
- The foot sorts (most used, best match, worst match), chooses all or none, and holds the two commands: "Open as New C64 Song" (the chosen sounds, one pattern each) and "Add to Song" (the chosen sounds as instruments with ids of their own into the open C64 song, one undo step; disabled for an Amiga song).

**How a sound is made audible.** `SIDSoundAudition` (Core) makes two captures: the tune's example alone on the chip (its voice's registers, the filter and the voice's routing as captured, the song's master volume), and the fitted instrument playing the example's note for as long as the tune held it, through the kernel, without hard restart, as the import compares. `SIDSoundImport.Sound.exampleNote` is new for this. `SIDSoundAuditionRenderer` (Engine) renders both through reSIDfp at 44.1 kHz and cuts them to one length.

**The lead.** Writing `$D418` moves the chip's resting level, which is heard as a thump. Both captures therefore start with `SIDSoundAudition.leadCalls` = 32 calls of rest (0.64 s) which the renderer cuts off. Measured by rendering a lone `$D418` write for both chips: the 8580 at full volume is the slowest (a step of 0.47 of full scale, back at the noise floor on call 31), the 6581 is back on call 25 for the volume alone and on call 29 with all mode bits. The renderer cuts the lead as its share of what was rendered, because the resampler yields about 0.02% more samples than the calls nominally last.

**How it is played.** The session wraps each side in a `SampleInstrument`, and an `InstrumentAuditionEngine` of its own (`sidSoundLabEngine`) plays it at the output scale of SID song playback, with the app's ordinary preview state for the playhead. The ordinary preview engine would play it 7 to 12 dB quieter than the song the sounds end up in. Renders run off the main actor, one at a time, when a row appears; the whole tune only on its button.

**What a sound alone cannot repeat**, and the row says so (`SIDSoundAudition.limits(of:)`):

- Ring modulation and sync take their partner from the voice before, which is silent in an audition. Both sides then sound unlike the tune.
- A table that carries on across notes is, in the tune, wherever earlier notes left it; alone it starts at its head. Measured on the factory round trip: Free PWM Lead matches the pulse width on 1 of 130 calls of its audition, Wobble Bass the filter on 11 of 130, Long Opening Pad on 0 of 130, while the scores of all three are 100%, rightly, because the score compares inside the tune.
- Not said in the row, but true: the voice starts from rest, not from the note the tune played before; and the recording keeps the tune's tuning while the instrument is at 440 Hz (the head names the difference in cents).

**Found by the first real tune and fixed.** In a tune that filters no voice, the import left the song's idle filter at the default (low-pass on), while the tune had no mode bit set. No register score sees that, because an unrouted voice's filter is not compared, but the 6581 plays quieter with a mode on: the recording peaked at 0.289 and the instrument at 0.235 on every sound of the first tune tried (1.8 dB). The import now takes the setting the tune rests on when no voice is ever filtered (`filterUse`); after it both sides peak at 0.257. Tunes with a filtered voice are untouched, and so is every score.

**Checks.**

- `SIDSoundAuditionTests` (9, Core) over every sounding factory instrument and two starter drums: the recorded capture repeats the example after the lead, both sides rest through the lead and open the gate after it, the fitted side repeats the recorded one over the calls the import compares, release and note are the tune's, no hard restart, an instrument that does not compile leaves the recorded side alone, an example held to its end is not released, and the limits name the right instruments.
- `SIDSoundAuditionRendererTests` (4, Engine): both sides as long as the example, no step of the volume register at the start (fails with a lead of 16 calls on the 8580), no fitted side without a compiled instrument, tune and import equally long.
- `SIDSoundLabTests` (13, App) on a session built from a tune the kernel played: the song holds the chosen sounds only, the orders lose no sound in both directions with handmade scores, a sound is rendered once, the chosen sounds join a C64 song as one undo step, an Amiga song takes none, a song too full takes none and the lab says why, the import context replaces an unedited Amiga song with a C64 song and keeps a C64 song open, the lab preview has a state of its own, a cancelled tune render does not deliver, and the window, its rows and its recording overlay are drawn in both appearances into `$TMPDIR/paulinche-sid-lab-qa` (looked at).
- `SIDStringsKeyTests` (2, App): every literal key asked of `SIDStrings.text` exists in the English and German tables, interpolations read as the runtime builds them.
- A throwaway live app-model import of Commando (not in the repository, 30 s, about 4 s wall time) went from an unedited Amiga song into an empty C64 song, exposed the import as running before the emulator task finished and delivered a lab session.
- `SIDSoundImportTests` (11) with a new case for the resting filter.
- Four real tunes from a local HVSC copy through recording, import, session and renderer in a throwaway test that is not in the repository (20 to 37 sounds each): every sound got both sides, equally long; a sound renders in about 0.2 s and a 90 s tune in 6 to 11 s in a debug build. A fifth tune was refused by the framer (not one call per frame), as it should be.

**Review corrections.** The lab engine is silent when the window closes, a keybed audition or a preview elsewhere cannot leave it sounding without a playhead, and lab strips use a preview state of their own. A failed recording, add or play is named in the lab itself. "Add to Song" compiles the grown song first, so it cannot report success after passing a player limit. The whole tune renders beside the row renders, starts at most once, and cancellation stops it between its two sides. Rows in flight cannot be rendered twice; a failed row render becomes a label instead of an endless spinner. Already clamped rendered frames keep their array storage in `SampleInstrument`, so wrapping a 180 s comparison does not copy its two 8-million-sample buffers only to clamp them. `SIDCaptureRenderer` reserves the small resampler overshoot instead of relying on array growth. OCS golden PCM was unchanged before and after the shared sample-model change.

**Commando and Rambo as real test tunes.** All 42 subtunes of the original HVSC `Commando.sid` (19) and `Rambo_First_Blood_Part_II.sid` (23) are frame-locked and importable; their raw register streams have no volume-digi writes at all (the volume nibble never changes, at most three writes to `$D418` in a frame). The sample versions are other files: the Commando subtunes and sample-only subtunes of `Wize_Mixes.sid` (5 to 8) and Arkanoid's title tune are refused by the framer, and `Rambo_Loader-The_Boring_Remix.sid` is accepted for a 30 s prefix but already refused at 60 s, when its sample section has begun. At laboratory lengths: Rambo tune 1 in 180 s gives 38 sounds, 92% of the voice registers, and rendered sides of equal length with RMS 0.130 against 0.131; Commando tune 1 in 180 s gives 34 sounds and 42%, with pitch at 87% but pulse width at 36%, and RMS 0.143 against 0.105. Rambo tune 1 is therefore the positive listening case, Commando tune 1 the stress case for free-running pulse-width movement. Both main tunes are longer than the laboratory's 180 s maximum (3:55 and 3:36), so even that recording is not the whole tune.

**Not done.** Nobody has listened: the levels and lengths of the two sides are measured, their sound is not judged. The window was not operated in the running app: the import through the open panel, the play buttons, Record Again and the two commands are covered by tests of the model and by rendered images, not by clicks. The whole-tune render blocks nothing but takes seconds and shows only a progress line. A 180 s tune holds two buffers of 8 million samples while its session lives. The survey (`Studies/HVSCSurvey/soundimport.py`) was not run again for the resting filter, because the change cannot reach a score.

#### Pitch-gesture analysis: Crazy Comets (2026-12-11)

**Question.** Rob Hubbard's HVSC `MUSICIANS/H/Hubbard_Rob/Crazy_Comets.sid`, first subtune, shows two suspected import failures by ear: long sweeps seem cut short, and legato/glide passages are imported as more notes than the musical phrase suggests. The measurement below used a nominal 180 s recording of tune 1: 9,176 player calls, 2,367 gate-onset performances and therefore 2,367 re-performance notes, 34 instruments. The aggregate register repeat is 59%; control and envelope are at 99%, pitch at 83%, pulse width at 42%. The pulse-width loss is a separate problem and is not explained by the pitch analysis here.

**Long sweeps are really truncated.** Many long, low-scoring sounds end in exact `32x1` step programs. That is the silent fallback of `SIDSeriesShape.stepProgram`: when no exact repeating program fits in the 32-step limit, the first 32 frame states are kept and the rest is dropped. `--inspect 21` shows the result directly: after about call 32 the re-performance rests on fixed pitch values while the recorded pitch movement continues for most of the note's roughly 93 held calls. At PAL rate 32 calls are only about 0.64 s; 93 calls are nearly 1.9 s. The audible impression that the sweep stops early is therefore a real model truncation, not a rendering artefact.

**Some glides are simple performance gestures.** Around capture frame 4130 the frequency register decreases by exactly 24 per call for 24 calls, then jumps to the settled note, after which vibrato continues. Around frame 4226 the same voice stays flat for 25 calls, then increases by exactly 32 per call for 24 calls before settling. Around frame 7298 voice 3 rises from about MIDI 33 to MIDI 46.8 over roughly 70 calls. These are directed slides/portamenti, not instrumental semitone sequences. `SIDStepSequence` can only represent whole-semitone steps, so even unlimited steps would turn a continuous glide into a staircase. The compiled effects already have the more appropriate domain: slide and portamento rates in sixteenths of a semitone. Note also that the original player movement is often linear in the frequency register, while the target effects are linear in pitch; a faithful portamento model may sound close but will not always be bit-identical.

**The big Crazy Comets sweeps are often pitch-multiplexed.** In the recurring long sounds starting around frames 482, 866, 2,114 and 3,746 the player alternates pitch every frame on one hardware voice. One parity layer is a long descending sweep; the other is a short cycling arpeggio or ornament. At frame 866, for example, one layer descends from about MIDI 86 to MIDI 70.6 over approximately 90 calls while the other cycles around 86/86.5/86.75/86.25. This is not a single monophonic pitch contour. Copying the raw alternation into more steps would only memorise one musical occurrence; it would neither compactly represent the idiom nor make a reusable instrument.

**Legato is real, but gate proximity alone is not proof.** Every gate opening currently becomes a re-performance note; there is no articulation on `SIDReperformance.Note`. Of the 2,364 consecutive same-voice onset pairs in the capture, 936 have exactly three calls with the gate closed before the next onset. In 902 of those transitions the following envelope has attack 0, so a physical retrigger is nearly seamless. Yet Hubbard also uses attack 0 for ordinary articulated melodic notes. Blindly merging all such pairs would destroy rhythm and phrasing. A legato candidate additionally needs pitch evidence: directed movement toward the next target, continuation of a glide across the boundary, or a recurring equivalent gesture.

**Conclusion.** The two symptoms are one modelling boundary, not two isolated bugs. The importer currently uses one gate-onset segmentation for two different jobs:

- sound extraction, where a gate opening rightly marks a new envelope/timbre program;
- musical re-performance, where pitch targets and articulation define the phrase.

The model should separate these jobs. Slides, portamenti and legato retargets belong in performance articulation; instrument step programs should contain reusable timbre and fixed pitch idioms after performance movement has been recognised. Multiplexed sweeps are a third case: they are part of the sound design, but need a compact pitch-automation representation rather than a longer raw step list.

**Rejected shortcuts.**

- Do not merely raise `SIDStepSequence.stepCountRange`. It costs three bytes per step per instrument in exported data, keeps semitone quantisation, bakes one-off melodic gestures into instruments, and still cannot express the alternating pitch layers.
- Do not merge every short-gap attack-0 transition. That would turn articulated melodies into a single highly specific gesture and destroy instrument reuse.
- Do not jump straight to a full pitch-table player feature before the gesture measurements exist; first establish which cases are simple performance slides and which are repeated instrument idioms.

**Suggested order of work.**

1. Build a measurement pass that classifies each performance or boundary as constant pitch, frequency-linear slide, pitch-linear slide, vibrato, arpeggio, multiplexed alternating pitch, or a conservative legato candidate. Surface truncated/inexact pitch programs as import remarks instead of leaving them silent.
2. Extend the re-performance model with articulation (`slideUp`, `slideDown`, `portamento`, `legato` targets/rates as appropriate) and use it for the comparison path. The kernel already knows these effects for row streams; the host-cell path needs deliberate wiring rather than a new target-player concept.
3. Remove recognised performance pitch movement from instrument fitting, so reusable instruments no longer absorb a phrase-specific glide.
4. Measure the result on Crazy Comets, Commando and Rambo. Only then decide whether the remaining repeated multiplexed sweeps justify a compact instrument-level pitch table/curve in the compiler and 6510 player.

This analysis changes no code. It is recorded so the next implementation step starts from measured cases rather than from the attractive but misleading fixes of a larger step cap or blanket note merging.

#### Pitch-gesture groundwork and conservative separation (2026-12-11)

Implemented the first measurement and comparison slice of the order above.

- `SIDPitchGestureStudy` reports per-onset observations and local linear sections, in frequency-register units and pitch units, plus evidence for alternating layers, arpeggio, vibrato or steady pitch. Noise and unpitched sections are excluded from pitch fits; a pitched section after a noise attack is still measured. These are measurements, not inferred original instrument IDs. Short or unsupported episodes remain unresolved. Exact frequency ramps are found before approximate pitch ramps, so an approximate fit across a hold/ramp boundary cannot hide an exact ramp.
- `SIDSeriesShape.StepProgram.isExact` now reaches the imported sound as `hasTruncatedSequence`, the import remarks and the lab hints. An exact 32-step loop is not a truncation. No step limit was raised.
- `SIDReperformance.Note.pitchSlides` holds finite, row-independent slides. Their signed rates use the existing `1xx`/`2xx` unit (1/16 semitone per call). The kernel's host-only `slideHostPitch` uses the same clamped arithmetic as those effects, but moves on the explicitly scheduled call even when the audition program is on row call zero. A release or later onset stops an overlong gesture. No gate events are merged. Notes saved without the optional field still decode.
- `SIDPerformancePitchFit` removes only a whole held note's representable hold/ramp/hold movement before traits and grouping. It requires a steady held example of the same envelope, control and routing in the capture; noise, waveform changes, multiplexing and an unrepresentable residual stay untouched. It subtracts the curve the player can actually execute, not the original curve to make a score look better. Repeated instrument glides without the steady counterexample are not stripped.
- The instrument score stays `score`, measured with slides removed from the re-performance. `performanceScore` measures the instruments plus recognised articulation. The bare instrument audition stays bare; an explicit `includesPerformanceSlides` comparison plays the articulated example. The CLI listening report adds a C player only when that example has a recognised slide, and saves its WAV separately.
- `import-sid-sounds --json` includes the observations, counts of truncated sequences and slide-bearing notes, and `literalPitchScore`/`literalPitchSounds`: the baseline fitted to the *same* recording without the new separation. `--literal-pitch` disables separation. The standalone HTML/WAV report is `--report DIR`; keep each run outside the repository in a separate directory. Nothing from HVSC is added to tests or bundled resources.

Validation uses kernel-generated captures: independent upward/downward slides, delayed movement, row-zero scheduling, a later onset, legacy note decoding, conservative grouping, a noise attack followed by a ramp, alternating pitch layers, exact 32-step loops versus a truncated prefix, and attack-0 notes separated by three calls that must not become legato. All sounding factory instruments must still round-trip as one instrument with every compared call matching. The 6510 player/data format is unchanged: host-only articulation is not a new export feature. Existing SID parity fixtures, including display and sample builds, still match write for write; OCS PCM goldens are unchanged.

The first three 180-second local checks (Crazy Comets, Commando, Rambo, subtune 1) did not accept a slide under these rules. Crazy Comets remains 34 sounds, Commando 34, Rambo 38. Their instrument and performance scores remain the baseline scores. Truncated sequences are now visible: 13, 6 and 6 respectively. This is diagnostic progress, not an audible improvement, and does not justify another listening round. It is not a renewed 200-tune survey.

For Crazy Comets the measurement finds the frequency ramp at onset 4130 (local calls 0 through 23, -24 register units/call), the delayed ramp at onset 4226 (calls 24 through 47, +32), and voice 3's long ramp at onset 7298 (calls 24 through 92, +16). It identifies 12 alternating-pitch episodes. The simple separator deliberately does not convert those cases into a constant-rate pitch slide: several combine a waveform/noise attack, a frequency-domain ramp or a jump to a later pitch target. The long alternating sweeps remain cut short by the instrument model. Next work must measure a compact representation for these remaining curves/layers; making the conservative classifier more permissive or declaring notes legato is not a substitute. Instrument-family UI/deduplication (including the distinct waveform/sync variants 02 and 04) remains deferred.

#### Compact pitch-curve listening study (2026-12-11)

Implemented a deliberately transient experiment before extending the instrument
model, compiler or 6510 player. `SIDPitchCurve` compares 1, 2, 4 and 8
round-robin phases. Each phase has signed 16-bit pitch offsets and rates in
1/256 semitone, 1...255 calls per segment, and an optional segment loop. A
bounded fit keeps at most 16 pitch units of error before the existing
frequency lookup. The proposal is limited to 64 segments total. It chooses
the smallest candidate payload, and the audition prototype requires at least
20% less pitch data than raw 16-bit values for the same example.

The longer Crazy Comets sweeps need more than two smooth lanes: the falling
lane also has periodic small variants. Eight phases expose those variants
without storing every call. This is measured structure, not a claim about
Hubbard's original instrument format. No raw tune values belong in this code.

`SIDPitchCurvePrototype` fits the full example's control/gate/noise sequence
independently using the existing 32-step program. It refuses a candidate if
that control program still truncates. It removes relative pitch, fine tune
and vibrato from this temporary instrument so the curve supplies them once;
absolute noise steps retain their fixed pitch. `offsetHostPitch` supplies a
one-call relative offset to the existing kernel. Offline re-performance
expands curves before rendering, continues them through release and stops
them at the next onset. There is no third player and no DSP path of its own.
The curve is not a persisted note field or SIDInstrument property.

`import-sid-sounds ... --report DIR --pitch-prototype` adds labelled C audio
only for eligible sounds. A and B remain the original isolated capture and
the actual imported instrument. The report overlays C's frequency curve,
keeps equal lead/length and output scale, and records the temporary instrument,
curve and measurements in manifest version 2. C is never saved into the
project or exported. ADSR changes inside an example are now explicitly named
as a remaining audition limitation: perfect pitch does not reconstruct the
envelope changes or missing sync/ring neighbours.

Local checks use the same three 180-second, subtune-1 recordings as the prior
measurement. Actual import scores and sound counts are unchanged. Prototype
scores below count pitch only during held calls. The example is the learning
material, so its score alone is not evidence of reuse. Other occurrences use
the same curve and control program with their respective note, without refit.

| Tune | Eligible examples | Example pitch | Other occurrences | Other-occurrence pitch | Proposed pitch payload / raw pitch |
| --- | ---: | ---: | ---: | ---: | ---: |
| Crazy Comets | 10 | 978/978 | 50 | 1929/1929 | 1176 / 2248 bytes |
| Commando | 6 | 630/630 | 5 | 157/177 | 268 / 1260 bytes |
| Rambo | 4 | 382/382 | 0 | not measured | 222 / 964 bytes |

Crazy Comets sounds 21 and 22 each reach 93/93 example calls and 279/279 calls
across three other occurrences. Their eight-phase payload estimates are
147 and 167 bytes versus 234 bytes of raw pitch each. Sound 24 covers a
189-call held sweep and also matches its two other occurrences. The report
opens on sound 21. These are useful listening candidates, not a new export
feature. Commando's misses on reuse and Rambo's absent repeated examples
prevent treating the construction as a universally reusable instrument fit.
This remains a three-tune check, not a renewed HVSC survey.

The byte estimates include phase headers and pitch segments only, not control
steps, player code, working state or target cycles. Relative pitch lookup and
phase selection would need a new measured target contract. The evidence now
supports exploring that contract for repeated sweeps, after this A/B/C listening
round; it does not justify increasing the ordinary step cap or installing all
learning-example curves automatically. Before implementation, compare the
eight-phase cost with a frequency-domain ramp plus ornament representation,
measure the chosen 6510 routine under the existing cycle budgets, and cover
transposition, phase reset, release, loops and absolute steps in VICE parity.

Validation: eight synthetic curve tests, the engine comparison on both SID
models, factory round-trip, host-cell/effect/import/audition regression tests
and unchanged OCS offline/realtime PCM goldens (63 focused tests in total).
The complete SID parity fixture set and both showcase runs still match
write for write, with unchanged target cycle counts. The target assembly,
song ABI and OCS engine were not changed.

#### Listening correction: static release tail (2026-12-11)

The first listening round exposed a gap that the held-call pitch score cannot
detect. On Crazy Comets 21, the captured tune briefly clears both envelope
registers at release and then restores them. The initial prototype preserved
the long fixed instrument release instead: after the pitch returned to its
resting value, C kept that tone audible while A died away. The 100% held-call
pitch score was insufficient evidence for the complete audible duration.

The offline prototype now also keeps sparse `SIDEnvelopeChange` states from
the example. Re-performance expands them before rendering and the kernel
accepts a one-call envelope override, cleared after each call. Later notes
and other voices retain their own envelopes. This is a separate, explicitly
experimental component of C, not a change to the actual imported instrument,
persisted song, exported format or target player. The report labels the
additional envelope reconstruction. Its proposed pitch byte counts still
exclude envelope data. A synthetic release-clear/restore fixture checks the
registers over the complete example and compares the rendered tail energy
of A, B and C on both SID models, rather than only testing held pitch.

Verified on a fresh Crazy Comets report: sound 21 retains the same 2.33467 s
duration on A and C. RMS over the final 0.1 s is 0.004397 on A and 0.004399 on
C (previous C approximately 0.078). The actual import score is unchanged.
Sixteen focused core/engine/OCS tests pass, as do all twelve SID parity runs.
The original pitch-only report remains available separately for comparison.

#### Glide separation candidate: Crazy Comets 12 (2026-12-11)

The listener identifies two musical notes inside the example starting at
call 4130. The capture supports separating their performance from the sound:
G5/MIDI 79 begins the episode, calls 0...23 reduce frequency by 24 register
units per call (about 0.73 semitone total), and call 24 changes to F5/MIDI 77.
Gate, waveform, ADSR and routing do not retrigger at that change. The following
held section has a repeating small pitch modulation rather than a steady
register value. The same envelope/control family also occurs on short held
notes and on the corresponding upward phrase. This is stronger evidence for
a reusable timbre with performance articulation than for separate instruments
containing the two whole phrases.

Existing target effects can express a useful approximation without adding a
pitch-curve instrument: `201` at speed 2 moves only on alternate calls, then
the second note uses `L00` to change pitch without restarting the envelope or
sequence. Analytical comparison of that half-rate slide against the first
24 captured pitches gives a maximum difference of about 3.13 cents before
frequency lookup. Applying the minimum slide rate on every call is too fast
(about 70.63 cents maximum difference). One continuous `3xx` portamento from
G5 to F5 would remove the original's later jump and is a musical alternative,
not an exact transcription. These figures are an offline pitch comparison,
not a new kernel fixture or an exported tune.

Next import work should represent the internal note boundary and the slow
slide as performance events before grouping. Retain the reusable waveform,
ADSR/attack and pulse behaviour in the instrument; do not literally discard
its attack just because the listening example is taken from the held phase.
Decide from other occurrences whether the later pitch modulation is intrinsic
to that instrument or an explicitly enabled performance vibrato. Keep the
original gate onset, use a legato pitch event at the internal boundary, and
compare both notes and the held tail separately. This should not be solved
by storing this entire phrase as another pitch-curve instrument. The existing
conservative separator intentionally does not handle this mixed glide/jump/
modulation episode yet; no import grouping changed in this analysis.

#### Glide and internal legato separation implemented (2026-12-11)

`SIDReperformance.Note.legatoNotes` now represents an internal pitched note
without another gate opening. `PitchSlide.stride` optionally spaces its
increments by 1...16 calls; omitted fields retain the previous behaviour.
The host sends ordinary legato cells through the existing kernel decoder.
Slides stop at release, the next onset or a later internal note. No new
target effect, kernel pitch arithmetic, song ABI or ASM code was introduced.
A synthetic pattern proves that alternate-call slides followed by an internal
legato note match native speed-2 `201` rows and `L00`, register for register.

The conservative separator additionally accepts one directed glide followed
by one note jump and a held tail. It requires the existing steady timbre
counterexample, unchanged control/ADSR/routing, at least 12 prefix calls and
16 held tail calls, a near-semitone target and a small bounded tail ornament.
It compares executable slide strides 1, 2 and 4 and subtracts the chosen
schedule and legato displacement before grouping. Multiplexed/noise/changing
control episodes remain outside this rule. The tail's remaining modulation
is retained as fitting input, not silently deleted. Bare-instrument scores
remove both slides and internal notes; performance scores include both.

On the three 180-second local checks: Crazy Comets becomes 33 instruments
(previously 34), with two new internal notes at local call 24 on the examples
starting at 4130 and 4514. The former sound 12 is now part of sound 11, a
single held relative-pitch step with its waveform/envelope/pulse fit. Total
performance pitch matches rise from 15418 to 15442 of 18438; the bare score
is 15338 because the instrument no longer contains that phrase. Commando
has one accepted event and rises from 13694 to 13704 performance pitch
matches of 15675; Rambo accepts none and stays 12857 of 13461. These are
three-tune checks, not a renewed HVSC survey or proof of original musical
instrument identities.

The small modulation after Crazy Comets' second note is still not fitted
correctly by the common instrument: the C audition is an articulation
milestone, not a complete reconstruction. The report names this residual
error and counts its held-tail pitch matches. Next work should measure the
delayed modulation jointly with tuning against steady and long examples,
and decide whether it belongs to the timbre or performance. Do not repair
it by restoring the entire glide phrase to the instrument. The upward
hold/ramp/jump phrase also remains outside this deliberately narrow rule.

Validation: 60 focused tests (factory round-trip, synthetic recognition and
rejection, legacy decoding, native-effect equivalence, release/onset takeover,
audition, host/effect regressions and OCS PCM goldens); all twelve existing
SID parity runs pass. The app was rebuilt and restarted for import testing.

#### Held-tail pitch ornament separated (2026-12-11)

The modulation following the internal note is not a fixed attack delay:
Crazy Comets' downward phrase enables it at local call 24, the upward phrase
at 48, and another held note of the same envelope/control family already
modulates near its start. The present evidence supports keeping its enabling
and phase with the performance rather than installing a fixed vibrato delay
in the shared instrument.

After an accepted glide/internal-note split, the separator now tests the
held tail for a bounded periodic pitch motif: 2...16 calls per period, at
least three observed periods, at most eight prefix calls, offsets within
half a semitone, at least an eighth-semitone span, and at most 16 pitch units
of error after rounding to the existing 1/16-semitone slide resolution.
It expands the motif to finite existing `PitchSlide` runs, combining adjacent
equal rates. Those runs are subtracted before grouping and executed through
the existing slide arithmetic. This introduces no new instrument property,
target format, oscillator path or assembly routine. It is not raw frequency
register replay. Unrelated held vibrato, inadequate repetition and the upward
hold/ramp/jump case remain outside this rule.

For the former Crazy Comets 12 (now sound 11), C now matches 69/69 held-tail
pitch calls after the second note, up from 33/69, and preserves both the
glide and gate-continuous internal note. The same rule handles its repeated
occurrence. Total performance pitch matches rise from 15442 to 15514/18438;
the common instrument's pitch program is still a single held step. Its group
score is 337/369, so this is not a claim that every occurrence in the family
is fully reconstructed. Pulse-table phase and the upward phrase remain
separate work. Commando and Rambo scores are unchanged from the preceding
legato step. Each report revision remains outside the repository.

Synthetic validation checks a different periodic motif over its full held
duration, requires three repetitions, preserves the single instrument and
the absence of instrument vibrato, and compares every reconstructed tail
frequency through the kernel. Existing factory, import, audition, effect
and OCS PCM checks remain unchanged. The target player and ABI are unchanged.

#### Delayed upward articulation and pulse-table selection (2026-12-11)

The glide/jump recognizer now searches for the first movement after an
initial hold and tries strides 1 through 4 (including 3). The entire prefix
must still agree with the executable hold/slide within the existing pitch
tolerance; the steady-timbre counterexample, single jump and bounded tail
requirements remain. Crazy Comets' onsets 4226 and 4610 now become a delayed
upward slide followed by a gate-continuous internal note at local call 48.
The periodic held-tail rule applies afterwards. All four articulated
occurrences now share sound 11 with the steady timbre: 32 instruments total,
compared with 33 before this step and 34 before articulation separation.

Pulse fitting now compares a compact note-restarting table against the
continuing candidate when a cross-note run reaches the 64-segment limit
without a loop. The local candidate must reproduce the complete longest
example exactly using the existing table representation. It replaces the
continuing table only if kernel re-performance improves held pulse matches
across every group member, including intervening instruments that reset the
carrying state. There is no new table format, per-note pulse register replay,
phase override, kernel feature or target-player change.

For sound 11 the previous non-looping 64-row table is replaced by a 32-row
run-in/loop. Its downward example keeps moving over all 93 held calls;
its pulse width no longer becomes static near call 64. Different phrases
still start at different table phases: one common restarting table does not
reconstruct all of them. At identical new grouping, a controlled run without
the new table selection matches 134/555 pulse calls in this group; selection
raises that to 249/555 (whole-tune pulse 3199 to 3314/8034). This isolates
the table improvement from the grouping change.

Compared with the preceding ornament milestone, Crazy Comets performance
pitch rises from 15514 to 15638/18438 and all-register matches from 10877
to 10940/18438. Pulse matches nevertheless fall from 3350 to 3314/8034,
because merging the upward phrase loses its separate pulse-table phase.
This tradeoff is explicit: the shared instrument and articulation are better
separated, but free-running pulse phase is not solved. Do not call this a
perfect reconstruction. Commando retains 34 instruments: pitch 13703/15675
(previously 13704), pulse 4161/11510 (4140), all registers 6667/15680 (6653).
Rambo remains 38 instruments with every score unchanged. These are local
180-second checks, not a renewed HVSC survey.

Validation: 54 focused core/engine tests pass, including factory round-trip,
a delayed upward synthetic phrase, whole-held-tail reconstruction, and a
kernel-generated pulse example whose compact resetting loop must win and
continue beyond call 100. All twelve SID VICE parity fixtures pass with
unchanged target code. OCS PCM goldens pass. The app was rebuilt and restarted.
The new standalone listening report and its WAVs stay outside the repository.

#### Volume-register digi import: Arkanoid (2026-12-11)

`SIDVolumeDigiImport` now separates fast D418 bursts before frame fitting.
It recognises runs of at least 16 writes, at least eight short intervals
(up to 2048 cycles), two or more volume values, no gap above 6000 cycles
and constant mode bits within a run. Two values are sufficient: excluding
one-bit digi leaves its zero levels in the melodic capture and can wrongly
silence the imported song's master volume. An isolated leading rest write
with a gap far above the run's median is excluded. Mode transitions and
non-digi volume writes remain in the melodic stream. Its non-volume writes
must independently pass the existing frame-lock validation; digi does not
make multispeed or second-chip tunes acceptable.

The original and melodic captures use the same frame origin and duration.
The original retains every timed write. For each burst, zero-order-held
volume levels are integrated over 123-cycle destination intervals. Ordinary
`SampleInstrument` PCM at the sample voice storage rate is the only durable
payload; it goes through the existing `SIDSamplePacker`, compiler, runtime
and target player. No SID code or trace is persisted in the project.
Similar bursts are deduplicated only within 2% duration and 0.06 mean
normalised waveform error after alignment; this is conservative signal
similarity, not recovery of original instrument IDs or pitch families.

Offline re-performance merges those actual packed nibbles at the retained
sub-frame trigger cycles, with D418 owned by the sample while active and
restored afterwards. The first nibble is due one 123-cycle timer period
after the trigger, exactly as in the existing sample runtime; an independent
PCM comparison on both chip models guards this timing. It does not replay
the raw digi as the imported side.
The Sound Lab exposes selectable digi A/B rows, Add to Song and a showcase
pattern on channel 4 for each chosen sample. The whole-tune original uses
the unmodified capture, and the imported side includes the converted digi.
CLI JSON reports digi sample/trigger counts separately. The standalone HTML
and manifest include every SID and digi sound. The existing register scores
remain scoped to the three melodic chip voices.

Local example: Martin Galway's HVSC Arkanoid, subtune 1, nominal 60 seconds
(3161 captured calls including startup), yields 16 SID sounds, 90 sample
variants and 756 digi triggers. All 106 imports have isolated A/B WAVs in
an external listening report. Packed sample levels were measured alongside
the source, without separate normalisation. The sample showcase project
passes the target check with notes: 25664/49152 bytes and estimated worst
frame-player call 1692 cycles. This is a showcase of sounds, not a
transcription of the original song. The sample interrupt load remains the
existing target analyser's separate note.

Known limits: rate conversion and the sample packer's bias/tail treatment
change the digi; source mode changes cannot be copied by a PCM instrument;
waveforms at different rates or phases can remain separate samples. Trigger
timing in offline comparison is cycle-based, while the saved showcase uses
ordinary sample notes. Other digi techniques, sample-only tunes without a
frame-locked melodic/register clock, and general original-song transcription
remain unsupported. Long or overlapping bursts are bounded by the next
trigger in re-performance. No native OCS code, SID kernel/ASM contract,
reSIDfp source or persistent instrument format changed.

Validation uses kernel/factory-generated captures: timed-source preservation,
volume separation including one-bit waves, interval integration, repetition,
multispeed/second-chip rejection, packed D418 ownership and restoration,
channel-4 compilation, sample-only lab selection, save/load, A/B rendering,
Add to Song with distinct IDs and undo. Sound Lab rows were checked in light
and dark appearances. Existing factory round-trip, sample-stream, audition,
localisation/typography and OCS PCM checks pass; all twelve SID parity
fixtures including sample/display variants remain unchanged.

#### Chord identity and complete digi gestures (2026-12-11)

Arkanoid exposed two over-segmentation cases. Contrasting discrete chord
voicings now move into performance notes only when at least four occurrences
share ADSR, waveform/control, routing, pulse and ranked note contour, but
show different intervals. Candidates have 5...32 captured calls, at least
three held calls and three to five distinct near-semitone tones. A single
fixed factory chord remains an instrument sequence. The rule is deliberately
narrow; it does not assert original instrument IDs for arbitrary music.

The existing legato-note representation has an optional
`continuesAfterRelease` flag for these chord notes (absent in legacy data).
Held notes use native Lxx semantics. Released articulation uses the existing
host pitch-offset hook: sending a legato cell alongside note-off would replace
note-off in the one-cell mailbox. Ordinary internal legato still cancels on
release. The example chooser prefers articulated occurrences over longer
steady notes, and the HTML report provides the C audition even without slides.

Digi segmentation joins at least four similar, regularly spaced bursts into
one gesture, with matching mode, write counts and volume distributions,
spacing within about 3%, and at most two seconds total. Their actual gaps
remain held volume/rest values; no stretching or synthetic sustain is added.
Pairs and isolated hits remain independent. Deduplication now uses linear
waveform alignment within 3% duration and two sample positions, retaining
the previous 0.06 waveform-error bound and separately checking attack energy.

The sample model gains a default-false `preservesSIDVolume` encoding hint,
omitted from ordinary project samples. Its PCM still contains only audio,
with -1...1 representing D418 levels 0...15. The SID packer converts these
levels directly, without its general audio bias and tail fade. Gain reduces
the excursion from resting volume. Legacy sample packing, OCS playback,
SID kernel, ASM and song ABI remain unchanged. The hint survives project
save/load. Older app versions ignore it and use their ordinary sample bias.
This fixes an avoidable conversion change; it cannot recover frequencies
above the existing approximately 8 kHz storage rate's bandwidth. In particular,
the very fast beginning of Galway's software-generated digi remains lossy.

At the same 60-second Arkanoid capture: 12 SID instruments (previously 16),
71 digi variants (90), and 726 gesture triggers (756). The first 16 short
bursts now form one 9912-value sample, approximately 1.237 seconds. The common
arpeggio timbre covers 235 occurrences; pitch notes retain its changing chords.
The showcase target check passes with notes at 31186/49152 bytes and an
estimated 1692-cycle worst frame-player call. All sounds have a new external
listening report; a separate comparison includes the time-aligned previous
full-tune digi rendering and the new chord's bare/performed auditions.
Three 180-second local checks retain Crazy Comets at 32 sounds with exactly
15638/18438 pitch, 3314/8034 pulse and 10940/18438 whole matches; Commando
retains 34 with exactly 13703/15675, 4161/11510 and 6667/15680 respectively.
Rambo has 37 rather than 38 sounds after chord separation. Its performance
pitch score is 12737/13341 versus the literal baseline's 12857/13461:
120 formerly counted, matching programmed-release calls no longer enter the
held-note metric after merging. This denominator change is not a measured
quality improvement. Original musical instrument identities and a renewed
HVSC-wide survey remain outside these three local checks.

Selection in generated reports is CSS-only, so embedded viewers need no
JavaScript to switch sounds; native audio controls always remain usable.

Validation: focused chord, legacy legato, factory round-trip, sample packing,
stream/runtime, explicit attack rejection, project round-trip, Sound Lab and
OCS PCM tests pass. All twelve existing VICE parity fixtures and display
variants pass. The app was rebuilt and restarted. Generated tune data, WAVs
and reports remain outside the repository.

## Modulation import outcomes (2026-12-11)

Wide stationary vibrato can cross integer semitones. Treating those crossings
as sequence notes previously consumed the 32 steps and then held a static
pitch. A verified smooth oscillation now supplies the sequence's centre and
vibrato fit, while the original captured signature still identifies groups.
That distinction preserves different PWM programs and vibrato timings.
The normalized sequence must fit completely; an unrepresentable preceding
glide is not hidden by adding vibrato over a clipped sequence.

Vibrato fitting also examines the full held observation instead of only its
first 200 calls. Early, complete and absent vibrato candidates are compared
through the kernel across all occurrences. Existing delay, depth and period
limits remain unchanged. Frequency-linear original vibrato is still an
approximation in the target's pitch-linear triangle model.

PWM and filter fitting recognize exact periods longer than 512 calls through
change runs, verifying the complete observation. A short constant tail no
longer overrides a better complete long period. If an exact contour exceeds
64 segments, bounded integer ramps can preserve the entire captured contour
with at most eight register units of error per call. Filter mode and resonance
sets retain their exact call. Uncompressible contours still retain the
existing prefix fallback; freely shared song filters remain a separate limit.
Restarting and continuing PWM candidates are compared over the group through
the kernel, including intervening instruments.

A long note's gate duration can exceed the segmenter's 1000-call observation
cap. PWM candidate comparisons use only captured held frames, as the final
import score already does. A factory-generated continuing PWM regression
covers this case; the former out-of-range access crashed Alien (part 1).

The local 30-tune, 60-second survey with seed 1 imports the same 22 tunes and
refuses the same eight non-frame-locked recordings. Aggregate bare-instrument
pitch matches rise from 85.5% to 85.8%, pulse from 92.0% to 93.4%, and whole
from 68.3% to 69.1%. Filter remains 46.5%; this sample does not demonstrate a
filter-score improvement. These are local sample results, not an HVSC-wide
compatibility claim.

Arkanoid's identical 60-second capture retains 12 SID instruments and 71 digi
variants. Performance pitch improves from 3492/7915 to 3906/7915 and whole
from 3439/7955 to 3853/7955; pulse remains 7889/7955 and filter 803/850.
The same 180-second Crazy Comets, Commando and Rambo captures retain their
previous performance pitch, pulse and whole counts. External, time-aligned
listening comparisons cover Arkanoid 04 and 06, alongside the full report.

Validation: 59 focused core tests pass, including wide and late vibrato,
distinct PWM identities, long loops, bounded rounded contours, exact filter
character changes, complete import/kernel sweeps and the factory round trip.
OCS PCM goldens pass before and after the work. All ten existing VICE
parity fixtures and both display variants pass. The app was rebuilt and
restarted. OCS, SID kernel/ASM, instrument ABI and digi rate are unchanged.
Tune data, WAVs and generated reports remain outside the repository.

## TEST/ADSR boundaries and short filter attacks (2026-12-12)

Alien (part 1) exposed gate-held oscillator restarts and changes between
voice programs. `SIDTraceOnsets` admits additional boundaries only when the
first two audible control states and ADSR match at least two observed real
gate attacks. A TEST edge alone is insufficient. Envelope changes also need
a waveform change. Initial preparation calls are excluded; compact,
representable TEST ornaments remain one instrument unless the phrase also
changes its envelope. This is conservative segmentation evidence, not a
recovery of the composer's original instrument IDs. Gate-held restarts are
re-performed as ordinary target notes; cycle-exact envelope continuity is
not asserted.

The first percussion sound also exposed three filter mistakes. One observed
transition no longer becomes an endless modulation loop. A programmed gate
release does not release filter ownership in the player, so filter fitting
now observes its stored tail until another filtered note takes over. A
majority of three-call drum observations is not outvoted by a minority of
long tails. Repeated TEST-started drum filter accents are split only when at
least two attacks recur four times each and share a return setting seen in
at least 60% of the group; ambiguous cases remain separate. Freely varying
filter positions do not satisfy that rule.

On the same 190-second Alien capture, 19 variants become 14, with 2908
detected notes instead of 1619. Seven sequences remain truncated instead of
eight. The original observation mask is reconstructed and checked against
its 14013 compared voice calls: whole matches rise from 5408 to 7660,
voice from 8269 to 11277, pitch from 7180/12118 to 9388/12118, and PWM from
6960/8333 to 8314/8333. Control and ADSR match all 14013 calls. The new
segmentation observes more of the tune, so its native 13819/23882 whole
score is not compared directly with the old denominator. Filter comparison
denominators can also change when routing changes. The selected original
percussion occurrence now has the exact cutoff trajectory
176, 896, 176, then 176 throughout its 15-call reference. Another recurring
accent peaks at 656. Shared filter ownership and long pitch sequences remain
limits; register agreement is not a perceptual audio percentage.

The same local 30-tune, 60-second survey with seed 1 still imports 22 and
refuses eight. Rounded aggregate whole scores rise from 69.1% to 71.3% and
filter from 46.5% to 56.0%; voice, control, envelope, pitch and PWM retain
their reported aggregate percentages. Master of Magic retains its note
count and exact aggregate score; instrument 04 is identical apart from
identity/name metadata.

Validation: 63 focused import, onset, filter, audition and performance tests
pass, including factory round trips, short filter accents, a competing filter
owner, compact TEST loops, unsupported TEST candidates and envelope-only
movement. CLI and app build; the app is restarted. SID kernel/ASM, instrument
ABI, OCS engine and digi rate are unchanged. Generated traces, projects,
audio and reports remain outside the repository.

## Release-body tuning and shared filter fitting (2026-12-12)

Programmed percussion gates can close before the tonal body. Fine tuning now
compares held-only and release-inclusive estimates through the real kernel,
using the final score's tonal/noise tolerances. It accepts a release-inclusive
estimate only when it increases pitch matches. This protects the playable
prefix of a clipped sequence from tuning toward unreproducible late steps.
Equal histogram counts have a deterministic tie break. Candidate pitch
captures are reused for occurrences with the same note.

Filter fitting prefers at least four attacks without a simultaneous or
one-call-adjacent filtered onset. Routing in the first three calls counts,
including a TEST preparation call that enables routing later. Programmed
filter observations also include the next envelope's preparation calls that
the voice segmenter removes, bounded by the next onset and the existing
observation cap. The shared filter keeps running through that preparation.

A static-majority filter may have a repeated moving alternative. At least
four uncontested examples and the normal attack-consensus rule are required.
An ambiguous preparation state uses the full group's supported starting
value. `SIDFilterRefinement` replays every group through the kernel and
retains an alternative only for a strict increase in total filter matches.
Routing, grouping, note boundaries and other instrument parameters stay
fixed during this comparison. Uncompilable candidates retain the prior fit.

Alien still yields 14 instruments and 2908 notes on the same 190-second
capture. The external harness asserts identical notes and exact before/after
scores on the same 23882 source voice/call pairs:

| Part | Before | After |
| --- | --- | --- |
| whole | 13819/23882 | 18741/23882 |
| pitch | 17735/21080 | 18107/21080 |
| filter | 12448/19196 | 17027/19196 |
| voice | 20495/23882 | 20897/23882 |
| pulseWidth | 16667/16722 | 16667/16722 |

The selected noise sound 03 reproduces all nine cutoff calls, 176, 608,
then 128 throughout. Sound 05 retains the falling sweep after its attack.
Kicks 06 and 07 gain release-body fine tuning of -96 pitch units. Long
ring/sync pitch sequences remain clipped, and a single bass instrument
cannot reproduce all shared scene-dependent filter accents. Register
agreement is not a perceptual audio percentage.

The identical local 30-tune, 60-second survey with seed 1 still accepts 22
and refuses eight. Every accepted tune retains or increases whole, pitch
and filter matches, with unchanged comparison denominators. Rounded
aggregate whole rises from 71.3% to 72.8%, pitch from 85.8% to 87.5%, and
filter from 56.0% to 56.9%. This remains a local sample, not an HVSC-wide
claim. Master of Magic retains 21 sounds and 1456 notes on its 180-second
capture; instrument 04 remains identical apart from identity/name metadata.
Its aggregate pitch/whole matches increase by 160 calls; sounds 16 and 17
retain the better held-only tuning.

Validation: 71 focused import, filter, onset, modulation, performance and
audition tests pass, including the complete factory round trip. New cases
cover release tuning, retaining the prefix of a clipped sequence, a hidden
filter attack, late TEST routing, filter movement during envelope
preparation, accepting/rejecting moving alternatives and ambiguous starts.
CLI and app build; the app is restarted. SID kernel/ASM, ABI, OCS code and
digi rate are unchanged. The listening comparison includes all 14 original,
previous and new examples; all original WAVs are byte-identical to the
previous report. Generated music and reports remain outside the repository.

## Experimental editable song import

`SIDSongSketch` projects the fitted performance from Phase 10 onto native
tracker rows. The sound collection and Add to Song still use the selection.
Import Song and CLI `--arrangement` take the entire recorded performance.
The project contains ordinary instruments, patterns and orders. No trace,
emulator, new playback command or change to either target kernel is required.

- Trim leading silence and keep the interval from the first detected event
  through capture end. The source order list, bar lines and loop are unknown.
- Prefer the coarsest grid from eight down to two PAL calls with at most
  one delayed onset in five and no conflicting note or release. Fall back
  to one call. Use EDx/ECx, note off and legato, splitting rows with Fxx
  for sample triggers and legato changes. Restore speed across a wrap.
- A release takes precedence over a simultaneous legato. Keep the last digi
  trigger per PAL call. A slide has only one effect column and no movement
  on tick zero. Report approximations and dropped events in the lab and CLI.
- Reuse identical 64-row blocks, growing to 128 or 256 only for the order
  limit. Refuse unrepresentable captures. Check the compiled song separately
  against C64 budgets so that oversized projects remain editable on the Mac.

Verification compares every chip register frame after project save and reload
against the fitted Sound Lab performance, excluding digi audio. This isolates
tracker conversion from instrument fitting. Alien Part 1 (190 s) matched
9,676/9,676 frames and Master of Magic (180 s) matched 9,174/9,174.
Crazy Comets (180 s) matched 8,886/9,174 with 56 approximate slide rows.
Arkanoid (180 s) matched 7,264/9,113 with 338 omitted legatos and all 1,451
digi triggers retained. Its target check blocked export at 54,887 of 49,152
bytes. Keep fixtures synthetic in `SIDSongSketchTests`, `SIDVolumeDigiImportTests`
and `SIDSoundLabTests`.

### Drifting chords and drum retriggers

When an exact sequence exceeds 32 steps, compare SID frequency words one
chord cycle apart. Require three cycles with identical control states and a
constant additive drift, and at least three distinct tones after subtracting
the drift. Keep the attack and early movement. Loop the most frequent late
pitch per phase and remove redundant cycles. The drift remains approximate.
Alien Part 1 sounds 04 and 14 now loop five steps, starting at zero-based
steps 27 and 25. Linear sweeps do not qualify. The 24-tune survey (25 s,
seed 1) retained the same aggregate scores and 19 accepted tunes.

Crazy Comets clears AD and SR for three calls before a new percussion hit.
A 300-cycle restart did not prevent quiet attacks in reSIDfp. For a captured
clear after a released noise drum, add one shared gate-off ADSR Reset
instrument to the performance and arrangement only. The first 38 strikes
were measured at 44.1 kHz over the two calls following each onset. The
quietest measured -45.1 dBFS in the previous saved project and -27.1 dBFS
in the new one. The count below -30 dBFS fell from 19 to zero. The additional rows can split simultaneous slides. On the
180 s import, 70 slide rows are approximate and 8,904/9,174 frames match
the fitted performance. Alien retains 9,676/9,676. Both pass target checks,
Crazy Comets with notes.

### Repeating voicings and sustained leads (2026-12-13)

When the lab has separated contrasting voicings from a shared sound, the
arrangement can put a confirmed repeating chord back into a looped step
sequence per voicing. This preserves the release and avoids one-tick rows
for chord changes. Keep the original lab selection and use the existing
legato fallback for nonperiodic or unsupported voicings.

For clipped phrases on one gated waveform, look for a measured triangle
lasting at least four cycles and several distinct internal pitch jumps.
Fit the melody on the common onset grid with L00 and finite 1xx/2xx bends.
Keep the candidate only if the kernel improves pitch matches for every
member. The instrument has one vibrato depth and delay. Phase, changing
depth, envelope changes and bends within a single row remain approximate.

Martin Galway's Comic Bakery, starting subtune, 90 seconds, now keeps six
calls per complete row. The lead enters at frame 2255 in pattern 5 instead
of 9. Its 688 held calls contain 18 legato events and 29 slide sections.
The held pitch score rose from 45.1% to 77.9%. After save and reload all 688
lead voice frames match the fitted performance. The target check passed
with cycle notes. The 24-tune survey (60 s, seed 1) retained 19 accepted
tunes and unchanged aggregate scores. Synthetic fixtures cover the release,
row lengths, vibrato delay and legato without new gate openings.

### Shifted sections and long chord attacks (2026-12-13)

When the fixed-origin grid would fall back to speed 1, check same-voice
attack intervals. Require at least 12 gaps, with at least 80% divisible by
the proposed row length. Choose the phase with the fewest effect-column
conflicts, breaking ties by delayed attacks. Extend only the first row to
reach this phase. Keep short nonperiodic chord voicings in finite steps
when a loop cannot be proved. Restore up to three pre-attack chord tones
when the released voice still plays the same waveform and known pitches.

For a clipped linear frequency ramp into a sustained triangle, reserve the
landing step and choose the smallest exact step duration that fits the
attack. Compare both candidates through the kernel before replacing the
clipped sequence. This samples the ramp more coarsely, preserving the
landing time and vibrato without a new effect or player change.

Rambo First Blood Part II, Galway, default subtune, 90 s. Speed 4 with a
five-call opening row and three-call ending row reduced 73 orders to 19.
All 4,660 calls after initial silence matched the fitted playback after
saving and reopening. The two rising voices take 25 steps of two calls.
For each, all 99 held calls from landing to release are within 10 cents of
the source after tuning compensation. The 180 s import also used speed 4.
Both target checks passed with notes. The 24-tune survey (60 s, seed 1)
retained the same aggregate scores.

### Short TEST attacks and descending sync sweeps

A one- or two-call gate can lead straight into the pitched part of a
drum. Keep the final three calls before the next onset when the attack
used TEST, release is nonzero and the pitched tail keeps the same ADSR.
A reset still cuts the tail. For long TEST-led tones with a regular
frequency increment, fit the attack and play the rest with 1xx/2xx on
the common onset grid. Account for tick zero and rounding on each row.
Require a measured improvement for every occurrence.

Wacek, Amphetamine extended mix, subtune 1, 180 s. Of 547 four-call
events with measurable tonal content, 495 previously exceeded 50 cents
on at least one call. All 1,196 measured calls now fall within 10 cents
after tuning compensation. The three long ring/sync descents improved
from 3.7% to 94.3% within the fitter's pitch tolerance. Six bass tails
still run beyond the pitch range. The 24-tune survey (60 s, seed 1)
retained the same rounded aggregate scores except for filter agreement
(55.6% to 55.5%). These are register comparisons.

### NTSC and timer-clocked imports (2026-12-13)

Read the explicit NTSC flag in PSID/RSID v2+ files. Use the source clock
for the VICE cycle limit and original whole-tune audio. For fitting, map
source call centres to PAL frames by absolute elapsed time and scale
16-bit oscillator frequencies by the clock ratio. Convert volume sample
timing to PAL cycles too. Multiple updates can land on one PAL frame,
so very fast changes may lose intermediate states. The target, player
and export remain PAL. When the fixed grid falls back to speed 1 for
an NTSC import without slides, use four ticks and delayed notes.

The strict frame test still runs first. For recordings without volume
bursts, a fallback accepts short write groups on a measured 60 Hz timer
grid, including whole ticks without writes. It keeps register pairs and
gate restarts together for analysis. Double-speed and irregular streams
remain unsupported. Starting another recording now stops previews,
cancels the previous render and clears the old lab even on failure.

Local checks with 90-second recordings of Georg Feil's Synth Sample
covered all nine subtunes at speed 4. Eight target checks passed outright.
Subtune 9 had three calls above the soft budget, worst estimate 2,301
cycles. Subtune 1 retained 328 gate openings. Its saved arrangement
matched the fitted playback for all 4,579 calls after the leading rest.
Skyfox (Douglas Fulton, NTSC vertical blank) also imported and rendered
both sides of the comparison. No source tunes or converted projects
are part of the repository.

## Verification matrix

Follow `AGENTS.md`; do not run broad checks for documentation-only edits.

- Focused `swift test --filter ...` for touched core/engine/io tests during development.
- Unfiltered `swift test` at most once per local calendar day, using the marker-file rule in `AGENTS.md`; `make test` is not a separate stronger suite.
- OCS PCM golden fixture before and after any shared playback/model refactor.
- Existing OCS Target Lab/exporter/playback-reference focused tests when shared sequencing or compilation code is touched.
- OCS/FS-UAE parity only when changes could affect that subsystem.
- SID kernel/reference unit tests for every contract change.
- SID VICE write parity for every implemented target effect/feature.
- `make run` and manual app-flow verification for UI/lifecycle changes.
- Performance counters/autoplay smoke for playback integration changes.
- Licensing/notice check whenever third-party code is copied or updated.

## Explicit do-not list

- Do not make SID a third sample/wavetable-like voice inside `RealtimeChannelVoice`.
- Do not render the SID sample voice through the Paula sample path or mix it after the chip. It is a `$D418` write stream into the same emulated chip.
- Do not instantiate one independent SID chip per tracker channel for the main mix; that breaks the shared filter and hardware semantics.
- Do not use `libsidplayfp` tune playback as the synthesis engine.
- Do not overload `SongPlaybackMode` as the target selector.
- Do not silently ignore unsupported effects or target-incompatible instrument data.
- Do not put chip model or output level on individual SID instruments.
- Do not let UI objects or SwiftUI types cross into the audio render thread.
- Do not allocate in steady-state render code.
- Do not compile a replacement SID program inside the audio render callback.
- Do not weaken or redesign OCS export/playback to make SID easier.
- Do not start HVSC batch extraction before the target driver and export parity exist.

## Remaining implementation questions

These are deliberately spike-owned rather than solved on paper:

1. ~~Exact zero-page and memory layout for the 6510 player~~ — fixed as player ABI v0, see "Phase 4 outcomes".
2. ~~Exact fixed-point representation for pitch slides and vibrato~~ — resolved for pitch and vibrato, see "Phase 3 outcomes". Slides take the same 1/256-semitone domain; their per-call rates are defined with the effects in Phase 8.
3. ~~Exact canonical write ordering within each voice group~~ — frozen as player ABI v0, see "Phase 3 outcomes".
7. ~~Sample voice: base sample rate and its upper limit, the exact tolerance of the hard-restart gap under an active NMI, and whether the handler needs a stable-timing variant~~ — 8,010 Hz at the root note, at most two semitones above it, 300 cycles plus 51 to 55 per value in the gap, no stable-timing variant; see "Phase 8 outcomes".
4. Whether explicit per-step filter tables replace or augment the initial linear sweep — owner: after Phase 4, before factory content.
5. ~~Whether `OrderEntry.repeatCount` is supported in the first SID export~~ — supported, see "Phase 3 outcomes".
6. ~~Exact public license outcome~~ — GPL from version 2.0 on, implemented as GPL-3.0-or-later; see "Licensing outcome" for the two points the owner still has to confirm.

Resolve each in the owning phase and write the decision back into this file before scaling implementation.

## Fresh-context startup instructions

1. Run `git fetch --all --prune`, then confirm `git status -sb` and whether the branch is ahead/behind.
2. Read `AGENTS.md` sections relevant to playback/OCS export before touching shared code.
3. Read this plan fully.
4. Begin with Phase 0 unless earlier phases are already implemented and merged.
5. Keep commits small and update this file when a decision changes; do not silently implement a different architecture.
