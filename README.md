# CornucopiaSoundSystem

CornucopiaSoundSystem is a native macOS tracker, instrument editor and realtime
playback engine in the spirit of the Amiga. It is built around a fast tracker
workflow — dense pattern editing, immediate keyboard control, realtime
recording, sample and wavetable instruments — and treats Native Instruments
Komplete Kontrol MK2 and MASCHINE MK3 controllers as first-class surfaces via
[CompleteControl](https://github.com/mickeyl/CompleteControl). Songs can be
exported to a real 68000 player and verified on an emulated Amiga 500.

The app presents itself as *Cornucopia Sound System II*; inside the code base
it still goes by its working title, Paulinche.

![Splash artwork](Sources/PaulincheApp/Resources/splash-app.png)

## Install

Version 1.1.0 and later are distributed as signed, notarized apps for Apple Silicon
and macOS 26 Tahoe or later:

```sh
brew install --cask mickeyl/formulae/cornucopia-sound-system
```

Or download `CornucopiaSoundSystem-1.1.0-macos-arm64.zip` from
[GitHub Releases](https://github.com/mickeyl/CornucopiaSoundSystem/releases),
unzip it and move `Cornucopia.app` into Applications. Playback, editing and import
work without installing Homebrew libraries or the hardware daemon. Hardware
integration additionally needs the CompleteControl daemon.

To uninstall the app, run `brew uninstall --cask cornucopia-sound-system`.
Project files are kept. `--zap` additionally removes the app's preferences.

### Build a distributable app

`make release` builds the optimized app, bundles its runtime libraries from
Homebrew's macOS 26 bottles, checks their deployment floor, signs with Developer
ID, notarizes using the `NOTARIZE` keychain profile, staples the ticket and writes
`.build/release-dist/CornucopiaSoundSystem-<version>-macos-arm64.zip`.
It does not publish to GitHub. Run `python3 Scripts/release-macos.py --help` for
signing and output overrides. The release bundle uses
`media.vanille.CornucopiaSoundSystem`; development builds keep their separate ID.

## Why

Trackers shaped how a whole generation made music: four Paula channels, a
handful of 8-bit samples and a hex grid were enough for songs that people still
remember. Modern DAWs are far more powerful, yet they have lost much of that
directness — the immediacy of typing notes into a pattern while it plays.

CornucopiaSoundSystem is our attempt to bring that workflow to a current Mac
without pretending the last thirty years did not happen:

- a tracker that feels like a tracker, but with undo, realtime recording,
  per-instrument previews and a proper macOS user interface;
- wavetable instruments whose filter sweeps, ring modulation and envelopes are
  baked into frames, so they sound **identical** on macOS and on a real OCS
  Amiga — verified tick by tick against an exported 68000 player;
- hardware you can play: the displays, encoders, pads and key lights of a
  Komplete Kontrol or MASCHINE controller become a tracker front panel.

It started as a personal project to revisit our own Amiga modules from the late
eighties and grew into a complete instrument. We are publishing it in the hope
that it is useful — or at least fun — for others who miss the sound and the
workflow of that era.

## Screenshots

![Main window with the bundled Vector Flight demo](Docs/images/main-window.jpg)

*The main window with the bundled* Vector Flight *demo: library, arrangement
and instruments on the left, the pattern editor in the centre.*

![Komplete Kontrol S61 MK2 showing the pattern editor](Docs/images/komplete-kontrol-mk2.jpg)

*The pattern editor on a Komplete Kontrol S61 MK2.*

![OCS showcase player running in FS-UAE](Design/OCSShowcase/fs-uae-showcase-full.png)

*An exported song running on an emulated PAL Amiga 500.*

## Requirements

- macOS 26 or newer and Swift 6.2 or newer;
- Homebrew `libxmp`, `freetype` and `harfbuzz`
  (`brew install libxmp freetype harfbuzz`);
- optional: a Komplete Kontrol S-Series MK2 or MASCHINE MK3 together with the
  CompleteControl daemon, or CompleteControl's hardware simulator;
- optional, for the Amiga export: `make ocs-tools-install` and a legally owned
  Kickstart ROM.

[CornucopiaCore](https://github.com/Cornucopia-Swift/CornucopiaCore) and
CompleteControl are resolved from GitHub. Sibling checkouts next to this
repository take precedence, which is convenient when working on them in
parallel.

## Example Modules

`Examples/Modules` contains a few original ProTracker modules from the late
eighties (*b.o.traps*, *beyond heaven*, *christina*, *elecdance* and
*techno-club*) to try the importer and the OCS export with. Open them via
**File > Open…** or inspect them on the command line:

```bash
swift run paulinche inspect-mod Examples/Modules/bo_traps.mod
```

## Build And Run

```bash
make
make test
make run
```

`make run` builds and refreshes `.build/Paulinche.app`, signs the local development bundle, sets tracing used by the hardware diagnostics, and opens the app. TRACE logging runs as a flight recorder: entries stay in a RAM ring buffer (no log I/O during operation, so timing-sensitive behavior stays undisturbed) and only reach `/tmp/paulinche.log` when flushed — via `kill -USR1 $(pgrep -x Paulinche)` (last 30 s, original timestamps) or automatically when an `.error`/`.fault` entry is logged. `PAULINCHE_RING_KEEP` overrides the window in seconds; `PAULINCHE_RING_KEEP=0 make run` restores direct (live) file logging. `/tmp/paulinche-middleware.log` receives CompleteControl client output as before. Override the paths with `PAULINCHE_LOG` and `PAULINCHE_MIDDLEWARE_LOG`. The target delegates to `Scripts/run-paulinche-app.sh`; use the Makefile as the public command surface.

## Bundled Demo Projects

**File > Open Demo Project** opens one of seven editable songs: three for the
Amiga's OCS and four for the C64's SID. Opening one checks for unsaved changes
and creates an independent project.

- **Glass Tide** (38.4 seconds) plays every voice from sample-window banks:
  scans of up to 150 windows through computed PCM, one window per tick, plus an
  arpeggio whose overlapping windows ship as one shared span on OCS.
- **Tied Lines** (35.8 seconds) plays a rolling line first retriggered, then
  tied with the native `L00` legato tie. A lead mixes ties and glides, and an
  arpeggio ties across chord changes.

Both pass a complete tick-exact OCS parity run on a PAL A500 emulator, with at
most 19 raster lines. Their generator lives in `Studies/FactoryDemos`.

The four C64 songs each show one side of the SID target:

- **Pulse Runner** (6581, 46.0 seconds) uses instruments alone: a pulse lead
  with a width sweep and delayed vibrato, a bass that sweeps the filter shut on
  every note, and a third voice that is drum kit and chord player in turn.
- **Glide Path** (8580, 46.0 seconds) plays one theme four ways through the
  effect column: plain, glided with portamento and vibrato, tied, cut and
  delayed, and bent with slides, over `0xy` arpeggios.
- **Ring Station** (6581, 32.3 seconds) has bells ring modulated by the bass
  voice and a sawtooth hard synced to the tune, in an arrangement with a
  repeated order, a ritardando and a jump past the intro.
- **Digi Break** (6581, 46.0 seconds) uses the fourth voice: a sampled kick,
  snare and hat clocked through the volume register over bass, lead and chord
  stabs, and a looped choir tone that is held, cut and stopped.

All four match the 6510 player write for write over the whole song in VICE.
Play one on the emulated C64 with **Target > Play in C64 Emulator**, or write
it as a `.sid` file for SID players with **Target > Export SID File…** (a PSID,
or an RSID when the song uses samples; `make sid-file PROJECT=…` from the
shell, which also checks the file in `vsid`). Their
generator lives in `Studies/SIDDemos`.

Drop a `.sid` file on the tracker or choose **File > Import SID Sounds or Song…**
to start recording in the SID Sound Lab. By default the tune runs for
90 seconds in `vsid` (VICE), every write to the SID is recorded, and each
voice is cut into sounds from one opening of the gate to the next. Sounds that
behave alike become one instrument: envelope, waveform and arpeggio steps,
pulse and filter tables, vibrato.

An open C64 song stays unchanged during analysis. For an Amiga song, the
app offers to save any edits before switching to an empty C64 song.
The lab lists the sounds, most used first,
each with the share of the tune's player calls its instrument repeats, split
by control, envelope, pitch, pulse width and filter. Next to that are two
strips to listen to: the tune's own longest note with the sound, alone on the
chip, and the instrument playing the same note. **Compare the Whole Tune**
does the same for the recording and all instruments together. Another subtune
or length is one **Record Again** away. From there, **Open Sound Collection**
makes a song of the chosen sounds, with one pattern per instrument that plays
it at the note and length the tune used, and **Add to Song** adds them to the
C64 song that is open.

**Import Song (Experimental)** opens the recording as an editable C64 song.
It uses every detected sound regardless of the selection. Recording starts at
the chosen subtune and defaults to 90 seconds. The project starts at the first
detected event and loops the captured interval. Pattern boundaries and speed
are inferred. Identical blocks share a pattern, so editing one changes every
occurrence. Check the lab for approximate slides, skipped events and export
limits before opening. The whole-tune comparison auditions the fitted notes
before conversion to tracker rows.

To save the arrangement from the shell, use `--arrangement`. The optional
`--output` flag saves a separate collection of instrument examples.

```bash
swift run paulinche import-sid-sounds /path/tune.sid --seconds 180 --arrangement /tmp/song.paulinche
```

Volume-register digis (including Galway-style counters and two-level digi
waves) are separated from the three SID voices before fitting. The melodic
stream must still pass the ordinary one-call-per-frame check. Recognised digi
bursts become sample instruments for channel 4, with selectable A/B rows in
the lab and listening report and their own showcase patterns in the saved
project. They are integrated to the existing sample voice's fixed rate and
packed to 4 bits; this conversion is not bit-exact. Similar repeated bursts
are grouped conservatively, so different rates or phases can remain separate
variants. Register fit percentages still describe the three chip voices,
not digi fidelity. Other digi techniques and non-frame-locked melodic players
remain outside this importer.

How close an instrument comes is measured, not guessed: the instruments play
the tune's own notes and the registers are compared with the recording call by
call. From the shell,

```bash
make sid-import-sounds SID=/path/tune.sid OUTPUT=/tmp/tune-sounds.paulinche RENDER=/tmp/tune-ab
```

For an app-free listening report of every individual sound:

```bash
swift run paulinche import-sid-sounds /path/tune.sid --song 1 --seconds 180 --report /tmp/tune-baseline
open /tmp/tune-baseline/index.html
```

The standalone HTML embeds both WAVs per sound, switches A/B at the same time
position, and plots frequency and pulse width without smoothing. A is the
isolated recorded voice; B is the current fitted instrument, not a future
improved version. Both use the Sound Lab renderer, at the same output scale
without individual loudness normalization. Scores describe the occurrences
in the tune, not only the isolated example. The report names limitations
such as a missing ring/sync partner or a free-running table starting over.
The folder also holds WAVs and a manifest with the source hash, subtune,
example positions, scores and fitted instruments. Keep a separate output
folder per revision for later before/after comparisons; sound numbers may
change when grouping changes, so match examples by voice and start call.
When a simple slide has sufficient evidence to be separated from an instrument,
C plays the fitted instrument with that performance slide; B remains the bare
instrument. `score` measures the instruments without performance slides;
`performanceScore` measures the reconstructed performance. `--json` also
includes measured pitch segments, the number of truncated sequences, and a
`literalPitchScore`/`literalPitchSounds` baseline fitted to the same recording
without removing slides. `--literal-pitch` disables that removal for a run.
A steady held note of the same timbre must exist before a slide is removed;
noise, changing waveforms, multiplexed pitches and curves that the existing
slide rates cannot follow are left alone. No gate events are merged.
One directed glide followed by an internal note jump may also be separated
when a steady timbre counterpart exists. Internal legato notes preserve the
gate and envelope; slow slides can increment on alternate calls. These use
the existing slide/legato semantics. JSON reports `performanceLegatoEvents`;
the listening manifest stores the example's `legatoNotes` and slide stride.
The C trace includes these events, and the report explicitly identifies any
remaining held-tail modulation error. The saved project still contains
instruments, not a transcription of the tune's arrangement.
After an accepted internal note, a small held-tail motif may also become
performance slides when at least three periods repeat within the fitting
tolerance. The report measures that example's held tail separately. This
keeps the repeating movement out of the shared instrument; it does not add
a new instrument table or an exported player feature.
Generated tunes, captures and listening reports stay outside the repository.

For the compact pitch-curve listening study, add `--pitch-prototype` to a
`--report DIR` invocation. On eligible truncated sounds, C plays an explicitly
experimental curve through the same kernel and reSIDfp, with independently
fitted control steps. The manifest includes the curve, a proposed packed
payload size, and separate held-call scores for its learning example and
the other occurrences, replayed without refitting. Curves compare 1, 2, 4
and 8 interleaved phases; each phase uses signed pitch/rate segments and an
optional loop. This option changes neither the actual import nor saved
projects or C64 exports. Payload estimates exclude control steps, player
code and working state; target cycle costs are not measured yet. A perfect
pitch score does not promise a perfect sound: dynamic ADSR changes, pulse,
filter and neighbour-voice limitations remain visible in the report.
The experimental C audition also reconstructs sparse ADSR register changes
from its example, so a release clear does not leave a sustained static tone.
Those envelope changes are explicitly host-only too and excluded from the
proposed pitch payload count.

The `make sid-import-sounds` command above
prints that share per instrument and part (control, envelope, pitch, pulse
width, filter) and, with `RENDER`, writes `recorded.wav` and `imported.wav`
for a comparison by ear. Tunes that call their player more than once a frame,
run at 60 Hz, play samples or need a second SID are refused. A filter that
moves on its own across a whole tune, slides and envelopes that change
inside a note are not modelled yet and show up as mismatches. An instrument
that plays off the note comes back with its fine tune. Imported instruments are for your own study and use of files you
have the right to use; nothing from the High Voltage SID Collection ships with
the app.

**Vector Flight** is the four-channel OCS study (38.4 seconds). Its arpeggio now runs a resonant filter/ring-modulation
sweep across note attacks, with matched bank levels and a further nominal 7 dB
gain lift. It sustains until the chord changes; the punchier drums and
beat-anchored lead are included.
All nine synth instruments and their generated attacks are embedded. No sample library
or download is required. Opening it checks for unsaved changes and creates an
independent project; Save asks for a destination so the bundled original stays intact.
The score, generator and OCS validation evidence live in `Studies/VectorFlight`.
In the synth editor, **Modulation > Song Bank Motion** edits a song-wide bank
position timeline with linear ramps, holds and an optional loop. Its first
12.8-second opening in Vector Flight crosses two patterns; chord changes leave
the ride running. Pitch and volume envelopes retain their own note clocks.
The prior **Timbre Sweep > Bank Clock > Pattern** mode remains available.
The current demo measures at most 21 raster lines on a PAL A500 OCS emulator
with 512 KB Chip RAM; a four-channel song-modulation stress fixture measures
26, below the hard ceiling of 30. Actual hardware remains untested.

## Audio Output

**Target > Audio** chooses the device Cornucopia plays through: the system default
(which follows macOS) or any connected output device. The list updates as devices
come and go. A chosen device that is unplugged falls back to the system default
and is used again when it returns; the choice persists across launches.

## Workflow Model

- The command layer is the source of truth for tracker actions. Keyboard shortcuts, menu items, mouse gestures, and CompleteControl events should route through shared commands or narrow app-model workflow methods.
- Keyboard focus cycles through library, arrangement, instruments, and pattern. Cursor, page, home/end, return, shift-return, and backspace/delete are interpreted relative to the focused area.
- Pattern backspace/delete clears the selected rectangle, or clears the current cell and advances by the current step size when no rectangle is active. Arrangement and instrument deletion require confirmation. Library entries stay on disk.
- Arranger range actions follow macOS context semantics: right-clicking inside the active selection targets the whole range ("Delete/Duplicate N Positions"), outside it just that tile. Range duplication copies positions (same patterns); the single-tile Duplicate copies the pattern. Deleting a range that covers every position replaces the arrangement with one fresh empty position under a **new** pattern id — existing pattern data is never silently emptied; destroying data is exclusively Clear Arrangement's opt-in checkbox.
- Record arms input only. It never changes the loop mode or playback range. Step-record writes MIDI notes when playback is stopped; realtime record happens while playback is running.
- Loop cycles independently through Off, Pattern, and Arrangement. Pattern repeats the current arrangement position; Arrangement repeats from the playback start through the end of the arrangement. A mode change during playback governs the next pattern boundary without restarting transport.
- With Loop Off, realtime recording follows the arrangement across positions and writes into the pattern referenced by each position. Repeated references still edit the same shared pattern by design.
- Command-clicking Record in the app or pressing Shift-Record on CompleteControl hardware arms recording, plays a one-bar count-in, then starts realtime playback on the exact next audio sample.
- Live edits should remain audible. Pattern edits, arrangement edits, and instrument parameter changes must refresh the realtime playback engine while playback is active.

## Reference Video

Open **View → Reference Video…** (Option-Command-V), choose an intro video,
then use the normal tracker transport or hardware PLAY/STOP controls. The
separate, resizable window follows audio-rendered time, including tempo changes,
MOD flow effects, and transport loops. Selecting a row while stopped previews
its corresponding video position; Play from Cursor starts both there.

Video audio is muted. The offset is measured in seconds: positive values skip
video lead-in, negative values hold the first picture until the video starts.
Compressed video runs continuously at normal speed between audio-clock updates.
Playback is anchored to the host clock after seeks; delayed UI updates do not
trigger seeks or speed changes. Transport jumps and substantial drift use
tolerant seeks, and stopped cursor changes coalesce into one precise decode
request at a time. AVPlayer retains its automatic system decoder selection.

Use **Choose Start…** in the video window (or **View → Choose Video Start…**,
Option-Command-0) to skip an emulator boot sequence without re-encoding. Browse
with the slider, preview the video by itself, or enter a precise source position
in seconds; then choose **Set Zero** or start the song to apply and save it.
**Cancel** keeps the previous start. The selected source picture becomes song
time zero. The project offset is applied relative to this start; a negative
offset holds the chosen intro picture rather than showing the boot sequence.

The start is saved automatically to `<video filename>.paulinche-video.json`
beside the movie. Copy or rename both files together to preserve it. The sidecar
contains the source duration and size so replacing the video does not silently
reuse an incompatible start. Write errors stay visible and leave the selection
open for retry. **Reset Start** saves a start of zero without deleting the movie
or sidecar. No video bytes or resource forks are changed.

The video stays external. Its file bookmark and offset are remembered locally
for saved `.paulinche` projects, outside the portable song data. After importing
a MOD, save a native project to retain the association. Use **Choose Video…** to
relink a missing or moved file. Repeated rows use their first occurrence when
positioning from the editor; playback follows every repeat continuously.

## Pattern Selection And Clipboard

Pattern selections are contiguous rectangles of complete cells across rows and channels.

- Drag across the grid in any direction to draw a rectangle. Shift-click extends the existing rectangle to another cell.
- Command-drag moves one complete cell to another row or channel; Command-arrow keys move the selected rectangle, or the focused cell when there is no selection, one step in any direction.
- Shift-Up/Down changes the selected row span; Shift-Left/Right changes its channel span. Command-Shift-Up/Down selects the current channel from the focused row through the first/last pattern row. Option-Shift-Up/Down extends the selected rows across every channel.
- Cut, Copy, Delete, transpose, and other range-aware edits operate only on cells inside the rectangle. Select All covers every row and channel in the current pattern.
- Copied blocks retain their width and height, not their original channel numbers. A block copied from channels 3–4 can therefore be pasted at channel 1 to fill channels 1–2 at the new row position. Paste clips cleanly at the pattern's right or bottom edge.
- Range-aware composition tools use the rectangle's row span on the clicked channel. Recipes defined by a destination note, such as Glide to Next Note, continue to derive their range from that note.
- Convert Selection to Legato connects consecutive selected notes independently in every selected channel with a short one-row glide. It can either suppress each destination retrigger or glide into the destination and preserve its retrigger.

## Pattern Overlays

The pattern grid includes host-side visual analysis overlays that make channel state readable without changing target playback.

- Ghost flags show when a triggered note keeps occupying a channel, where another note cuts it, and when a loop or long sample continues beyond the visible pattern.
- Per-channel waveform lanes sit before the note column and can be switched in View > Pattern Overlays between Energy and Waveform. Energy shows estimated sample impact; Waveform shows signed min/max amplitude around the lane center. Louder buckets draw more intensely in both modes.
- The sum lane next to the row numbers combines all channel lanes, giving a compact view of the audible pattern shape across the whole mix.
- These overlays are editor-only aids. OCS/target export still uses its performance-oriented player data, not the UI analysis.

## Library

The Library sidebar pane is a focused browser for instrument material.

- Import a library root directory from the folder button or by dropping a folder onto the Library pane. The selected root is persisted in user defaults and rescanned when the app starts.
- The scanner walks the root directory for common audio sample formats (`wav`, `aif`, `aiff`, `aifc`, `caf`, `flac`, `mp3`, `m4a`, `aac`, `au`, `snd`, `wave`) and Cornucopia/Paulinche instrument JSON files.
- Use search, arrow/page/home/end navigation, Return to preview the selected entry, and Shift-Return for looped preview when the selected sample has loop metadata. Note keys audition the selected library entry chromatically at the current edit octave.
- Drag a library entry, or any supported sample file, into Instruments to create an instrument in the current song. Dropping supported files directly on the Library pane imports them as instruments; dropping a folder sets it as the library root.

## Instruments

CornucopiaSoundSystem supports sample-based and wavetable-based instruments.

- Sample instruments support loaded audio, start offsets, loop points, default/root tuning, output level, and pitch/start/volume variance.
- Wavetable instruments support frame data, generated chip waveforms, PWM, vibrato, frame scan, tremolo, envelopes, noise burst, output level, and pitch/start/volume variance.
- Instrument editor changes update audition playback immediately and update active realtime voices by instrument identity.
- A C64 instrument moves its pulse width and the filter with tables: segments that set a value or add to it for a number of player calls, with a loop, and optionally carrying on across the notes of the instrument like a free-running LFO. A filter segment can change resonance and mode with the cutoff. Sequence steps can set gate, ring modulation, sync and the test bit.
- C64 songs come with a factory library of 58 chip instruments (leads, basses, keys, pads, chords, drums and effects, among them silent modulators for ring modulation and sync): **Instruments > Add Factory SID Instrument**, or the library button next to the instrument list's plus. `make sid-factory-tour` plays all of them through the VICE parity harness. In the instrument list a SID instrument shows one second of its sound, rendered through the chip emulation under the song's chip settings: a note held and released. The play button and Return play that note.
- **Timbre Modulation > Pitch / Volume Sequence** gives each synth instrument up to 32 editable steps: pitch offsets from -24 to +24 semitones and volume scales from 0 to 64. Both lanes share a 1-16 PAL-tick step clock. Play an introduction once, loop from any step, or hold the final step. Notes restart the sequence; hybrid patches start it at the wavetable body. Existing envelopes still apply. Beat-synced LFO rates remain synchronized in duration, with note-relative phase while a sequence is enabled. Changes support undo, live playback, keyboard entry, and the hardware PITCH / VOLUME page.
- Sequences compile into the existing four-channel OCS tick tables. Target Lab checks their Chip RAM use and the 4096-entry table limit; the OCS player exporter rejects larger combinations. Use matching sequence/LFO periods to keep tables compact. [Sequence Workshop](Studies/InstrumentSequences/Sequence%20Workshop.paulinche) is a small independent example.

### Attack clicks on fast retriggers

A new note hard-cuts whatever the channel voice was still playing — exactly
like Paula on the Amiga. The audible "click" at a note start is the amplitude
step between the old voice's momentary value and the new waveform's first
sample. From silence that step is constant, so slow lines click identically
every time; on fast retriggers (16ths into a still-decaying tail) the step
depends on where the previous tail happens to be at the cut and varies
between double the silent click and exactly zero. This is authentic OCS
behavior, deliberately not smoothed by the engine. If an instrument needs an
*identical* transient on every hit, design it in: start the waveform cycle at
a zero crossing (removes the step entirely), give the instrument a PCM attack
segment (phase-independent, identical every trigger), or make the pitch
envelope chirp strong enough to dominate the variable step.

## Module Support

Module import uses libxmp where available and maps supported tracker data into the native project model. CornucopiaSoundSystem imports tracker modules but does not export ProTracker MOD; native `.paulinche` projects may represent more than classic MOD files can.

Useful smoke checks:

```bash
swift run paulinche inspect-mod Examples/Modules/bo_traps.mod
swift test
```

Keep `bo_traps.mod` in the smoke set because it exercises unsigned 15-sample MOD import, high periods, and sample loops.

### Hippel modules

The Hippel and TFMX importers were contributed by Martin "The Equalizer" Leissler. Both conversions run outside the UI thread, with a cancellable import dialog. Editing and transport are paused until completion; cancelling or failing an import keeps the current song and its undo history.

Jochen Hippel's Amiga music imports from TFMX modules (`.hip`, replay code and data in one file) and COSO modules (`.hipc`); the Amiga naming (`hip.Title`, `hipc.Title`, `hip7.Title`) works too. Hippel instruments are programs rather than samples: a volume sequence and a frequency sequence that start samples, step through transposes, loop and add vibrato. The importer replays each program the song uses (a port of NostalgicPlayer's Hippel player, MIT) and builds:

- one sample instrument per distinct sample and volume sequence, with the sequence as its volume envelope (tick for tick at tempo 125);
- notes with their exact Paula period, one pattern per song position;
- `0xy` for three-step chord sequences, `4xy` for Hippel's triangle vibrato, `Gxx` glides at Hippel's portamento rate, `L00` for legato notes, for held notes a position transposes and for programs that start no sample (they carry the running sample on at their own volume sequence, which the volume column follows), `EC0` for silent programs;
- a rendered sample for programs that chain several samples or step through fixed pitches;
- a wavetable instrument for each COSO sample slide (`E5`/`E6`): a window bank that follows the sliding window tick by tick, the volume sequence as a step sequence, and a sample the program plays before the slide as a PCM attack (a window that holds still but is too long to tune as a wavetable frame is rendered together with the sample in front of it);
- a wavetable with a tick table for programs that step through waveforms or pitches faster than pattern effects can follow (arpeggiated chip voices, slides across several samples): every tick names its frame, pitch and volume, one table per trigger note where the program depends on the note.

Seven-voice modules (`.hip7`, TFMX and COSO) become seven-channel songs at the mixing player's own tick rate. They can be played, edited and saved as native projects on macOS. OCS export is limited to four channels: Target Lab and both exporters reject songs with more channels. The conversion report lists everything that had to be approximated. Atari ST (`.sndh`) modules and COSO modules with external `.samp` files are refused.

```bash
swift run paulinche inspect-hippel "hip.Title" [--subsong N]
swift run paulinche convert-hippel "hip.Title" Title.paulinche [--subsong N]
swift run paulinche render-hippel "hip.Title" reference.wav [--subsong N] [--stems]
```

`render-hippel` plays the module itself through the ported player, sampling without interpolation as Paula does, so a conversion can be compared by ear or per voice (`--stems` writes one WAV per channel). The app's Import Module command and opening a `.hip`/`.hipc`/`.hip7` file import the first sub-song. `Studies/EnchantedLand` transfers one COSO song by hand onto wavetable instruments with step sequences and window banks; the importer builds such instruments automatically for sample slides and covers every TFMX and COSO player variant NostalgicPlayer recognises.

### TFMX modules

Chris Hülsbeck's TFMX songs (and those of other TFMX composers) import from an `mdat` file and the `smpl` file beside it (`mdat.Title`/`smpl.Title`, `Title.mdat`/`Title.smpl`, `.tfx`/`.sam`), or from a single TFHD file. TFMX sounds are macros: small programs that start samples, change pitch and volume every tick, loop through sample windows and even rewrite sample memory. The importer replays the whole song with a port of TFMXreplay (MIT) and builds the song from what Paula played:

- one channel per voice (seven for 7V songs, timed as the Amiga plays them: the hardware voices start late in the tick, the mixed voices with the mixer), one pattern per song position, every note at its row with the exact Paula period;
- a sample per sound: the bytes Paula read for a note, re-timed to the period the note mostly plays at, ending on the loop Paula held. Plain samples stay byte for byte; vibratos, arpeggios, sample switching and rewritten (SID) memory are baked in and loop over whole cycles, in step with the song. A note that plays well above its main pitch (a sweep down from high up) gets two or more frames per byte, so its fast stretch keeps its overtones; a sweep too long to bake whole loops back over a stretch the note goes on like;
- the volume curves of the notes that share a sound as envelope variants, the curves most of the song plays first;
- `9xx` for notes that only change the pitch or volume of the sound already playing, and a volume of 0 where a note sounds nothing (its macro only turns the volume down or stops the sample), which silences the voice as on the Amiga.

```bash
swift run paulinche inspect-tfmx mdat.Title
swift run paulinche convert-tfmx mdat.Title Title.paulinche [--subsong N] [--report]
swift run paulinche render-tfmx mdat.Title reference.wav [--subsong N] [--seconds S] [--trim S] [--stems]
swift run paulinche trace-tfmx mdat.Title [song] [ticks]
```

`render-tfmx` plays the song through the replayer port and Paula without interpolation, for comparisons by ear or per voice; `--trim` drops the lead `convert-tfmx` reports (the conversion starts its first notes on the row), so both start together. `trace-tfmx` prints the replayer's Paula writes in the format of TFMXreplay's `tfmxtrace`; the port reproduces all of TFMXreplay's expected test traces. The app's Import Module command and opening an `mdat` file import the first sub-song.

## OCS PAL Playback And Budget

The exported OCS player and the macOS Chip playback path share PAL timing. A song groove is counted in 50 Hz VBlank ticks on both sides and intentionally ignores the host tempo value while active. Generated FS-UAE configurations explicitly select PAL (`ntsc_mode = 0`).

At startup the player bypasses the Amiga's switchable analogue low-pass filter through CIA-A `/LED`, so the rendered highs are not hidden by the machine filter. Note retriggers stop and restart Paula DMA inside the same player tick with the required raster transitions; they no longer leave a complete PAL frame of silence between attacks.

The player targets **less than 20 raster lines**, with **30 lines as an absolute ceiling**. Musical quality takes priority over occasional excursions above the target. Target profiles, generated trace checkers and the top-level Makefile enforce the 30-line ceiling; even `--ignore-raster` cannot bypass it. Lower budgets can be requested for focused tuning.

Row events resolve instrument gain once after decoding the row. Simultaneous note/arpeggio attacks use a specialized fast path, and fixed four-channel output loops are expanded during export. DMA stops remain batched at row start, so event processing pays into Paula's settle window. Raster reads validate both halves across the PAL frame wrap, including on the 68000's 16-bit bus.

```bash
make ocs-smoke-trace
make ocs-project-trace PROJECT=/path/to/song.paulinche
make ocs-parity-fixtures
make ocs-parity PROJECT=/path/to/song.paulinche
```

State parity compares the complete post-tick period, volume, gate, glide, and
wavetable state. The standard parity workflow additionally checks the hard
30-line ceiling and reports excursions above the 20-line target as warnings.
The architecture, audio-capture method, resolved bugs, and current remaining
differences are documented in
[`Docs/ocs-host-playback-parity.md`](Docs/ocs-host-playback-parity.md).

## CompleteControl Integration

CompleteControl hardware support is treated as a first-class workflow surface, not a bolt-on controller. The app projects tracker state to the available displays, lamps, meters, and key lights, and receives semantic button, encoder, strip, key, and pad events. KOMPLETE KONTROL MK2 and MASCHINE MK3 share the same command and scene adapter; device-specific output is selected from the connected controller's capabilities.

Holding an already active PATTERN button opens the contextual pattern command
bar: duplicate, resize by 16 rows, clear with confirmation, rotate, and
transpose the whole pattern by octaves. Holding an already active SCENE button
in the arranger opens new, duplicate, linked reuse, clear with confirmation,
move, and delete-position commands. A press that first switches into PATTERN or
SCENE does not open the command bar; release and press again. Both layers keep
the current screens visible at half brightness beneath the 90-pixel F1-F8 bar.

The A-H group buttons select instruments 1-8 and immediately audition the
selected instrument at its root note; SHIFT+A-H provides the same feedback for
instruments 9-16. Selection previews use a dedicated monophonic voice, stop the
previous preview when browsing quickly, and never enter the recording path.

On MASCHINE MK3, PAD MODE switches between monophonic chromatic input and a
16-slot Drum Kit whose pads trigger instruments 1-16 at their root notes.
SHIFT+PAD MODE selects the less common polyphonic chromatic layout. Drum-Kit
pads idle in their instrument colors; hits brighten with strike velocity. In
chromatic layouts pads stay dark until they flash in the current instrument's
color. Recording writes the resolved note and instrument together.

For hardware-free surface testing, CompleteControl's single `KontrolSimulator`
executable can present either an S61 MK2 or MASCHINE MK3 through the normal
daemon protocol, so CornucopiaSoundSystem needs no simulator-specific client path:

```bash
cd ../CompleteControl
make run-simulator       # KONTROL S61 MK2
make run-mk3-simulator   # MASCHINE MK3
# Start the user-level daemon from the simulator's Daemon menu.

cd ../CornucopiaSoundSystem
KK_DAEMON_SOCKET=/tmp/kontrol-simulator-daemon.sock make run
```

Run one simulator profile at a time. Simultaneous KONTROL+MASCHINE endpoints
and the four-display composite workspace remain planned follow-up work.

The inspector shows separate Surface and MIDI activity rows. Event text stays readable and timestamps are right-aligned at the far right.

## License

Copyright (c) 2026 Dr. Michael Lauer.

From version 2.0 on, CornucopiaSoundSystem is free software: you can
redistribute it and/or modify it under the terms of the GNU General Public
License as published by the Free Software Foundation, either version 3 of the
License, or (at your option) any later version. It is distributed in the hope
that it will be useful, but WITHOUT ANY WARRANTY; without even the implied
warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See
[LICENSE](LICENSE) for the full text. Versions up to 1.1.0 were released under
the MIT License.

- The 6510 SID player, its program wrapper and its display
  (`Sources/PaulincheIO/Resources/SIDPlayer.asm`, `SIDStandalone.asm` and
  `SIDShowcase.asm`) become part of every exported C64 program. They are licensed under the MIT
  License printed in their headers, not under the GPL, so music exported with
  them stays its author's to license.
- The 68000 player that the OCS exporter writes into exported Amiga programs
  (the assembly templates in `Sources/PaulincheIO/OCSTestProjectExporter.swift`,
  written out as `asm/player.asm` and `asm/echo.asm`) is under the same MIT
  License for the same reason. The exported files carry the notice.
- `Sources/CResidfp/libresidfp` is libresidfp 1.3.0, the reSIDfp SID
  emulation by Dag Lem, Antti S. Lankila, Ken Händel and Leandro Nini,
  licensed under the GNU General Public License, version 2 or later. See
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

- The modules in `Examples/Modules` are compositions by the author. They may be
  redistributed unmodified for testing and demonstrating this project. Their
  samples come from the public Amiga sample disks of the time and remain the
  property of their respective creators.
- libxmp, FreeType and HarfBuzz are linked from the system installation and are
  not part of this repository.
- The Hippel importer (`Sources/PaulincheIO/Hippel*.swift`) ports the module
  layout and replay logic of NostalgicPlayer's Hippel player, Copyright (c)
  2023 Thomas Neumann, released under the MIT License.
- The TFMX importer (`Sources/PaulincheIO/TFMX*.swift`) and its test songs
  (`Tests/PaulincheIOTests/TFMXTestSongs.swift`) port TFMXreplay, Copyright (c)
  2026 James Chapman, released under the MIT License. Both notices are
  reproduced in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- Amiga is a trademark of its respective owner. Komplete Kontrol, MASCHINE and
  Native Instruments are trademarks of Native Instruments GmbH. They are used
  here only to describe compatibility. This project is not affiliated with or
  endorsed by either.
