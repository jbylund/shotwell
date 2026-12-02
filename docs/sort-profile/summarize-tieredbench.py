"""Medians of the runs of tieredbench, one table for each measurement.

    summarize-tieredbench.py RAW.TSV [RAW.TSV...]

Each cell is the median of the runs, the spread of the runs ((largest - smallest) / median), and
the median against the median of Gee.ArrayList.  The checksums of the lists after the batches
have to agree between the subjects; a line says so if they do not.
"""
import statistics
import sys
from collections import defaultdict

ORDER = ["grow_batch", "batch", "remove_indexes", "get_seq", "get_rand", "foreach", "iterator",
         "insert_front", "remove_front", "insert_mid", "remove_mid", "insert_back", "remove_back",
         "index_of"]


def main(paths):
    values = defaultdict(list)
    units = {}
    subjects = []
    sizes = set()
    for path in paths:
        with open(path) as f:
            for line in f:
                label, subject, n, op, value, unit = line.rstrip("\n").split("\t")
                key = "array" if subject == "array" else (label if subject == "tiered" else f"{label}/{subject[7:]}")
                if key not in subjects:
                    subjects.append(key)
                n = int(n)
                sizes.add(n)
                values[(op, n, key)].append(float(value))
                units[op] = unit
    subjects = sorted(subjects, key=lambda s: (s != "array", subjects.index(s)))
    sizes = sorted(sizes)

    for n in sizes:
        sums = {s: set(values.get(("checksum", n, s), [])) for s in subjects}
        seen = {frozenset(v) for v in sums.values() if v}
        if len(seen) > 1:
            print(f"CHECKSUMS DIFFER at N={n}: {sums}")

    ops = [op for op in ORDER if op in units] + sorted(op for op in units if op not in ORDER and op != "checksum")
    for op in ops:
        print(f"\n{op} ({units[op]}; median, spread, against array)")
        print("N".rjust(9) + "".join(s.rjust(28) for s in subjects))
        for n in sizes:
            row = str(n).rjust(9)
            base = values.get((op, n, "array"))
            base_median = statistics.median(base) if base else None
            filled = False
            for s in subjects:
                v = values.get((op, n, s))
                if not v:
                    row += "-".rjust(28)
                    continue
                filled = True
                m = statistics.median(v)
                spread = (max(v) - min(v)) / m * 100 if m else 0
                ratio = f" x{m / base_median:.3f}" if base_median else ""
                row += f"{m:.3f} ±{spread:.0f}%{ratio} ({len(v)})".rjust(28)
            if filled:
                print(row)


if __name__ == "__main__":
    main(sys.argv[1:])
