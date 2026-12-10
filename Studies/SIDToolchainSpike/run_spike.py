#!/usr/bin/env python3
"""Assemble the SID toolchain spike, run it headless in x64sc and verify the
register-write trace taken from VICE's `dump` sound device.

The dump format is one write per line: `<cycles since previous write>
<register> <value>`. Each player call ends with a two-write trace marker on
the unused registers $1e/$1f that carries the raw CIA timer value of the call.
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

PAL_CYCLES_PER_FRAME = 19_656
MARKER_LOW, MARKER_HIGH = 0x1E, 0x1F
RESTART_GAP_CYCLES = 300
FREQUENCY, PULSE = 0x1CD6, 0x0800
SUSTAIN = [(0, FREQUENCY & 0xFF), (1, FREQUENCY >> 8), (2, PULSE & 0xFF), (3, PULSE >> 8), (4, 0x41)]
EXPECTED_CALLS = (
    [[], [(0x18, 0x0F)]]
    + [[(5, 0x00), (6, 0x00), (4, 0x08)] + SUSTAIN[:4] + [(5, 0x09), (6, 0xA8), (4, 0x41)]]
    + [SUSTAIN] * 8
    + [[(4, 0x40)]] * 5
)


@dataclass
class Write:
    cycle: int
    register: int
    value: int


@dataclass
class Call:
    writes: list[Write]
    raw_timer: int


def tool(*names: str) -> str:
    for name in names:
        path = shutil.which(name)
        if path:
            return path
    sys.exit(f"missing tool: {' or '.join(names)} (run `make sid-tools-install`)")


def run(source: Path, build: Path) -> Path:
    build.mkdir(parents=True, exist_ok=True)
    program, dump = build / "spike.prg", build / "dump.txt"
    dump.unlink(missing_ok=True)
    subprocess.run(
        [tool("64tass", "tass64"), "--cbm-prg", "-a", "-q", "-o", str(program), "-L", str(build / "spike.lst"), str(source)],
        check=True,
    )
    emulator = subprocess.run(
        [
            tool("x64sc"), "-default", "-console", "-silent", "-pal", "-warp", "-debugcart",
            "-limitcycles", "30000000", "-sounddev", "dump", "-soundarg", str(dump),
            "-autostartprgmode", "1", "-autostart", str(program),
        ],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120,
    )
    if emulator.returncode != 0:
        sys.exit(f"x64sc exited with {emulator.returncode}: the program never reached its debug-cart exit")
    return dump


def parse(dump: Path) -> list[Call]:
    writes, cycle = [], 0
    for line in dump.read_text().splitlines():
        delta, register, value = (int(field) for field in line.split())
        cycle += delta
        writes.append(Write(cycle, register, value))
    # Everything before the first marker belongs to the KERNAL's SID reset.
    first_marker = next(index for index, write in enumerate(writes) if write.register == MARKER_LOW)
    calls, pending = [], []
    for write in writes[first_marker:]:
        pending.append(write)
        if write.register != MARKER_HIGH:
            continue
        low, high = pending[-2], pending[-1]
        if low.register != MARKER_LOW:
            sys.exit(f"malformed trace marker at cycle {write.cycle}")
        calls.append(Call(pending[:-2], (high.value << 8) | low.value))
        pending = []
    if pending:
        sys.exit("trace ends inside a player call")
    return calls


def verify(calls: list[Call]) -> None:
    if len(calls) != len(EXPECTED_CALLS):
        sys.exit(f"expected {len(EXPECTED_CALLS)} calls, traced {len(calls)}")
    overhead = 0xFFFF - calls[0].raw_timer
    costs = []
    for index, (call, expected) in enumerate(zip(calls, EXPECTED_CALLS)):
        actual = [(write.register, write.value) for write in call.writes]
        if actual != expected:
            sys.exit(f"call {index}: writes {actual} differ from expected {expected}")
        costs.append(0xFFFF - call.raw_timer - overhead)

    restart = calls[2].writes
    gap = restart[3].cycle - restart[2].cycle
    if gap != RESTART_GAP_CYCLES:
        sys.exit(f"hard-restart gap is {gap} cycles, contract says {RESTART_GAP_CYCLES}")

    starts = [call.writes[0].cycle for call in calls[3:11]]
    spans = [later - earlier for earlier, later in zip(starts, starts[1:])]
    mean_frame = sum(spans) / len(spans)
    print(f"trace ok calls={len(calls)} restart_gap={gap} restart_cost={costs[2]} "
          f"sustain_cost={costs[3]} overhead={overhead} mean_frame={mean_frame:.1f} "
          f"(PAL {PAL_CYCLES_PER_FRAME})")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--build-dir", type=Path, default=Path("/tmp/paulinche-sid-spike"))
    arguments = parser.parse_args()
    source = Path(__file__).resolve().parent / "spike.asm"
    verify(parse(run(source, arguments.build_dir)))


if __name__ == "__main__":
    main()
