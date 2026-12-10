# Pattern Effects of the SID Target

What an effect column does in a C64 song. The host kernel
(`SIDPlayerKernel`) and the 6510 player (`SIDPlayer.asm`) implement the same
rules; `make sid-parity-fixtures` compares them write for write, and
`SIDPatternEffectTests` holds the rules themselves.

A row lasts as many player calls as the song's speed or groove says; a call is
one PAL frame. "Call 0" is the row's first call.

## Units

- Pitch is counted in 1/256 semitones. The frequency table resolves 1/16
  semitone (6.25 cents), which is the unit of every slide rate.
- A voice has a pitch of its own, which starts at the note and which slides
  and the portamento move. It stays where they leave it until the next note.
- An instrument step with an absolute pitch (a drum's noise burst) ignores the
  note and with it slides, portamento and arpeggio. Vibrato still reaches it.

## Supported

| Effect | Name | What it does |
| --- | --- | --- |
| `0xy` | Arpeggio | Adds 0, `x` and `y` semitones in turn, one per call, starting with 0 on every row. Ends with the row. `000` is no effect. |
| `1xx` | Slide up | Raises the pitch by `xx` sixteenths of a semitone on every call after call 0. Stops at the top of the frequency table. No memory: `100` is no effect. |
| `2xx` | Slide down | The same downwards; stops at the bottom of the table. |
| `3xx` | Portamento | A note in the cell is not triggered: the pitch moves towards it by `xx` sixteenths of a semitone per call after call 0 and stops on it. `300` keeps the voice's last rate. Without a note it continues towards the last one. On a voice that never played, the note triggers. |
| `4xy` | Vibrato | A triangle around the pitch on every call after call 0. `x` is the speed: the triangle has 64 phases and advances `x` per call, so a period lasts 64/`x` calls. `y` is the depth: the peak is `y` eighths of a semitone. A nibble of 0 keeps the last value. The vibrato adds to the instrument's own. It starts at the centre, keeps its place across rows that continue it, also under a new note, and leaves no offset behind when a row ends it. |
| `Bxx` | Position jump | Continues at order `xx` after this row. |
| `Dxx` | Pattern break | Continues at row `xx` (written in decimal digits) of the next order. |
| `ECx` | Note cut | Shuts the gate on call `x`, so the envelope releases. A SID voice has no volume to cut; the release time is the instrument's. |
| `EDx` | Note delay | Triggers the cell's note on call `x`, with hard restart if the song uses it. If the row has no call `x`, the note does not play. |
| `Fxx` | Speed | Calls per row from this row on, `01` to `1F`. |
| `I00` | Note off | Shuts the gate on call 0. |
| `L00` | Legato | The cell's note takes over without a trigger: gate, envelope and instrument sequence run on, the pitch jumps. On a voice that never played, the note triggers. |

Slides, portamento and vibrato rest on call 0, as in ProTracker. A song at
speed 1 therefore never moves them.

## Refused

The compiler reports these as errors; nothing is ignored silently.

| Effect | Reason |
| --- | --- |
| `Fxx` from `20` | Tempo. The player is called once per frame and has no other clock. |
| `Cxx`, `Axy`, `5xy`, `6xy`, `7xy`, volume column | A SID voice has no volume register. Loudness is the instrument's envelope. |
| `8xx`, `9xx`, `E0x`, `E8x` | Panning, sample offset and filter switch belong to Paula. |
| `E1x`, `E2x`, `E3x`, `E4x`, `E5x`, `E7x` | Fine slides, glissando, waveform control and finetune are not specified for this target. |
| `E6x`, `E9x`, `EAx`, `EBx`, `EEx`, `EFx` | Pattern loop, retrigger, fine volume, pattern delay: deferred until their flow is specified and has a fixture. |
| `Gxx`, `Hxy` | Precise glide and rhythmic gate are defined on Paula periods and volumes. |
| Any pitch effect, `EDx`, `L00` on the sample voice | The sample voice has no pitch state to bend and no gate. `Bxx`, `Dxx`, `Fxx`, `I00` and `ECx` work there: `ECx` stops the sample at call x, and `EC0` keeps it from starting. |

## Cost

An effect that moves a voice's pitch makes the player recompute that voice's
frequency on every call. `Docs/sid-host-playback-parity.md` has the measured
numbers; a song that bends all three voices while it triggers notes with hard
restart can exceed the cycle target of a call, though not its limit.
