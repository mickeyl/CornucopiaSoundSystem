# Importing from the High Voltage SID Collection: Feasibility

Findings of 2026-12-10, measured on HVSC #83 (59,886 files). They answer one
question: can the SID target import whole HVSC songs, or only sounds?

**Verdict.** Whole-song import is not realistic as a general feature. Sound
import from register traces is, and it is the right first version of the
"HVSC Trace Lab" (Phase 10 of `SID_TARGET_PLAN.md`).

The numbers below come from the scripts in `Studies/HVSCSurvey`. They are
heuristics over frame-end register snapshots, good for orders of magnitude and
not for decimals. Statements about other tools rest on their own
documentation.

## Why whole songs do not import

A `.sid` file is 6510 machine code with its own player routine and no common
pattern format. A tune can only be run, not parsed.

- Players: 537 families were identified with the public SIDId signatures. Six
  cover 62% of the collection: DMC 17.9%, GoatTracker 14.6%, Music Assembler
  10.7%, MoN 7.2%, JCH NewPlayer 6.1%, SoundMonitor 5.8%. 2.2% stay
  unidentified. Per-player importers would each be a reverse-engineering
  project.
- No existing tool goes from an arbitrary `.sid` to an editable song with
  instruments. The closest are trace tools that yield notes or MIDI, and
  decompilers for one player.
- A transcription of the register trace would have to invent what the file
  does not hold: patterns, an arrangement and instruments. Its result would be
  unfaithful for most tunes, for the reasons in the next section.

## What the instrument model cannot express yet

Measured on 1,099 traced tunes of the easy kind (PSID, one call per frame,
PAL, one SID):

| Finding | Share |
| --- | --- |
| Uses the filter | 78% of tunes |
| Cutoff moves in other ways than one linear sweep | 69% of the tunes that use the filter |
| Pulse width follows an arbitrary table | 27% |
| Pulse width runs on across notes instead of restarting | 34% |
| Pulse sweep begins downwards | 25% of the notes with a moving pulse |
| Test bit set together with the gate at the end of a frame | 58% |
| Envelope registers change inside a note | 15% |
| Waveform program longer than 32 frames | 8% |
| Note onsets lie on a constant speed or groove grid | 92% |
| Fits the model as it is on every criterion | 19% |
| Fits on everything except pulse and filter | 76% |

Pulse and filter tables are the lever, not the exotic cases. In the model the
survey measured against, the pulse width restarted on every trigger and
always rose first, the filter had one linear sweep with a fixed resonance and
mode, a step had no test bit, and the envelope belonged to the instrument.

Since 2026-12-10 the model has pulse and filter tables (segments that set or
move, a loop, a filter row that changes resonance and mode), tables that
carry on across the notes of an instrument, and a test bit per step; see the
groundwork outcomes under Phase 10 in `SID_TARGET_PLAN.md`. Of the rows above
that leaves the envelope inside a note (15%) and waveform programs longer
than 32 frames (8%). The shares were not measured again: the 76% is what the
survey predicted for a model with tables, not a result of the new one.

## What the sound import measures (2026-12-11)

The first version of the import exists, and it measures itself: the fitted
instruments play the tune's own notes and the registers are compared with the
recording call by call. On 200 files drawn at random from the whole
collection (not only the easy kind), 60 seconds each:

- 162 imported, 38 (19%) refused because the tune does not call its player
  once per frame, none failed.
- 69.9% of all compared calls match in every register, 76.6% in the voice
  registers when the filter is left aside. For the median tune that is 73.3%
  and 80.6%.
- By part: control 99.7%, envelope 98.0%, pulse width 88.2%, pitch 82.9%,
  filter 67.7%.

So the prediction was of the right size, and the list of what is missing
changed. Envelope changes inside a note cost 2% of the calls, not the 15% of
tunes the survey counted. What costs most is pitch that leaves the semitone
grid (detuned instruments, slides, frequency vibrato) and filters that move
on their own across a tune. `SID_TARGET_PLAN.md`, Phase 10, has the table and
the candidates for further model growth; `Studies/HVSCSurvey/soundimport.py`
repeats the measurement.

The first of those candidates is built: a fine tune per instrument. With it
the same sample gives 72.1% of all calls and 79.0% of the voice registers
(median tune 75.2% and 83.9%), pitch 85.7%.

Two further limits concern songs and not sounds. Patterns span all channels,
where most C64 players keep a sequence per voice with transposition, and
slides and vibrato rest on the first call of a row, so a transcription at one
row per frame would lose every pitch effect.

## What the collection looks like

- 93.8% PSID and 6.2% RSID; 89% are flagged PAL; 0.5% need more than one SID.
- PSID, played from the vertical blank, PAL, one SID and a play address:
  73.9%. That is the set a first version can take.
- About 4.5% of the PSID tunes are multispeed and about 6.7% run at 60 Hz.
  RSID tunes were not measured; most sample playback lives there.

## Existing tools

- [siddump](https://github.com/cadaver/siddump): 6502 core of its own, prints
  registers and notes per frame.
- [SIDdecompiler](https://github.com/Galfodo/SIDdecompiler): emulation trace
  to relocatable assembly, not to music data.
- [sidreloc](https://www.linusakesson.net/software/sidreloc/index.php):
  relocation by emulation.
- [SIDId](https://github.com/cadaver/sidid): player identification by
  signature.
- [desidulate](https://github.com/anarkiwi/desidulate): VICE dump to sound
  fragments per gate, then MIDI or instrument tables entered by hand. The
  closest relative of a sound import; archived.
- [sidtool](https://github.com/olefriis/sidtool),
  [ChiptuneSAK](https://chiptunesak.readthedocs.io/en/latest/sid.html),
  [XSID](https://github.com/M3wP/XSID): notes or MIDI only.
- [sid2sng](https://github.com/2bt/sid2sng),
  [pygoattracker](https://github.com/anarkiwi/pygoattracker): decompile
  GoatTracker-packed tunes back to `.sng`. GoatTracker only.

## Rights

HVSC's own disclaimer states that every tune is copyrighted and that use
beyond private enjoyment needs the author's permission. An import tool for
files the user supplies is fine. HVSC files, traces of them and songs converted
from them must not ship with the app. Factory presets derived from traces would
be a grey area: prefer original designs and record the provenance of anything
else. This is an engineering reading, not legal advice.

## Recommended first version

Sound import, in this order:

1. Grow the instrument model, with the kernel, the 6510 player and parity
   fixtures in step: a pulse table, or at least a start direction and a
   free-running mode; a filter table per step; a test-bit flag per step.
   Done on 2026-12-10.
2. Capture traces with `vsid -sounddev dump`, reusing the parity parser,
   restricted to PSID, vertical blank, PAL and one SID. This needs no 6510
   core in the app.
3. Segment the trace by gate, normalise the pitch, remove duplicates and map
   each sound to a `SIDInstrument` with a confidence score.
4. Keep the raw `CapturedSIDPerformance` next to the approximation, so both
   can be heard side by side.

Not in a first version: whole-song transcription, multispeed and 60 Hz tunes,
RSID, sample playback, more than one SID, envelope changes inside a note.

Later options: a `.sng` importer for GoatTracker, the only parser route with
real coverage (about 15% through the decompilers above), whose table commands
would still have to be refused or baked into instruments; and raw trace
playback through the kernel's chip path, which plays a tune faithfully but
leaves nothing to edit.

Estimates, not commitments: three to five weeks for the sound import including
the model growth; two to three months for a whole-song transcription that
would still be unfaithful for most tunes.
