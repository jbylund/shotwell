#!/bin/bash
# pairs.sh OUT N SPEC...: P8 (TEST_N files, default 12,000, of TEST_SET into a library of 100,000) on this Linux host:
# N runs of each spec, the order rotated each run, each under the bench lock. A spec is LABEL=BUILD or
# LABEL=BUILD:VAR=VALUE,VAR=VALUE (the variables go to the test import). REPO: the repository, for build-aux/bench
# and the scenario (docs/import-measurements). IMAGE (shotwell-bench:p8), PRIV (1: --privileged, for perf). Prints "@lanrun progress K/TOTAL" after each run.
set -u
out="$1"; n="$2"; shift 2; builds=("$@"); k=${#builds[@]}
REPO=${REPO:?}
mkdir -p "$out"; out=$(cd "$out" && pwd)
locked() { python3 -c 'import fcntl, subprocess, sys
f = open(sys.argv[1], "w")
fcntl.flock(f, fcntl.LOCK_EX)
sys.exit(subprocess.call(sys.argv[2:]))' /tmp/shotwell-bench.lock "$@"; }
echo "== load at start: $(uptime)"; done_runs=0
for i in $(seq 1 "$n"); do
    order=""; for j in $(seq 0 $((k - 1))); do order="$order ${builds[$(( (i + j) % k ))]}"; done
    for spec in $order; do
        b=${spec%%=*}; rest=${spec#*=}; build=${rest%%:*}; envs=(); [ "$rest" != "$build" ] && IFS=, read -ra kv <<< "${rest#*:}" && for e in "${kv[@]}"; do envs+=(-e "$e"); done
        echo "start $i $b $(date +%s.%N)"
        priv=(); [ "${PRIV:-0}" = 1 ] && priv=(--privileged)
        locked docker run --rm ${priv[@]+"${priv[@]}"} -e SEED=1 -e PAD=1 -e MONITOR=1 -e TEST_N=${TEST_N:-12000} -e TEST_SET=${TEST_SET:-lib60k-shuf} -v shotwell-bench-builds:/builds \
            -v shotwell-bench-corpus:/corpus:ro -v shotwell-bench-work:/work -v "$REPO/build-aux/bench":/bench:ro \
            -v "$REPO/docs/import-measurements":/scenario:ro -e PROBE_TEST=1 ${envs[@]+"${envs[@]}"} -v "$out":/out "${IMAGE:-shotwell-bench:p8}" \
            bash /scenario/p8.sh $build /out/$b-$i "100000" > "$out/$b-$i.log" 2>&1
        rc=$?; echo "end $i $b $(date +%s.%N)"; echo "run $i $b exit $rc ($(uptime | sed 's/.*load/load/'))"
        done_runs=$((done_runs + 1)); echo "@lanrun progress $done_runs/$((n * k))"
    done
done
python3 -I "$REPO/docs/import-measurements/pairs-summary.py" "$out" || echo "pairs-summary.py exit $?"
echo "== load at end: $(uptime)"
