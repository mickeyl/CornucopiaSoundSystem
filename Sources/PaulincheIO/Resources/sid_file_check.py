#!/usr/bin/env python3
"""Play the .sid file of an exported SID project in vsid and compare what it
writes to the chip with the host reference trace.

A PSID (song without samples) must write the reference's registers and values
in the reference's order. An RSID (song with samples) must do the same for
every register but the volume register, which belongs to the sample voice
while a sample plays and is only counted.
"""

from __future__ import annotations

import argparse
import shutil
import struct
import subprocess
import sys
from pathlib import Path

import parity

HEADER_LENGTH = 0x7C
VOLUME = 0x18
BOOT_CYCLES = 3_000_000


def fail(message: str) -> None:
    sys.exit(f"sid file FAILED: {message}")


def read_header(data: bytes) -> dict:
    if len(data) < HEADER_LENGTH + 2:
        fail("the file is shorter than a header")
    magic, version, offset, load, init, play, songs, start, speed = struct.unpack(">4sHHHHHHHI", data[:0x16])
    flags, = struct.unpack(">H", data[0x76:0x78])
    text = lambda at: data[at:at + 32].split(b"\0")[0].decode("latin-1")
    return {
        "magic": magic.decode("ascii"), "version": version, "offset": offset, "load": load, "init": init,
        "play": play, "songs": songs, "start": start, "speed": speed, "flags": flags,
        "title": text(0x16), "author": text(0x36), "released": text(0x56),
        "data_load": struct.unpack("<H", data[offset:offset + 2])[0],
        "data_end": struct.unpack("<H", data[offset:offset + 2])[0] + len(data) - offset - 2,
    }


def check_header(header: dict) -> None:
    rsid = header["magic"] == "RSID"
    if header["magic"] not in ("PSID", "RSID"):
        fail(f"magic is {header['magic']!r}")
    if (header["version"], header["offset"], header["load"]) != (2, HEADER_LENGTH, 0):
        fail("version, data offset or load address field is not 2, $7c, 0")
    if (header["songs"], header["start"], header["speed"]) != (1, 1, 0):
        fail("songs, start song or speed is not 1, 1, 0")
    if not header["data_load"] <= header["init"] < header["data_end"]:
        fail(f"init ${header['init']:04x} lies outside the data")
    if rsid and header["play"] != 0:
        fail("an RSID names no play address")
    if not rsid and not header["data_load"] <= header["play"] < header["data_end"]:
        fail(f"play ${header['play']:04x} lies outside the data")
    if (header["flags"] >> 2) & 3 != 1:
        fail("the clock flag is not PAL")
    if (header["flags"] >> 4) & 3 not in (1, 2):
        fail("the header names no chip model")


def record(sid_file: Path, dump: Path, calls: int, frame_cycles: int) -> list[tuple[int, int]]:
    emulator = shutil.which("vsid")
    if not emulator:
        sys.exit("missing tool: vsid (it comes with VICE: brew install vice)")
    dump.unlink(missing_ok=True)
    subprocess.run(
        [
            emulator, "-default", "-console", "-silent", "-warp",
            "-limitcycles", str(BOOT_CYCLES + (calls + 2) * frame_cycles),
            "-sounddev", "dump", "-soundarg", str(dump), str(sid_file),
        ],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=300 + calls // 20,
    )
    if not dump.exists():
        fail("vsid wrote no register dump")
    writes = []
    for line in dump.read_text().splitlines():
        _, register, value = (int(field) for field in line.split())
        writes.append((register, value))
    return writes


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--sid-file", type=Path, required=True)
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--dump", type=Path, required=True)
    parser.add_argument("--frame-cycles", type=int, required=True)
    parser.add_argument("--calls", type=int, default=400, help="player calls to compare at most")
    arguments = parser.parse_args()

    header = read_header(arguments.sid_file.read_bytes())
    check_header(header)
    expected_calls, samples = parity.read_reference(arguments.reference)
    expected_calls = expected_calls[:arguments.calls]
    expected = [(write.register, write.value) for call in expected_calls for write in call.writes]
    writes = record(arguments.sid_file, arguments.dump, len(expected_calls), arguments.frame_cycles)

    # While a sample plays, the volume register is the sample voice's and
    # the frame player keeps its own write back: in an RSID that register is
    # counted, not compared.
    rsid = header["magic"] == "RSID"
    volume_writes = 0
    if rsid:
        expected = [write for write in expected if write[0] != VOLUME]
        volume_writes = sum(1 for register, _ in writes if register == VOLUME)
        writes = [write for write in writes if write[0] != VOLUME]

    # A player may set the chip up before it calls init: what counts starts
    # with the song's first write.
    position = 0
    for register, value in writes:
        if position == len(expected):
            break
        if (register, value) == expected[position]:
            position += 1
        elif position > 0:
            want = expected[position]
            fail(
                f"write {position}: reference ${want[0]:02x}=${want[1]:02x}, "
                f"file ${register:02x}=${value:02x}"
            )
    if position < len(expected):
        fail(f"only {position} of {len(expected)} reference writes were played")
    starts = sum(1 for call in expected_calls if call.sample_command and call.sample_command[0] == "start")
    if rsid and starts and volume_writes <= len(expected_calls):
        fail("the song starts samples, the file wrote none of their values")
    print(
        f"sid file ok {header['magic']} v{header['version']} "
        f"load=${header['data_load']:04x} end=${header['data_end']:04x} "
        f"init=${header['init']:04x} play=${header['play']:04x} "
        f"chip={'6581' if (header['flags'] >> 4) & 3 == 1 else '8580'} "
        f"title={header['title']!r} calls={len(expected_calls)} writes={len(expected)}"
        + (f" volume_writes={volume_writes}" if rsid else "")
    )


if __name__ == "__main__":
    main()
