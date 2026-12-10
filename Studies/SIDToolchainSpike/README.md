# SID toolchain spike

Phase 0 of `SID_TARGET_PLAN.md`: proof that the C64 toolchain and the trace
path work before any SID player exists. Run it with `make sid-spike`.

`spike.asm` is a hand-written 6510 program, `run_spike.py` assembles it with
64tass, runs it headless in `x64sc` and verifies the SID write trace taken from
VICE's `dump` sound device. Build products go to `/tmp/paulinche-sid-spike`.

## Measured (2026-12-10)

64tass 1.60.3243, VICE 3.10 `x64sc`, PAL C64, display on, no sprites:

| Question | Result |
| --- | --- |
| Headless run | `-console -warp -debugcart`, about one second wall time including KERNAL boot and autostart |
| Trace source | `-sounddev dump` writes one `<cycle delta> <register> <value>` line per SID write, in order |
| Trace marker | writes to the unused registers `$1e`/`$1f` appear in the dump and are inert on the chip |
| Frame length | mean within about one cycle of 19,656 between calls; the polling frame sync jitters single calls by up to nine cycles |
| Hard restart | reset group, 300-cycle gap, trigger group: gap measured as exactly 300 cycles |
| Call cost | hard-restart call 363 cycles, sustain call 44 cycles, measurement overhead 23 cycles |

## Findings that shape the player

- **Call the player below the display.** From raster line `$fb` the VIC-II
  steals no cycles for about 6,800 cycles, more than twice the hard call
  budget. Called on lines 56 to 58 the same code measured a 343-cycle gap,
  because one badline steals 43 cycles from the delay loop. The parity harness
  therefore calls `play` at line `$fb`; a host program that calls it inside
  the display accepts that stretch.
- **The delay loop must not cross a page.** A taken branch across a page costs
  one extra cycle per iteration. `spike.asm` asserts this at assembly time and
  the generated player has to keep that assertion.
- **The marker carries the cost measurement.** CIA 1 timer A runs across the
  call and its raw value goes into the marker, so one dump file holds the
  ordered writes, the call boundaries and the cycle cost. Call 0 runs an empty
  routine and yields the overhead to subtract.
- **`-debugcart` ends the run.** A write to `$d7ff` exits the emulator with
  that value as its status, so a finished trace does not wait for
  `-limitcycles`, which remains the guard against a hung program.
