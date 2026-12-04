#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Compares what the observers of two imports saw (SHOTWELL_BENCHMARK_OBSERVERS=FILE, see BenchmarkImport.vala).
#
#   build-aux/bench/observers.py A B
#
# Each line of a record is the main loop's iteration, a kind and its fields, separated by tabs. Some of what an
# observer sees depends on how fast the workers are: how many sources one tick hands over, and so the to_follow
# values and the size of each addition to the collections, and when progress is signalled. For those the rules
# are checked in each record, and the numbers are printed side by side. What does not depend on the timing is
# compared: the sources of "imported" in their order, the failures in their order, and the end.
#
# The rules, in each record:
#   - in one iteration, every "imported" but the last has to_follow > 0, and at least as many follow it there;
#     the last has 0;
#   - the sources are added to the collections (in one iteration, photos and then videos: one flush) after they
#     are signalled: each flush has the sources signalled since the flush before it; it is in the iteration of the
#     last "imported" of the flush (the end of that tick) and has at least 10 of them (or any number once the
#     import is cancelled: "cancel", SHOTWELL_BENCHMARK_CANCEL_AFTER_MS), or it is the last flush and
#     comes in the iteration of "complete" (the end of the import, which can come after the last tick when the
#     last files are not imported);
#   - "complete" says that every source it reports imported is in its collection, and nothing is signalled or
#     added after it;
#   - progress: the total does not change, and the bytes done do not go down or above the total.
# The last line is SAME or DIFFERENT.
import statistics
import sys

FLUSH_MIN = 10


class Record:
    def __init__(self, path):
        self.path = path
        self.events = []
        for number, line in enumerate(open(path), 1):
            fields = line.rstrip("\n").split("\t")
            self.events.append((int(fields[0]), fields[1], fields[2:], number))
        self.imported = [(it, f[0], int(f[1])) for it, kind, f, _ in self.events if kind == "imported"]
        self.failed = [tuple(f) for _, kind, f, _ in self.events if kind == "failed"]
        self.fatal = [tuple(f) for _, kind, f, _ in self.events if kind == "fatal"]
        self.progress = [(it, int(f[0]), int(f[1])) for it, kind, f, _ in self.events if kind == "progress"]
        self.complete = [(it, int(f[0]), int(f[1]), n) for it, kind, f, n in self.events if kind == "complete"]
        self.flushes = self.read_flushes()
        self.problems = []
        self.check()

    # the additions to the collections, one flush for each run of "added" lines in one iteration with nothing
    # else between them: (iteration, line of its first "added", paths)
    def read_flushes(self):
        flushes = []
        previous = None
        for it, kind, fields, number in self.events:
            if kind == "item":
                flushes[-1][2].append(fields[0])
                continue
            if kind == "added" and not (previous == "added" and flushes[-1][0] == it):
                flushes.append((it, number, []))
            previous = kind
        return flushes

    def check(self):
        bad = self.problems.append
        # to_follow, by iteration
        by_tick = {}
        for it, path, to_follow in self.imported:
            by_tick.setdefault(it, []).append(to_follow)
        for it, values in by_tick.items():
            for i, value in enumerate(values):
                after = len(values) - i - 1
                if after == 0 and value != 0:
                    bad("iteration %d: the last imported of the tick has to_follow %d" % (it, value))
                if after > 0 and value < after:
                    bad("iteration %d: to_follow %d with %d more in the tick" % (it, value, after))
        # each flush has the sources since the one before it, in the iteration of the last of them
        import_lines = [(n, it, f[0]) for it, kind, f, n in self.events if kind == "imported"]
        end_iteration = self.complete[0][0] if len(self.complete) == 1 else None
        cancels = [n for _, kind, _, n in self.events if kind == "cancel"]
        cancel_line = cancels[0] if cancels else None
        start = 0
        for k, (it, line, paths) in enumerate(self.flushes):
            signalled = [p for n, i, p in import_lines if n < line][start:]
            start += len(signalled)
            last = k == len(self.flushes) - 1
            if sorted(signalled) != sorted(paths):
                bad("flush %d (line %d): %d sources added, %d signalled since the flush before"
                    % (k + 1, line, len(paths), len(signalled)))
            at_tick_end = bool(signalled) and [i for n, i, p in import_lines if n < line][-1] == it
            at_end = last and it == end_iteration
            if not at_tick_end and not at_end:
                bad("flush %d (line %d) is neither in the iteration of its last imported nor at the end"
                    % (k + 1, line))
            cancelled = cancel_line is not None and line > cancel_line
            if not at_end and not cancelled and len(paths) < FLUSH_MIN:
                bad("flush %d (line %d) has %d sources, fewer than %d, and is not at the end"
                    % (k + 1, line, len(paths), FLUSH_MIN))
        if start != len(self.imported):
            bad("%d sources signalled after the last flush" % (len(self.imported) - start))
        # the end
        if len(self.complete) != 1:
            bad("%d complete lines" % len(self.complete))
        else:
            it, imported, in_collection, number = self.complete[0]
            if imported != in_collection:
                bad("complete: %d imported, %d of them in their collection" % (imported, in_collection))
            if imported != len(self.imported):
                bad("complete: %d imported, %d imported signals" % (imported, len(self.imported)))
            later = [kind for _, kind, _, n in self.events if n > number and kind in ("imported", "added", "failed")]
            if later:
                bad("after complete: %s" % ", ".join(sorted(set(later))))
        # progress
        totals = sorted({total for _, _, total in self.progress})
        if len(totals) > 1:
            bad("progress: totals %s" % totals)
        done = [d for _, d, _ in self.progress]
        if any(b < a for a, b in zip(done, done[1:])):
            bad("progress: the bytes done go down")
        if self.progress and any(d > t for _, d, t in self.progress):
            bad("progress: above the total")

    def ticks(self):
        return len({it for it, _, _ in self.imported})

    def sizes(self):
        return [len(paths) for _, _, paths in self.flushes]


def spread(values):
    if not values:
        return "none"
    return "%d (min %d, median %g, max %d)" % (len(values), min(values), statistics.median(values), max(values))


def main():
    if len(sys.argv) != 3:
        sys.stderr.write("usage: observers.py A B\n")
        return 2
    a, b = Record(sys.argv[1]), Record(sys.argv[2])
    same = True
    for name, r in (("A", a), ("B", b)):
        print("%s: %s" % (name, r.path))
        for problem in r.problems:
            print("  RULE %s" % problem)
            same = False
        if not r.problems:
            print("  the rules hold")

    def compare(what, x, y):
        nonlocal same
        if x == y:
            print("same %s (%d)" % (what, len(x)))
        else:
            same = False
            print("DIFFERENT %s: A %d, B %d" % (what, len(x), len(y)))
            for i, (p, q) in enumerate(zip(x, y)):
                if p != q:
                    print("  first at %d: A %s, B %s" % (i + 1, p, q))
                    break

    compare("imported sources in order", [p for _, p, _ in a.imported], [p for _, p, _ in b.imported])
    compare("failures in order", a.failed, b.failed)
    compare("fatal errors", a.fatal, b.fatal)
    compare("complete", [c[1:3] for c in a.complete], [c[1:3] for c in b.complete])
    compare("progress totals", sorted({t for _, _, t in a.progress}), sorted({t for _, _, t in b.progress}))
    print("timing, A | B:")
    print("  ticks that signal imported: %d | %d" % (a.ticks(), b.ticks()))
    print("  flushes: %s | %s" % (spread(a.sizes()), spread(b.sizes())))
    print("  to_follow > 0: %d | %d" % (sum(1 for _, _, t in a.imported if t > 0),
                                         sum(1 for _, _, t in b.imported if t > 0)))
    print("  progress signals: %d | %d" % (len(a.progress), len(b.progress)))
    print("SAME" if same else "DIFFERENT")
    return 0 if same else 1


if __name__ == "__main__":
    sys.exit(main())
