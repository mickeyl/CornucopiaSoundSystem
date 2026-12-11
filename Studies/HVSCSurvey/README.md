# HVSC survey

The scripts behind `Docs/sid-hvsc-import-feasibility.md`. They read a local
copy of the High Voltage SID Collection and write counts; no tune, trace or
result is kept in this repository, and none must be added.

They were written for one survey and are kept so its numbers can be checked
or redone against a later HVSC release, not as product code.

Requirements: Python 3 with `py65` for the trace steps, and `sidid.cfg` from
the SIDId project for the player identification.

```bash
python3 hdrstats.py /path/to/C64Music                      # header statistics
python3 sididscan.py sidid.cfg /path/to/C64Music scan.json # player signatures per file
python3 sididsum.py scan.json                              # player families and shares
python3 mklists.py scan.json easy.json cia.json            # samples: easy tunes, timer-driven tunes
python3 trace.py trace easy.json trace.json                # model fit of the easy sample
python3 trace.py cia cia.json rates.json                   # call rates of the timer-driven tunes
```

`trace.py` runs each tune for 1,500 frames on a plain 6502 core without the
C64's interrupts and I/O. Tunes that fail there or stay silent are left out,
so the easy sample of 1,200 yields 1,099 results.

`soundimport.py` measures the sound import itself (Phase 10 of
`SID_TARGET_PLAN.md`): it runs `paulinche import-sid-sounds --json` over a
random sample of the whole collection and sums up how many of the calls the
imported instruments repeat register for register. It needs `vsid` from VICE
and a built command line tool, and prints shares only. Its `pitch study`
line answers one question about the instrument model: how many pitched calls
would be in tune with one constant offset per instrument, in pitch or in
frequency, per instrument or per instrument and voice.

```bash
swift build -c release --product paulinche
python3 soundimport.py /path/to/C64Music ../../.build/release/paulinche --tunes 200 --seconds 60 --seed 1
```
