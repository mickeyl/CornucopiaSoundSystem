# Estimating the Cost of a Player Call

The C64 target check (Target > Check C64 Target, `paulinche check-sid-target`)
says before any export what a song's most expensive player call costs. The
6510 player cannot run on the host, so the number is an estimate. This note
says where it comes from, how good it is and how to renew it.

## The model

`SIDCallCostEstimator` reads the reference trace, the same calls the parity
harness compares, and counts for every call what makes the 6510 player's call
long. Each count has a weight in cycles; the estimate is their sum.

| Term | What it counts | Cycles |
| --- | --- | --- |
| call | every call | 503 |
| rowStart | the call decodes a row | 186 |
| plainCells | chip cells of the row without a pitch effect | 47 |
| effectCells | chip cells of the row with one | 128 |
| sampleCell | a cell on the sample voice | 82 |
| triggers | notes started in the call | 118 |
| hardRestartGap | the call waits out the hard restart | 301 |
| soundingVoices | voices that run an instrument program | 58 |
| recomputedVoices | voices whose pitch had to be worked out anew | 183 |
| pulseTables | voices whose pulse table worked on a row | 77 |
| filterTable | the filter table worked on a row | 97 |
| effectVoices | voices under a pitch effect in this row | 58 |
| arpeggios | of these, arpeggios | -15 |
| slides | slides after the row's first call | 58 |
| portamentos | portamentos after the row's first call | 61 |
| vibratos | effect vibratos after the row's first call | 225 |
| cellsAfterEffect | cells on a voice whose last row had an effect | 118 |
| effectNotes | effect cells that carry a note | 70 |
| bentVoices | recomputed voices whose pitch lies between two notes | 90 |
| bentOctaveShifts | octaves these lie below the frequency table's own | 16 |
| patternEnd | the call that ends a pattern | 93 |

Six counts come from the kernel, which reports them with every call
(`SIDCallTransport.soundingVoices`, `recomputedVoices`, `bentVoices`,
`bentOctaveShifts`, `pulseTableVoices` and `filterTableRuns`): they mirror the
player's dirty flag, its two ways through the frequency lookup and the tables
that still have a row to work on, none of which a register write shows. A
table row that holds its value costs what a row that moves it does, and a
table that has ended costs nothing. The others follow from the trace's writes
and the pattern cells.

A song with samples gets four counted additions on top, which are read off
the player's code and set against the three songs with samples rather than
fitted: 55 cycles in every call, 55 in a call that decodes a row, 85 where a
sample starts, and 50 less where one stops, because a stop takes the short
way through a cell that the fit prices as one of the song's effects. They
apply only to programs that contain samples, because only those assemble the
sample voice.

The estimate is the player's own work. The interrupts of the sample voice
come on top: 53 cycles per value on average, at one value every 110 to 984
cycles. The target check reports them separately, as the share of the CPU
the voice takes while a sample plays and as the longest call with the
interrupts in it (`SIDSampleVoice.callStretch`); `make parity` measures the
same as `longest_call`.

A weight is not the cost of one piece of code. The terms overlap (an arpeggio
is also an effect voice and a recomputed voice), which is why one is negative.
Only the sum means something.

## How good it is

The weights are a least-squares fit to 12,693 calls: the eight parity
fixtures without samples, the three bundled demo songs without samples and
the tour of the factory instruments, measured in VICE 3.10 on 2026-12-11 with
pulse and filter tables and the fine tune.

- Single calls: 33 cycles root mean square error; the worst misses are 367
  cycles too low and 179 too high, on calls far from a song's most expensive.
- The most expensive call of a song, which is what the check reports: between
  61 cycles too low and 98 too high over the twelve songs.
- The same for each song from a fit that never saw it: between 124 too low and
  99 too high.
- The three songs with samples, which the fit does not see: 3 too low
  (`sid-parity-groove`), 74 too high (`sid-parity-sample-voice`) and 35 too
  high (Digi Break).

A tuned instrument has no term of its own. Its notes count as bent voices,
which they are to the player, and that prices the call that starts three of
them 86 cycles too high (`sid-parity-fine-tune`). The 10 cycles the trigger
of a tuned song costs more are inside that.

The weight of `sampleCell` is not fitted any more. In the songs of the fit
only eight calls of Ring Station show the term, far too few to tell it from
what else those rows do, and a free fit moves it by 150 cycles from one
player version to the next. It stays at the 82 cycles the sample voice's
counted additions were set against (`--pin sampleCell=82`).

`SIDCallCostEstimator.tolerance` is therefore 150 cycles. The check blocks a
song only when the estimate less the tolerance exceeds the limit, and tells
the user to measure when the limit lies within the tolerance.

What the model does not see, and where its error comes from: the depth of an
effect vibrato (its multiplication loops), a slide that sits clamped at the
end of the table, and the order change at a position jump.

## Keeping it honest

- Every exported test project carries the estimate of its worst traced call;
  `make parity` prints it next to the measurement as `estimated_worst` and
  `estimate_error`. `make sid-parity-fixtures` shows the error of every
  fixture.
- `SIDTargetAnalyzerTests` holds the measured worst call of every fixture and
  demo song and fails when an estimate leaves the tolerance.

## Renewing the fit

After any change to `SIDPlayer.asm` that moves cycle counts:

```bash
make sid-parity-fixtures
python3 Studies/SIDCallCost/fit_call_cost.py --leave-one-out --pin sampleCell=82 \
    /tmp/paulinche-sid-parity-projects/sid-parity-groove.paulinche=/tmp/paulinche-sid-parity-tests/sid-parity-groove \
    …
```

Give it every parity fixture and an export of every bundled demo song whose
`make parity` has run, and the factory tour (`make sid-factory-tour`), each as
`PROJECT.paulinche=EXPORT-DIRECTORY`. Leave out the songs with samples: the
calls measured for them contain the sample voice's interrupts. Check those
songs afterwards against `estimate_error` and adjust `SampleVoiceCycles` if
they drift. Copy the
printed weights, rounded, into `SIDCallCostEstimator.weights`, the measured
worst calls into `SIDTargetAnalyzerTests`, and the numbers above into this
note. `--worst 10` lists the calls the fit misses most, with their counts: the
place to look when a new term is needed. A new term needs its case in
`SIDCallCostEstimator.Term`, its name in the script's `TERMS` and a row in the
table above.
