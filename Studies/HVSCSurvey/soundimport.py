"""Run the sound import over a sample of the collection and sum up how well
the imported instruments repeat what the tunes wrote.

    python3 soundimport.py /path/to/C64Music /path/to/paulinche [--tunes 200] [--seconds 60] [--seed 1] [--list out.txt]

Prints shares only. Nothing of a tune is written anywhere but, with --list,
the paths that were sampled.
"""
import argparse, json, os, random, statistics, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

PARTS = ("whole", "voice", "control", "envelope", "pitch", "pulseWidth", "filter")


def run(arguments, path):
    try:
        result = subprocess.run(
            [arguments.tool, "import-sid-sounds", path, "--seconds", str(arguments.seconds), "--json"],
            capture_output=True, text=True, timeout=300,
        )
    except subprocess.TimeoutExpired:
        return path, None, "timeout"
    if result.returncode != 0:
        return path, None, result.stderr.strip().split("\n")[-1][:80]
    return path, json.loads(result.stdout), None


def share(part):
    return part["matching"] / part["compared"] if part["compared"] else None


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("collection")
    parser.add_argument("tool")
    parser.add_argument("--tunes", type=int, default=200)
    parser.add_argument("--seconds", type=int, default=60)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--list")
    parser.add_argument("--worst", type=int, default=0, help="print the paths of this many worst tunes")
    arguments = parser.parse_args()

    paths = sorted(
        os.path.join(folder, name)
        for folder, _, names in os.walk(arguments.collection)
        for name in names if name.endswith(".sid")
    )
    random.Random(arguments.seed).shuffle(paths)
    paths = paths[:arguments.tunes]
    if arguments.list:
        open(arguments.list, "w").write("\n".join(paths) + "\n")

    with ThreadPoolExecutor(max_workers=os.cpu_count()) as pool:
        results = list(pool.map(lambda path: run(arguments, path), paths))

    refusals = {}
    imported = []
    for path, summary, refusal in results:
        if summary is None:
            refusals[refusal] = refusals.get(refusal, 0) + 1
        elif summary["score"]["whole"]["compared"] >= 500:
            imported.append((path, summary))
        else:
            refusals["too few calls with a note"] = refusals.get("too few calls with a note", 0) + 1

    print(f"tunes {len(results)}, imported {len(imported)}")
    for refusal, count in sorted(refusals.items(), key=lambda item: -item[1]):
        print(f"  left out {count:4d}: {refusal}")
    if arguments.worst:
        for path, summary, refusal in results:
            if summary is None and "notOneCallPerFrame" not in refusal:
                print(f"  failed: {refusal!r} {path}")
    if not imported:
        return
    for part in PARTS:
        shares = [s for s in (share(summary["score"][part]) for _, summary in imported) if s is not None]
        deciles = statistics.quantiles(shares, n=10) if len(shares) >= 10 else []
        total = sum(summary["score"][part]["matching"] for _, summary in imported) / max(
            1, sum(summary["score"][part]["compared"] for _, summary in imported))
        print(
            f"{part:10s} tunes {len(shares):4d}  all calls {total:5.1%}  median {statistics.median(shares):5.1%}  "
            + (f"lowest tenth below {deciles[0]:5.1%}  " if deciles else "")
            + "  ".join(f">={limit:.0%}: {sum(1 for s in shares if s >= limit) / len(shares):4.0%}" for limit in (0.5, 0.8, 0.95))
        )
    misses = sum(s["score"]["pitch"]["compared"] - s["score"]["pitch"]["matching"] for _, s in imported)
    near = sum(s["score"]["pitchNearMisses"] for _, s in imported)
    print(f"pitch mismatches less than half a semitone off: {near / max(1, misses):.0%}")
    study = {}
    for _, summary in imported:
        for key, value in summary.get("pitchStudy", {}).items():
            study[key] = study.get(key, 0) + value
    if study.get("compared"):
        print("pitch study: " + "  ".join(
            f"{key} {value / study['compared']:.1%}" for key, value in study.items() if key != "compared"))
    sounds = [len(summary["sounds"]) for _, summary in imported]
    print(f"sounds per tune: median {statistics.median(sounds)}, most {max(sounds)}")
    worst = sorted(imported, key=lambda item: share(item[1]["score"]["whole"]))
    for path, summary in worst[:arguments.worst]:
        print(f"  {share(summary['score']['whole']):5.1%} {path}")


if __name__ == "__main__":
    main()
