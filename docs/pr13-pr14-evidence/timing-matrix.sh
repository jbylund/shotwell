#!/bin/bash
# Interleaved timings of master, #13 and #14 on the 99-shot set (builds d-master, d-13, d-14).
# Waits until the Mac is quiet: the 1-minute load average must be under MAX_LOAD (2.5) in
# QUIET_MINUTES (5) consecutive one-minute samples; gives up after GIVE_UP_MIN (75) minutes.
# Rounds: unthrottled x3, sd-uhs2 (250 MB/s) x2, sd-slow (40 MB/s) x2; the build order rotates
# every round. Before and after every run the load average is recorded in $OUT/load.csv.
#   docs/pr13-pr14-evidence/timing-matrix.sh OUTDIR     (run from the bench worktree)
set -uo pipefail
out="${1:?outdir}"; mkdir -p "$out/json"
bench="$PWD/build-aux/bench"
MAX_LOAD="${MAX_LOAD:-2.5}"; QUIET_MINUTES="${QUIET_MINUTES:-5}"; GIVE_UP_MIN="${GIVE_UP_MIN:-75}"
load1() { uptime | sed -E 's/.*load averages?: ([0-9.]+).*/\1/'; }
if [ "${SKIP_QUIET_WAIT:-0}" != 1 ]; then
    quiet=0; waited=0
    while [ "$quiet" -lt "$QUIET_MINUTES" ]; do
        l=$(load1)
        echo "$(date +%H:%M:%S) load $l quiet-streak $quiet" >> "$out/wait.log"
        if python3 -c "import sys; sys.exit(0 if float('$l') < float('$MAX_LOAD') else 1)"; then
            quiet=$((quiet + 1))
        else
            quiet=0
        fi
        [ "$quiet" -ge "$QUIET_MINUTES" ] && break
        sleep 60; waited=$((waited + 1))
        if [ "$waited" -ge "$GIVE_UP_MIN" ]; then
            echo "not quiet after $GIVE_UP_MIN minutes" | tee -a "$out/wait.log"; exit 3
        fi
    done
fi
builds=(d-master d-13 d-14)
plan="unthrottled unthrottled unthrottled sd-uhs2 sd-uhs2 sd-slow sd-slow"
r=0
for mode in $plan; do
    for k in 0 1 2; do
        b=${builds[$(( (k + r) % 3 ))]}
        echo "$(date +%H:%M:%S),$b,$mode,before,$(load1)" >> "$out/load.csv"
        "$bench/run.sh" --mode "$mode" --no-decode-bound --out "$out/json" "$b" > "$out/run-$r-$b-$mode.log" 2>&1
        echo "$(date +%H:%M:%S),$b,$mode,after,$(load1)" >> "$out/load.csv"
        echo "round $r $b $mode exit $?" | tee -a "$out/summary.txt"
    done
    r=$((r + 1))
done
