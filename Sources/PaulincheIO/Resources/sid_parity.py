#!/usr/bin/env python3
"""Run the trace build of an exported SID project in x64sc and compare its
register writes with the host reference trace, write for write.

VICE's `dump` sound device logs one write per line: `<cycles since previous
write> <register> <value>`. The trace build ends every player call with a
marker on the unused registers $1e/$1f that carries the raw CIA timer value
of the call; the first marker times nothing and is the measurement overhead.

The calls also have to start one frame apart: a program around the player
that takes too long, like a display, would otherwise slow the song unseen.
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

MARKER_LOW, MARKER_HIGH = 0x1E, 0x1F
BOOT_CYCLES = 30_000_000
# The frame loop polls the raster register; one poll takes 9 cycles.
CADENCE_TOLERANCE = 18


@dataclass
class Write:
    cycle: int
    register: int
    value: int


@dataclass
class Call:
    writes: list[Write]
    raw_timer: int
    end_cycle: int


@dataclass
class ExpectedWrite:
    register: int
    value: int
    delay: int


@dataclass
class ExpectedCall:
    position: str
    writes: list[ExpectedWrite]


def fail(message: str) -> None:
    sys.exit(f"parity FAILED: {message}")


def read_reference(path: Path) -> list[ExpectedCall]:
    calls = []
    for line in path.read_text().splitlines():
        position, _, fields = line.partition(":")
        writes, delay = [], 0
        for field in fields.split():
            if field.startswith("+"):
                delay = int(field[1:])
                continue
            register, value = (int(part, 16) for part in field.split("="))
            writes.append(ExpectedWrite(register, value, delay))
            delay = 0
        calls.append(ExpectedCall(position.strip(), writes))
    return calls


def run_emulator(program: Path, dump: Path, calls: int, frame_cycles: int) -> None:
    emulator = shutil.which("x64sc")
    if not emulator:
        sys.exit("missing tool: x64sc (run `make sid-tools-install` in the Paulinche checkout)")
    dump.unlink(missing_ok=True)
    result = subprocess.run(
        [
            emulator, "-default", "-console", "-silent", "-pal", "-warp", "-debugcart",
            "-limitcycles", str(BOOT_CYCLES + (calls + 2) * frame_cycles),
            "-sounddev", "dump", "-soundarg", str(dump),
            "-autostartprgmode", "1", "-autostart", str(program),
        ],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=300 + calls // 20,
    )
    if result.returncode != 0:
        fail(f"x64sc exited with {result.returncode}: the program never reached its debug-cart exit")


def read_dump(path: Path) -> list[Call]:
    writes, cycle = [], 0
    for line in path.read_text().splitlines():
        delta, register, value = (int(field) for field in line.split())
        cycle += delta
        writes.append(Write(cycle, register, value))
    # Everything before the first marker belongs to the KERNAL's SID reset.
    first_marker = next((index for index, write in enumerate(writes) if write.register == MARKER_LOW), None)
    if first_marker is None:
        fail("the dump holds no trace marker")
    calls, pending = [], []
    for write in writes[first_marker:]:
        pending.append(write)
        if write.register != MARKER_HIGH:
            continue
        if len(pending) < 2 or pending[-2].register != MARKER_LOW:
            fail(f"malformed trace marker at cycle {write.cycle}")
        calls.append(Call(pending[:-2], (write.value << 8) | pending[-2].value, pending[-2].cycle))
        pending = []
    if pending:
        fail("the dump ends inside a player call")
    return calls


def describe(write: ExpectedWrite | Write | None) -> str:
    return "nothing" if write is None else f"${write.register:02x}=${write.value:02x}"


def compare(expected: list[ExpectedCall], traced: list[Call]) -> tuple[int, int]:
    if not traced or traced[0].writes:
        fail("the first marker must be the empty calibration call")
    calls = traced[1:]
    if len(calls) != len(expected):
        fail(f"reference has {len(expected)} calls, the player traced {len(calls)}")
    writes = gaps = 0
    for index, (reference, call) in enumerate(zip(expected, calls)):
        for position in range(max(len(reference.writes), len(call.writes))):
            want = reference.writes[position] if position < len(reference.writes) else None
            got = call.writes[position] if position < len(call.writes) else None
            if want is None or got is None or (want.register, want.value) != (got.register, got.value):
                fail(f"call {reference.position}, write {position}: "
                     f"reference {describe(want)}, player {describe(got)}")
            if want.delay:
                # A delay on the first write of a call has no earlier write
                # to measure from and is not something the contract emits.
                if position == 0:
                    fail(f"call {reference.position}: delay before the first write")
                gap = got.cycle - call.writes[position - 1].cycle
                if gap != want.delay:
                    fail(f"call {reference.position}, write {position}: "
                         f"gap is {gap} cycles, contract says {want.delay}")
                gaps += 1
        writes += len(call.writes)
    return writes, gaps


def check_cadence(expected: list[ExpectedCall], calls: list[Call], costs: list[int], frame_cycles: int) -> int:
    starts = [call.end_cycle - cost for call, cost in zip(calls, costs)]
    worst = 0
    for index in range(1, len(starts)):
        distance = starts[index] - starts[index - 1]
        deviation = abs(distance - frame_cycles)
        if deviation > CADENCE_TOLERANCE:
            fail(f"call {expected[index].position} starts {distance} cycles after the one before; "
                 f"a frame has {frame_cycles}")
        worst = max(worst, deviation)
    return worst


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--program", type=Path, required=True)
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--dump", type=Path, required=True)
    parser.add_argument("--frame-cycles", type=int, required=True)
    parser.add_argument("--soft-budget", type=int, required=True)
    parser.add_argument("--hard-budget", type=int, required=True)
    parser.add_argument("--estimated-worst", type=int, help="the exporter's estimate of the worst call, to report its error")
    arguments = parser.parse_args()

    expected = read_reference(arguments.reference)
    if not expected:
        fail("the reference trace is empty")
    run_emulator(arguments.program, arguments.dump, len(expected), arguments.frame_cycles)
    traced = read_dump(arguments.dump)
    writes, gaps = compare(expected, traced)

    overhead = 0xFFFF - traced[0].raw_timer
    costs = [0xFFFF - call.raw_timer - overhead for call in traced[1:]]
    worst = max(range(len(costs)), key=costs.__getitem__)
    mean = sum(costs) / len(costs)
    jitter = check_cadence(expected, traced[1:], costs, arguments.frame_cycles)
    summary = (f"calls={len(costs)} writes={writes} gaps={gaps} frame_jitter={jitter} "
               f"worst_cost={costs[worst]} at call {expected[worst].position!r} mean_cost={mean:.0f} "
               f"soft={arguments.soft_budget} hard={arguments.hard_budget}")
    if costs[worst] > arguments.hard_budget:
        fail(f"player call over the hard cycle budget: {summary}")
    over_soft = sum(1 for cost in costs if cost > arguments.soft_budget)
    note = f" over_soft_calls={over_soft}" if over_soft else ""
    if arguments.estimated_worst is not None:
        note += f" estimated_worst={arguments.estimated_worst} estimate_error={arguments.estimated_worst - costs[worst]:+d}"
    print(f"parity ok {summary}{note}")


if __name__ == "__main__":
    main()
