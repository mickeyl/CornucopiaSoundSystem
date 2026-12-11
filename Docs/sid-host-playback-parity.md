# SID/Host Playback Parity

This document records how the 6510 player is proven against the host player
kernel, and what the first harness measured on 2026-12-10. The contract itself
lives in `SID_TARGET_PLAN.md`; this file is about the proof.

## Acceptance contract

`SIDPlayerKernel` is the reference. The 6510 player is correct when, for every
player call, it writes

- the same registers,
- with the same values,
- in the same order,
- and with exactly the stated number of chip cycles in front of every write
  that carries a delay. In player ABI v0 that is the 300-cycle hard restart
  gap and nothing else.

The few cycles between ordinary writes are not part of the contract. Cost is
reported next to parity and judged against the profile's budget: 2,200 cycles
per call as target, 3,000 as limit. A call over the limit fails the run; calls
over the target are counted in the result line.

## How a run works

```bash
make sid-parity-fixtures                            # all fixtures
make sid-parity PROJECT=/path/song.paulinche        # one project
make sid-project-run PROJECT=/path/song.paulinche   # listen to it in VICE
```

Both need `64tass` and `x64sc`; `make sid-tools-check` verifies them.

1. `paulinche export-sid-test` compiles the song, traces the kernel for one
   pass through the arrangement plus 32 calls, and writes a project directory:
   player, song data, `reference-trace.txt`, `Makefile`, `parity.py`.
2. `make parity` in that directory assembles `standalone.asm` with `TRACE=1`.
   The program calls `play` once per frame at raster line `$fb`, a fixed
   number of times, then leaves the emulator through the VICE debug cartridge.
3. `x64sc` runs it headless in warp mode with `-sounddev dump`, which logs
   every SID write with its distance in cycles to the previous one.
4. `parity.py` splits the log into calls and compares them with the reference.
5. It also checks the cadence: consecutive calls have to start one frame
   (19,656 cycles) apart, within 18 cycles. The frame loop polls the raster
   register, which accounts for up to 9. A program around the player that
   takes longer than a frame would otherwise play the right writes too slowly.

`make parity-showcase` is the same run with the display of `showcase.asm`
around the frame loop. The display only reads the player's state, so the
result has to be identical; `make sid-parity-fixtures` runs it for the
modulation fixture.

### Trace build conventions

- Every call ends with two writes to the unused SID registers `$1e` and `$1f`
  that carry the low and high byte of a CIA 1 timer A started before the call.
  They delimit the calls in the log and give the call's cost.
- The first marker times nothing. Its value is the measurement overhead, which
  the comparator subtracts, so a cost runs from the caller's `JSR` to the
  return of the player's `RTS`.
- Everything in the log before the first marker is the KERNAL's own SID reset
  and is ignored.
- The call line is below the display. The next badline is about 6,800 cycles
  away, so no call is stretched by one. An earlier experiment showed what
  happens otherwise: a call at raster lines 56 to 58 measured a gap of 343
  instead of 300 cycles.
- Interrupts are off and the display is on, without sprites.

`reference-trace.txt` holds one call per line:

```text
12 o0 p0 r6 t0 : 05=00 06=00 04=08 0c=00 0d=00 0b=08 13=00 14=00 12=08 +300 00=...
```

Call index, order, pattern, row and tick come first. A write is
`register=value` in hex; `+n` is the delay in front of the write after it.

## Fixtures

`SIDPlayerParityFixtures` in `PaulincheCore`; `make sid-parity-projects` saves
them as projects.

| Fixture | Isolates |
| --- | --- |
| `sid-parity-note-release` | One note, a three-step waveform sequence, a release, instrument memory; hard restart off |
| `sid-parity-hard-restart` | Reset group, gap and canonical group for all seven combinations of triggered voices |
| `sid-parity-modulation` | A pulse table that swings between two bounds, vibrato with delay, filter tables that sweep up and down and stop, filter ownership, absolute steps, pitch clamping at both ends of the table |
| `sid-parity-transport` | Order repeats, `Fxx`, `Dxx`, and `Bxx` combined with `Dxx` |
| `sid-parity-groove` | Groove across the song wrap, a dropped note, a four-value sample on the sample voice |
| `sid-parity-row-effects` | Note delay, note cut and legato: triggers and releases inside a row, a delayed note that claims the filter, a delay longer than its row |
| `sid-parity-pitch-effects` | Slides against both ends of the frequency table, portamento in both directions with its rate memory, arpeggio, effect vibrato with its memories, each also on top of instrument steps and instrument vibrato |
| `sid-parity-sample-voice` | One-shot and looped samples at the root, at both ends of the range and in between, a sample that takes over from another, note off, `EC3`, `EC0`, a hard restart and a filter-mode change while a sample plays, the song wrap under a playing sample |

| `sid-parity-tables` | Pulse and filter tables with rows that set, move, hold, loop and end, values that wrap at both registers' widths, a filter row that changes resonance and mode, a pulse table kept across notes of one instrument and started over after another, a filter table kept across voices, after a release and after the filter was given up, started over after another program, three triggers of both kinds in one call, test-bit steps with and without the gate |
| `sid-parity-fine-tune` | Instruments tuned off the note by both ends of the range and in between, with and without vibrato, an untuned instrument after a tuned one, slides, portamento, arpeggio and legato on tuned notes, an effect vibrato that runs on under a tuned note, fixed-pitch steps, both ends of the frequency table, three tuned triggers in one call |

## Result with the fine tune (2026-12-11)

An instrument can be tuned off its note by up to half a semitone
(`SIDInstrument.fineTune`, 1/256 semitone). In the player it is where the
bend of a note starts: the trigger adds `ins_tune_lo`/`ins_tune_hi` to what
it loads into `v_vib`, so the instrument's vibrato swings around it and no
later call pays for it. Addition and tables exist only in a song that has a
tuned instrument (`SONG_FINE_TUNES`).

All ten fixtures, the four demo songs and the factory tour match write for
write. The nine older fixtures, the demos and the tour cost what they did
before, cycle for cycle, which is the proof that a song without a tuned
instrument assembles the player it assembled before. `sid-parity-fine-tune`:
128 calls, worst call 2,516, mean 1,296.

What a tuned instrument pays: 10 cycles in its trigger, and its notes leave
the short way through the frequency lookup that whole notes take, as a note
under a vibrato does. The fixture's worst call starts three tuned notes at
once.

## Result with pulse and filter tables (2026-12-10)

The sweeps of pulse width and cutoff became tables (`SIDModulationTable`,
`advance_pulse`, `advance_filter`), a table may carry on across the notes of
its instrument, and a step may set the test bit. Songs written before load
as tables that do what their sweeps did: the eight older fixtures, the four
demo songs and the factory instruments of that time produce the reference
traces they produced before, byte for byte. All nine fixtures, the demo
songs and the factory tour (58 instruments, 5,600 calls) match the 6510
player write for write.

| Fixture | Calls | Worst call | before | Mean |
| --- | ---: | ---: | ---: | ---: |
| `sid-parity-note-release` | 56 | 1,066 | 1,078 | 685 |
| `sid-parity-hard-restart` | 48 | 2,110 | 2,126 | 1,140 |
| `sid-parity-modulation` | 160 | 2,011 | 2,026 | 1,222 |
| `sid-parity-transport` | 69 | 1,610 | 1,636 | 817 |
| `sid-parity-groove` | 42 | 1,676 | 1,687 | 1,058 |
| `sid-parity-row-effects` | 80 | 2,349 | 2,415 | 1,194 |
| `sid-parity-pitch-effects` | 112 | 2,695 | 2,720 | 1,858 |
| `sid-parity-sample-voice` | 96 | 1,896 | 1,946 | 853 |
| `sid-parity-tables` | 116 | 2,365 | | 1,049 |

The player assembles only what a song uses: the table code when a table has
rows (`SONG_PULSE_ROWS`, `SONG_FILTER_ROWS` above 1, row 0 being the rest
row), the test for a table that carries on when an instrument asks for it
(`SONG_PULSE_CARRIES`, `SONG_FILTER_CARRIES`). That is why the older fixtures
became cheaper although the player can do more. The full player without
samples is 2,555 bytes; the target check reserves 2,688 (`$0A80`) and 512
more for the sample voice.

What a song with tables pays is in its triggers: 13 cycles for the place in
the pulse table, 34 for a note that claims the filter, whose resonance and
mode are state now that a table row can change them. The worst call of the
tables fixture triggers three voices with hard restart, two of them into
running tables. Pulse Runner's worst call, three triggers and a filter claim,
rose from 2,195 to 2,271 cycles (`Studies/SIDDemos/README.md`).

The sample fixture's longest call is 3,698 cycles, its longest gap 573.

## Result with packed patterns (2026-12-10)

Patterns are stored packed (`SIDPatternPacker`, `decode_row`): a pattern is
the addresses of its rows, a row is stored once per song, and a row is a mask
and the fields of the cells that have any. The kernel did not change, so the
reference traces are the old ones, and all eight fixtures, the four demo
songs and the factory tour match them write for write.

| Fixture | Calls | Worst call | before | Mean |
| --- | ---: | ---: | ---: | ---: |
| `sid-parity-note-release` | 56 | 1,078 | 1,156 | 701 |
| `sid-parity-hard-restart` | 48 | 2,126 | 2,173 | 1,166 |
| `sid-parity-modulation` | 160 | 2,026 | 2,103 | 1,250 |
| `sid-parity-transport` | 69 | 1,636 | 1,630 | 844 |
| `sid-parity-groove` | 42 | 1,687 | 1,769 | 1,070 |
| `sid-parity-row-effects` | 80 | 2,415 | 2,474 | 1,239 |
| `sid-parity-pitch-effects` | 112 | 2,720 | 2,764 | 1,889 |
| `sid-parity-sample-voice` | 96 | 1,946 | 2,030 | 897 |

The decoding became shorter because an empty cell is two bits of the mask
where it was four bytes to look at. Only the transport fixture's worst call
rose, by 6 cycles. 16 calls of the
pitch fixture and 2 of the row fixture are over the target of 2,200.

The sample fixture's stream is 8,762 values now, one less than before: its
looped samples run until a later call stops them, and that call comes a few
cycles earlier. Its longest call is 3,801 cycles, its longest gap 567.

## Result with the sample voice (2026-12-10)

All eight fixtures match: 663 calls and 16,870 player writes. The six
fixtures without samples assemble to the same bytes as before and measure the
same.

A song with samples is compared in two parts. A trace build tags the start of
a sample (its number) and its stop (0) on the unused register `$1D`;
`parity.py` takes the `$D418` writes between the tags that are not the
player's as the sample stream and compares

- the player's writes, write for write, as for any song;
- for every sample its values, its mean period (within half a cycle, or 56
  cycles divided by the number of values for very short samples), every
  single period within 56 cycles (a badline and an instruction), and the
  value that hands the register back;
- a hard-restart gap of 300 cycles plus 51 to 55 for every sample value in
  it, with 40 cycles of slack;
- the cadence of calls, with the tolerance widened by what the interrupts
  hold a frame loop back.

| Fixture | Calls | Worst call | Mean | Samples | Values | Late | Longest gap | Longest call |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `sid-parity-groove` | 42 | 1,769 | 1,114 | 4 | 16 | 0 | 300 | 2,034 |
| `sid-parity-sample-voice` | 96 | 2,030 | 922 | 15 | 8,763 | 2 | 618 | 3,938 |

"Worst call" and "Mean" are the player's own work: the time of a call less 53
cycles for every sample value in it, which keeps the columns comparable with
the three-voice fixtures and with the estimate. "Longest call" is the call as
the frame sees it. A build with samples costs every call about 45 cycles more
and a row 66, which is why the groove fixture's worst call rose from 1,562 to
1,769 when its sample-voice cells began to play.

A late value is one that came a period after its turn: the handler that wraps
a loop or ends a sample is the longest, and with a badline on top at the two
highest semitones the next underflow arrives before it is done. The value is
not lost. The check counts these and fails only on a wrong value.

The sample fixture also runs with the display on (`parity-showcase`): same
writes, same stream.

## Result with the pattern effects (2026-12-10)

All seven fixtures match write for write: 567 calls, 14,504 writes, 86 hard
restart gaps of exactly 300 cycles, calls never more than 8 cycles off the
frame. `Docs/sid-effects.md` describes the effects.

| Fixture | Calls | Worst call | Mean |
| --- | ---: | ---: | ---: |
| `sid-parity-note-release` | 56 | 1,156 | 730 |
| `sid-parity-hard-restart` | 48 | 2,173 | 1,201 |
| `sid-parity-modulation` | 160 | 2,103 | 1,272 |
| `sid-parity-transport` | 69 | 1,630 | 871 |
| `sid-parity-groove` | 42 | 1,562 | 1,034 |
| `sid-parity-row-effects` | 80 | 2,474 | 1,257 |
| `sid-parity-pitch-effects` | 112 | 2,764 | 1,904 |

The effects cost every song something, whether it uses them or not: the worst
call of the five older fixtures grew by 117 to 182 cycles. A row's first call
looks at each cell's effect before its note, a trigger sets three more bytes
of pitch state, and a pitch now has a fraction to add. Three voices triggered
with hard restart take 2,173 cycles, just inside the target of 2,200.

The first version of the effects cost 470 to 580 cycles on those calls,
because it took every cell through the effect code. Now a cell without a
voice effect on a voice that carries none skips it, and a call in which no
voice carries an effect does not enter the effect loop.

A voice whose pitch moves is recomputed on every call, through the general
frequency path with its shifts, which is why the pitch fixture averages 1,904
cycles: all three voices slide, glide or swing nearly all the time. Its worst
call, 2,764, decodes a row with a trigger under hard restart, a portamento
retarget and a vibrato, and recomputes three pitches. 18 of its 112 calls and
3 of the row fixture's 80 are over the target; none is over the limit. A song
that bends all three voices while it triggers with hard restart can therefore
exceed the target, and the measured worst case of a song is what `make
sid-parity PROJECT=…` reports.

## Result before the pattern effects (2026-12-10)

All five fixtures match write for write: 375 calls, 9,617 writes, 62 hard
restart gaps of exactly 300 cycles.

| Fixture | Calls | Worst call | Mean |
| --- | ---: | ---: | ---: |
| `sid-parity-note-release` | 56 | 1,039 | 678 |
| `sid-parity-hard-restart` | 48 | 1,991 | 1,122 |
| `sid-parity-modulation` | 160 | 1,972 | 1,207 |
| `sid-parity-transport` | 69 | 1,514 | 818 |
| `sid-parity-groove` | 42 | 1,446 | 962 |

What the numbers are made of, from the hard restart fixture:

| Call | Cycles |
| --- | ---: |
| Three sounding voices, nothing moving | 702 |
| The same on a row's first call, no note | 883 |
| One voice triggered with hard restart | 1,319 to 1,459 |
| Two voices triggered | about 1,720 |
| Three voices triggered | 1,991 |

The 25 canonical writes alone take about 210 cycles, the hard restart 320 to
340 including its reset writes. The target was 1,500 at first, which held for
every call without a trigger and was exceeded when two or three voices trigger
in one call with hard restart. It is 2,200 since 2026-12-10 (owner decision),
about 35 raster lines, which every measured call meets; the limit of 3,000
holds with a third to spare.

The first working version of the player took 2,695 cycles for the same worst
call. What brought it down, in order of effect:

- The reset group is written by straight-line code whose paths all have a
  fixed length, instead of being queued and replayed by a loop.
- Pulse width and ADSR are written from where they live; only frequency and
  control go through shadow registers.
- A voice recomputes its frequency only when its note, step or vibrato moved.
- A whole note without vibrato offset reads its frequency from a table of
  ready values. Every freshly triggered note takes this path.
- A sequence resting on its last step is not counted further.

## Checking the checker

Three deliberate faults in an exported `player.asm`, each caught:

| Fault | Report |
| --- | --- |
| Gap 305 instead of 300 | `write 3: gap is 305 cycles, contract says 300` |
| Reset writes `$09` instead of `$08` | `write 2: reference $04=$08, player $04=$09` |
| Vibrato no longer marks the pitch as changed | `call 5 o0 p0 r1 t1, write 0: reference $00=$2b, player $00=$13` |

## Limits of this proof

- The proof covers register writes. It says nothing about how the chip sounds;
  that is the host chip runtime's subject.
- The sample voice is compared as a stream: values, mean period and the
  value that hands the register back. Where a value falls within a frame is
  not compared; it moves with badlines.
- Only the PAL profile exists.
- The proof covers the player's own transport: the whole arrangement, looped.
  Start position, play range and loop modes of the editor (`SIDHostTransport`)
  exist on the host only; a host test holds their default to this transport,
  write for write.
- The gap is exact where the trace build calls the player. A host program that
  calls `play` across a badline or with sprites on those lines stretches it.

### Host-only performance slides (2026-12-11)

`SIDPlayerKernel.slideHostPitch` is a host-cell companion, used by offline
re-performance. Its per-call signed rate shares the arithmetic of row
slides but has no row-zero rest. It is absent from the compiled song and
never sent to the 6510 player. The existing pattern slide semantics, target
code and data layout are unchanged. `make sid-parity-fixtures` still passes
all fixtures and both showcase runs; this extension claims no new target
capability or cycle cost. Synthetic articulation tests live in
`SIDPitchGestureStudyTests`. OCS PCM goldens remain unchanged.

### Offline pitch-curve prototype (2026-12-11)

`offsetHostPitch` adds a note-relative offset for one call only; fixed-pitch
steps ignore it. The offline re-performance expands `SIDPitchCurve` before
rendering and stops the previous curve at the next onset. The kernel still
owns trigger, gate, control, tables and frequency conversion. The prototype
is not compiled instrument data, a persisted note field or an export
capability. No target assembly or ABI changed. The complete existing parity
fixture set and both showcase runs still match write for write, with the
same target cycle counts. `SIDPitchCurveTests` covers bounded fitting error,
interleaved phases, loops, transposition/reuse, absolute-step immunity,
one-call lifetime, onset takeover and refusal of truncated control programs.
The engine test covers matched audition lead/length and non-silent rendering
on both chip models. OCS offline/realtime PCM goldens are unchanged. These
checks do not assign a 6510 cycle estimate to the experimental curves.

The listening correction also uses `setHostEnvelope` for sparse envelope
changes in offline C auditions. Like the pitch offset, it lasts one call,
has no song ABI or ASM counterpart, and cannot alter the default target
stream. The release-clear/restore render test checks tail energy on both
chip models; a host test checks voice isolation and onset takeover.

Offline performance notes also carry internal legato targets and optionally
spaced slide increments. The former use the existing `.legato` cell decoder;
the latter use `slideHostPitch` only on scheduled calls. A synthetic native
speed-2 slide/legato pattern matches this host schedule register for register.
No target arithmetic, ABI or cycle counts changed; all twelve parity runs
still pass. Release, later onsets and later internal notes bound the schedule.
