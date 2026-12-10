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
| call | every call | 523 |
| rowStart | the call decodes a row | 288 |
| plainCells | chip cells of the row without a pitch effect | 19 |
| effectCells | chip cells of the row with one | 121 |
| sampleCell | a cell on the sample voice | 59 |
| triggers | notes started in the call | 55 |
| hardRestartGap | the call waits out the hard restart | 310 |
| soundingVoices | voices that run an instrument program | 63 |
| recomputedVoices | voices whose pitch had to be worked out anew | 179 |
| pulseChanges | voices whose pulse width moved | 69 |
| filterChange | the cutoff moved | 95 |
| effectVoices | voices under a pitch effect in this row | 63 |
| arpeggios | of these, arpeggios | -37 |
| slides | slides after the row's first call | 52 |
| portamentos | portamentos after the row's first call | 66 |
| vibratos | effect vibratos after the row's first call | 214 |
| cellsAfterEffect | cells on a voice whose last row had an effect | 133 |
| effectNotes | effect cells that carry a note | 38 |
| bentVoices | recomputed voices whose pitch lies between two notes | 119 |
| bentOctaveShifts | octaves these lie below the frequency table's own | 12 |
| patternEnd | the call that ends a pattern | 97 |

Three counts come from the kernel, which reports them with every call
(`SIDCallTransport.soundingVoices`, `recomputedVoices`, `bentVoices` and
`bentOctaveShifts`): they mirror the player's dirty flag and its two ways
through the frequency lookup, which no register write shows. The others
follow from the trace's writes and the pattern cells.

A song with samples gets four counted additions on top, which are read off
the player's code rather than fitted: 45 cycles in every call, 66 in a call
that decodes a row, 85 where a sample starts and 25 where one stops. They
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

The weights are a least-squares fit to 6,891 calls: the seven parity fixtures
and the three bundled demo songs, measured in VICE 3.10 on 2026-12-10.

- Single calls: 46 cycles root mean square error; the worst misses are 342
  cycles too low and 136 too high, on calls far from a song's most expensive.
- The most expensive call of a song, which is what the check reports: between
  104 cycles too low and 51 too high over the ten songs.
- The same for each song from a fit that never saw it: between 110 too low and
  92 too high.

`SIDCallCostEstimator.tolerance` is therefore 150 cycles. The check blocks a
song only when the estimate less the tolerance exceeds the limit, and tells
the user to measure when the limit lies within the tolerance.

What the model does not see, and where its error comes from: the depth of an
effect vibrato (its multiplication loops), a slide that sits clamped at the
end of the table, and the order change at a position jump.

## Keeping it honest

- For the two songs with samples measured so far the estimate of the worst
  call is 34 cycles too low (`sid-parity-sample-voice`) and 10 too high
  (Digi Break); the groove fixture, whose four-value sample barely counts,
  is 77 too low.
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
python3 Studies/SIDCallCost/fit_call_cost.py --leave-one-out \
    /tmp/paulinche-sid-parity-projects/sid-parity-groove.paulinche=/tmp/paulinche-sid-parity-tests/sid-parity-groove \
    …
```

Give it every parity fixture and an export of every bundled demo song whose
`make parity` has run, each as `PROJECT.paulinche=EXPORT-DIRECTORY`. Copy the
printed weights, rounded, into `SIDCallCostEstimator.weights`, the measured
worst calls into `SIDTargetAnalyzerTests`, and the numbers above into this
note. `--worst 10` lists the calls the fit misses most, with their counts: the
place to look when a new term is needed. A new term needs its case in
`SIDCallCostEstimator.Term`, its name in the script's `TERMS` and a row in the
table above.
