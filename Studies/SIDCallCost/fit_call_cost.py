#!/usr/bin/env python3
"""Fits the weights of SIDCallCostEstimator to player calls measured in VICE.

Each argument is an exported SID test project whose `make parity` has run, given
as PROJECT.paulinche=EXPORT-DIRECTORY. The work counts come from
`paulinche sid-call-work`, the measured cycles from the export's VICE dump.
"""

from __future__ import annotations

import argparse
import importlib.util
import subprocess
import sys
from pathlib import Path

import numpy

TERMS = [
    "call", "rowStart", "plainCells", "effectCells", "sampleCell", "triggers", "hardRestartGap",
    "soundingVoices", "recomputedVoices", "pulseTables", "filterTable", "effectVoices",
    "arpeggios", "slides", "portamentos", "vibratos", "cellsAfterEffect", "effectNotes",
    "bentVoices", "bentOctaveShifts", "patternEnd",
]


def measured_costs(export: Path) -> list[int]:
    spec = importlib.util.spec_from_file_location("parity", export / "parity.py")
    parity = importlib.util.module_from_spec(spec)
    sys.modules["parity"] = parity
    spec.loader.exec_module(parity)
    calls = parity.read_dump(export / "build" / "dump.txt")
    # The first traced call is empty and measures the trace overhead alone.
    overhead = 0xFFFF - calls[0].raw_timer
    return [0xFFFF - call.raw_timer - overhead for call in calls[1:]]


def work_counts(cli: Path, project: Path, calls: int) -> list[list[int]]:
    output = subprocess.run([cli, "sid-call-work", project, str(calls)], check=True, capture_output=True, text=True).stdout
    return [[int(field) for field in line.split()] for line in output.splitlines()]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cli", type=Path, default=Path(".build/debug/paulinche"))
    parser.add_argument("--worst", type=int, default=0, help="list this many calls with the largest error either way")
    parser.add_argument("--leave-one-out", action="store_true", help="also estimate each song's worst call from a fit to the others")
    parser.add_argument("--pin", action="append", default=[], metavar="TERM=CYCLES",
                        help="keep a weight at this value instead of fitting it, for a term too few calls show")
    parser.add_argument("pairs", nargs="+", metavar="PROJECT=EXPORT")
    arguments = parser.parse_args()

    rows, costs, names = [], [], []
    for pair in arguments.pairs:
        project, _, export = pair.partition("=")
        measured = measured_costs(Path(export))
        work = work_counts(arguments.cli, Path(project), len(measured))
        if len(work) != len(measured):
            sys.exit(f"{project}: {len(work)} work lines for {len(measured)} measured calls")
        rows += work
        costs += measured
        names += [f"{Path(project).stem}#{index}" for index in range(len(measured))]

    matrix = numpy.array(rows, dtype=float)
    target = numpy.array(costs, dtype=float)
    pinned = {TERMS.index(term): float(cycles) for term, _, cycles in (pin.partition("=") for pin in arguments.pin)}
    free = [index for index in range(len(TERMS)) if index not in pinned]

    def fit(rows_mask: numpy.ndarray) -> numpy.ndarray:
        weights = numpy.zeros(len(TERMS))
        for index, cycles in pinned.items():
            weights[index] = cycles
        rest = target[rows_mask] - matrix[rows_mask] @ weights
        weights[free], *_ = numpy.linalg.lstsq(matrix[rows_mask][:, free], rest, rcond=None)
        return weights

    weights = fit(numpy.ones(len(costs), dtype=bool))
    residual = target - matrix @ weights

    print(f"calls={len(costs)}")
    for term, weight, uses in zip(TERMS, weights, matrix.sum(axis=0)):
        print(f"  {term:18s} {weight:9.2f}   seen {int(uses)}")
    print(f"residual: rms={numpy.sqrt((residual ** 2).mean()):.1f} worst_under={residual.max():.1f} worst_over={residual.min():.1f}")
    songs = [name.rpartition("#")[0] for name in names]
    for name in dict.fromkeys(songs):
        mask = numpy.array([n == name for n in songs])
        estimate = matrix[mask] @ weights
        print(f"  {name:28s} measured_worst={int(target[mask].max()):5d} estimated_worst={estimate.max():7.1f} "
              f"under={residual[mask].max():6.1f} over={residual[mask].min():7.1f}")
    if arguments.leave_one_out:
        print("leave one song out: the worst call of each song, estimated by a fit that never saw it")
        for name in dict.fromkeys(songs):
            held = numpy.array([n == name for n in songs])
            others = fit(~held)
            estimate = (matrix[held] @ others).max()
            print(f"  {name:28s} measured_worst={int(target[held].max()):5d} estimated_worst={estimate:7.1f} error={estimate - target[held].max():+7.1f}")
    if arguments.worst:
        order = numpy.argsort(residual)
        for index in list(order[:arguments.worst]) + list(order[-arguments.worst:]):
            print(f"  {names[index]:34s} measured={int(target[index]):5d} error={residual[index]:7.1f} work={' '.join(str(int(v)) for v in matrix[index])}")
    print("weights: [" + ", ".join(f"{weight:.2f}" for weight in weights) + "]")
    print(f"margin: {int(numpy.ceil(residual.max()))}")


if __name__ == "__main__":
    main()
