#!/usr/bin/env python3
"""Run the trace build of an exported SID project in x64sc and compare its
register writes with the host reference trace, write for write.

VICE's `dump` sound device logs one write per line: `<cycles since previous
write> <register> <value>`. The trace build ends every player call with a
marker on the unused registers $1e/$1f that carries the raw CIA timer value
of the call; the first marker times nothing and is the measurement overhead.

The calls also have to start one frame apart: a program around the player
that takes too long, like a display, would otherwise slow the song unseen.

A song with samples has two writers on the volume register $18: the frame
player and the timer interrupt that clocks sample values out. The trace build
names every sample it starts, and every stop, on the unused register $1d.
From such a tag on the writes to $18 are the sample's, until it has played
through and handed the register back or the next tag comes. They are compared
with the sample's values and with the period of its note; the player's own
writes are compared as in any other song, except that its write to $18 is
missing while a sample has the register.
"""

from __future__ import annotations

import argparse
import bisect
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

MARKER_LOW, MARKER_HIGH = 0x1E, 0x1F
SAMPLE_TAG, VOLUME = 0x1D, 0x18
BOOT_CYCLES = 30_000_000
# The frame loop polls the raster register; one poll takes 9 cycles.
CADENCE_TOLERANCE = 18
# What a sample value costs the 6510: its two interrupt handlers take 51 and
# 55 cycles, and the one that ends a sample or wraps a loop a few more.
HANDLER_CYCLES = (51, 55)
HANDLER_SLACK = 40
# An interrupt waits for the instruction it falls into, and for a badline,
# which holds the 6510 for up to 43 cycles.
PERIOD_TOLERANCE = 56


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
    # A sample had the volume register at some time in the call.
    sample_held: bool = False


@dataclass
class ExpectedWrite:
    register: int
    value: int
    delay: int


@dataclass
class ExpectedCall:
    position: str
    writes: list[ExpectedWrite]
    # ("start", sample, period), ("stop",) or None.
    sample_command: tuple | None = None


@dataclass
class Sample:
    values: list[int]
    loop_start: int | None

    def value(self, index: int) -> int:
        if index < len(self.values) or self.loop_start is None:
            return self.values[index]
        return self.values[self.loop_start + (index - self.loop_start) % (len(self.values) - self.loop_start)]


@dataclass
class Stream:
    sample: int
    call: int
    start_cycle: int
    writes: list[Write]
    # True once the next tag ended it; a sample that plays through ends itself.
    cut: bool = False


def fail(message: str) -> None:
    sys.exit(f"parity FAILED: {message}")


def read_reference(path: Path) -> tuple[list[ExpectedCall], list[Sample]]:
    calls, samples = [], []
    for line in path.read_text().splitlines():
        if line.startswith("#sample"):
            _, _, ending, values = line.split()
            loop_start = int(ending.partition("=")[2]) if ending.startswith("loop=") else None
            samples.append(Sample([int(digit, 16) for digit in values], loop_start))
            continue
        position, _, fields = line.partition(":")
        writes, delay, command = [], 0, None
        for field in fields.split():
            if field.startswith("+"):
                delay = int(field[1:])
            elif field == "!stop":
                command = ("stop",)
            elif field.startswith("!start="):
                sample, period = (int(part) for part in field.partition("=")[2].split(","))
                command = ("start", sample, period)
            else:
                register, value = (int(part, 16) for part in field.split("="))
                writes.append(ExpectedWrite(register, value, delay))
                delay = 0
        calls.append(ExpectedCall(position.strip(), writes, command))
    return calls, samples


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
    # A sample value may fall between the two halves of a marker.
    calls, pending, low = [], [], None
    for write in writes[first_marker:]:
        if write.register == MARKER_LOW:
            if low is not None:
                fail(f"malformed trace marker at cycle {write.cycle}")
            low = write
        elif write.register == MARKER_HIGH:
            if low is None:
                fail(f"malformed trace marker at cycle {write.cycle}")
            calls.append(Call(pending, (write.value << 8) | low.value, low.cycle))
            pending, low = [], None
        else:
            pending.append(write)
    if low is not None or any(write.register != VOLUME for write in pending):
        fail("the dump ends inside a player call")
    return calls


def split_streams(calls: list[Call], samples: list[Sample]) -> list[Stream]:
    """Takes the sample tags and the sample values out of the calls' writes
    and returns them as streams; the calls keep the player's own writes."""
    streams: list[Stream] = []
    current: Stream | None = None
    for index, call in enumerate(calls):
        own = []
        call.sample_held = current is not None
        for write in call.writes:
            if write.register == SAMPLE_TAG:
                if current is not None:
                    current.cut = True
                    current = None
                if write.value:
                    if write.value > len(samples):
                        fail(f"the player starts sample {write.value - 1}, the reference has {len(samples)}")
                    current = Stream(write.value - 1, index, write.cycle, [])
                    streams.append(current)
                    call.sample_held = True
            elif write.register == VOLUME and current is not None:
                current.writes.append(write)
                sample = samples[current.sample]
                # The write after a one-shot's last value hands the register back.
                if sample.loop_start is None and len(current.writes) == len(sample.values) + 1:
                    current = None
            else:
                own.append(write)
        call.writes = own
    return streams


def describe(write: ExpectedWrite | Write | None) -> str:
    return "nothing" if write is None else f"${write.register:02x}=${write.value:02x}"


def compare(expected: list[ExpectedCall], calls: list[Call], stream_cycles: list[int]) -> tuple[int, int, int]:
    """Compares the player's own writes. `stream_cycles` are the cycles of all
    sample values, sorted; with none of them this is the plain comparison."""
    if len(calls) != len(expected):
        fail(f"reference has {len(expected)} calls, the player traced {len(calls)}")
    writes = gaps = longest_gap = 0
    for reference, call in zip(expected, calls):
        wanted = reference.writes
        # While a sample has the volume register the player leaves it alone.
        if call.sample_held and not any(write.register == VOLUME for write in call.writes):
            wanted = [write for write in wanted if write.register != VOLUME]
        for position in range(max(len(wanted), len(call.writes))):
            want = wanted[position] if position < len(wanted) else None
            got = call.writes[position] if position < len(call.writes) else None
            if want is None or got is None or (want.register, want.value) != (got.register, got.value):
                fail(f"call {reference.position}, write {position}: "
                     f"reference {describe(want)}, player {describe(got)}")
            if want.delay:
                # A delay on the first write of a call has no earlier write
                # to measure from and is not something the contract emits.
                if position == 0:
                    fail(f"call {reference.position}: delay before the first write")
                before = call.writes[position - 1].cycle
                gap = got.cycle - before
                # Every sample value that falls into the gap stretches it by
                # its interrupt handler.
                inside = bisect.bisect_left(stream_cycles, got.cycle) - bisect.bisect_right(stream_cycles, before)
                shortest = want.delay + inside * HANDLER_CYCLES[0]
                longest = want.delay + inside * HANDLER_CYCLES[1] + (HANDLER_SLACK if inside else 0)
                if not shortest <= gap <= longest:
                    fail(f"call {reference.position}, write {position}: gap is {gap} cycles, "
                         f"contract says {want.delay}" + (f" plus {inside} sample values" if inside else ""))
                gaps += 1
                longest_gap = max(longest_gap, gap)
        writes += len(call.writes)
    return writes, gaps, longest_gap


def compare_streams(expected: list[ExpectedCall], calls: list[Call], samples: list[Sample], streams: list[Stream]) -> tuple[int, int]:
    commands = [(index, call.sample_command) for index, call in enumerate(expected)
                if call.sample_command and call.sample_command[0] == "start"]
    if len(commands) != len(streams):
        fail(f"reference starts {len(commands)} samples, the player {len(streams)}")
    rest = expected[0].writes[-1].value & 0x0F
    values = late = 0
    for (index, (_, number, period)), stream in zip(commands, streams):
        where = f"sample {number} started in call {expected[index].position}"
        if (stream.call, stream.sample) != (index, number):
            fail(f"{where}: the player started sample {stream.sample} in call {expected[stream.call].position}")
        sample = samples[number]
        written = stream.writes
        ended = sample.loop_start is None and len(written) == len(sample.values) + 1
        if ended:
            if written[-1].value & 0x0F != rest:
                fail(f"{where}: ends on volume {written[-1].value & 0x0f}, the song's is {rest}")
            written = written[:-1]
        elif not stream.cut and stream is not streams[-1]:
            fail(f"{where}: neither played through nor stopped")
        for position, write in enumerate(written):
            if write.value & 0x0F != sample.value(position):
                fail(f"{where}, value {position}: reference {sample.value(position):x}, player {write.value & 0x0f:x}")
        cycles = [stream.start_cycle] + [write.cycle for write in stream.writes]
        late_here = 0
        for position in range(2, len(cycles)):
            index = position - 1
            distance = cycles[position] - cycles[position - 1]
            # The handler that ends a sample or wraps its loop is the longest.
            # A badline on top of it can take it past the next underflow, and
            # that value then comes a period late.
            if sample.loop_start is None:
                after_last = index == len(sample.values)
            else:
                after_last = index >= len(sample.values) and (index - sample.loop_start) % (len(sample.values) - sample.loop_start) == 0
            if after_last and abs(distance - 2 * period) <= PERIOD_TOLERANCE:
                late_here += 1
            elif abs(distance - period) > PERIOD_TOLERANCE:
                fail(f"{where}, value {index}: {distance} cycles after the one before, its note says {period}")
        if len(cycles) > 2:
            # A held-up interrupt moves one value, not the ones after it.
            mean = (cycles[-1] - cycles[1] - late_here * period) / (len(cycles) - 2)
            if abs(mean - period) > max(0.5, PERIOD_TOLERANCE / (len(cycles) - 2)):
                fail(f"{where}: one value every {mean:.2f} cycles, its note says {period}")
        values += len(written)
        late += late_here
    return values, late


def check_cadence(expected: list[ExpectedCall], calls: list[Call], costs: list[int], frame_cycles: int, tolerance: int) -> int:
    starts = [call.end_cycle - cost for call, cost in zip(calls, costs)]
    worst = 0
    for index in range(1, len(starts)):
        distance = starts[index] - starts[index - 1]
        deviation = abs(distance - frame_cycles)
        if deviation > tolerance:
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

    expected, samples = read_reference(arguments.reference)
    if not expected:
        fail("the reference trace is empty")
    run_emulator(arguments.program, arguments.dump, len(expected), arguments.frame_cycles)
    traced = read_dump(arguments.dump)
    if not traced or any(write.register != SAMPLE_TAG for write in traced[0].writes):
        fail("the first marker must be the empty calibration call")
    calls = traced[1:]
    streams = split_streams(calls, samples)
    stream_cycles = sorted(write.cycle for stream in streams for write in stream.writes)
    writes, gaps, longest_gap = compare(expected, calls, stream_cycles)
    values, late = compare_streams(expected, calls, samples, streams)

    overhead = 0xFFFF - traced[0].raw_timer
    elapsed = [0xFFFF - call.raw_timer - overhead for call in calls]
    # The timer runs on through the sample interrupts. What they took is not
    # the player's cost, and it is what the budgets are about.
    handler = sum(HANDLER_CYCLES) / 2
    costs = [
        round(cycles - handler * (bisect.bisect_right(stream_cycles, call.end_cycle)
                                  - bisect.bisect_left(stream_cycles, call.end_cycle - cycles)))
        for call, cycles in zip(calls, elapsed)
    ]
    worst = max(range(len(costs)), key=costs.__getitem__)
    mean = sum(costs) / len(costs)
    tolerance = CADENCE_TOLERANCE + (2 * (HANDLER_CYCLES[1] + HANDLER_SLACK) if streams else 0)
    jitter = check_cadence(expected, calls, elapsed, arguments.frame_cycles, tolerance)
    summary = (f"calls={len(costs)} writes={writes} gaps={gaps} frame_jitter={jitter} "
               f"worst_cost={costs[worst]} at call {expected[worst].position!r} mean_cost={mean:.0f} "
               f"soft={arguments.soft_budget} hard={arguments.hard_budget}")
    if streams:
        longest = max(range(len(elapsed)), key=elapsed.__getitem__)
        summary += (f" samples={len(streams)} sample_values={values} late_values={late} longest_gap={longest_gap} "
                    f"longest_call={elapsed[longest]} at call {expected[longest].position!r}")
    if costs[worst] > arguments.hard_budget:
        fail(f"player call over the hard cycle budget: {summary}")
    over_soft = sum(1 for cost in costs if cost > arguments.soft_budget)
    note = f" over_soft_calls={over_soft}" if over_soft else ""
    if arguments.estimated_worst is not None:
        note += f" estimated_worst={arguments.estimated_worst} estimate_error={arguments.estimated_worst - costs[worst]:+d}"
    print(f"parity ok {summary}{note}")


if __name__ == "__main__":
    main()
