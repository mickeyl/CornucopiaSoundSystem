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
| `sid-parity-modulation` | Pulse sweep with both bounds, vibrato with delay, filter sweeps up and down, filter ownership, absolute steps, pitch clamping at both ends of the table |
| `sid-parity-transport` | Order repeats, `Fxx`, `Dxx`, and `Bxx` combined with `Dxx` |
| `sid-parity-groove` | Groove across the song wrap, a dropped note, sample-voice cells |

## Result of 2026-12-10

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
- The sample voice has no driver. Its cells steer the song but produce no
  writes on either side.
- Only the PAL profile exists.
- The proof covers the player's own transport: the whole arrangement, looped.
  Start position, play range and loop modes of the editor (`SIDHostTransport`)
  exist on the host only; a host test holds their default to this transport,
  write for write.
- The gap is exact where the trace build calls the player. A host program that
  calls `play` across a badline or with sprites on those lines stretches it.
