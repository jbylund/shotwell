#!/bin/bash
# run-tieredbench.sh OUTDIR CANDIDATE...
#
# Builds tieredbench.vala once for each candidate TieredList and runs Gee.ArrayList and every
# candidate in the shotwell-bench:p8 image, interleaved: RUNS rounds (7), and in each round every
# size and, for each size, every subject in an order that turns by one from round to round.
# Then prints the medians (summarize-tieredbench.py).
#
# A CANDIDATE is NAME=SOURCE[,KEY=VALUE]...
#   SOURCE      a TieredList.vala, or a git ref whose src/TieredList.vala is taken
#   modes=a+b   the ways of adding a sorted batch to run (default base; see tiered.add_batch)
#   CONST=VALUE replaces `private const int CONST = ...` in the list (it has to be there)
#
# Environment: SIZES (0 1000 10000 50000 100000 1000000 4000000), RUNS (7), BENCH_GROUPS (all),
# TIERED_GROW_MAX (100000, the largest N grown from 0), IMAGE (shotwell-bench:p8).
#
# Every build and every round holds /tmp/shotwell-bench.lock, as flock(1) would.
#
#   run-tieredbench.sh /tmp/tb base=joe/sorted-list/tiered-vector new=../shotwell-tlopt/src/TieredList.vala
set -euo pipefail
out="$1"; shift
here="$(dirname "$(realpath "${BASH_SOURCE[0]}")")"
image="${IMAGE:-shotwell-bench:p8}"
sizes="${SIZES:-0 1000 10000 50000 100000 1000000 4000000}"
runs="${RUNS:-7}"
groups="${BENCH_GROUPS:-grow,batch,get,foreach,iter,ends,indexof}"
lock=/tmp/shotwell-bench.lock
mkdir -p "$out"
out="$(realpath "$out")"

locked() {
    if command -v flock > /dev/null; then
        flock "$lock" "$@"
    else
        /usr/bin/python3 -I -c 'import fcntl, subprocess, sys
f = open(sys.argv[1], "a")
fcntl.flock(f, fcntl.LOCK_EX)
sys.exit(subprocess.call(sys.argv[2:]))' "$lock" "$@"
    fi
}

sed 's/@NS@/array/g; s/@LIST@/Gee.ArrayList<Item>/g' "$here/tieredbench-suite.vala.in" > "$out/array-suite.vala"
sed 's/@NS@/tiered/g; s/@LIST@/TieredList<Item>/g' "$here/tieredbench-suite.vala.in" > "$out/tiered-suite.vala"
cp "$here/tieredbench.vala" "$out/"

subjects=()
first=""
for spec in "$@"; do
    name="${spec%%=*}"
    rest="${spec#*=}"
    IFS=, read -r -a parts <<< "$rest"
    source="${parts[0]}"
    dir="$out/build/$name"
    mkdir -p "$dir"
    if [ -f "$source" ]; then
        cp "$source" "$dir/TieredList.vala"
        echo "$name: $source" > "$dir/SOURCE"
    else
        git -C "$here" show "$source:src/TieredList.vala" > "$dir/TieredList.vala"
        echo "$name: $source $(git -C "$here" rev-parse --short "$source")" > "$dir/SOURCE"
    fi
    modes=base
    for kv in "${parts[@]:1}"; do
        key="${kv%%=*}"; value="${kv#*=}"
        if [ "$key" = modes ]; then
            modes="$value"
            continue
        fi
        grep -Eq "private const int $key = [0-9]+;" "$dir/TieredList.vala" || {
            echo "$name: no constant $key in the list" >&2; exit 1; }
        sed -E -i.orig "s/(private const int $key = )[0-9]+;/\1$value;/" "$dir/TieredList.vala"
        echo "  $key=$value" >> "$dir/SOURCE"
    done
    defines=""
    grep -q 'public int upper_bound(' "$dir/TieredList.vala" && defines+=" -D HAVE_UPPER_BOUND"
    grep -q 'public int\[\] upper_bounds(' "$dir/TieredList.vala" && defines+=" -D HAVE_CURSOR"
    grep -q 'public void insert_sorted(' "$dir/TieredList.vala" && defines+=" -D HAVE_INSERT_SORTED"
    locked docker run --rm -v "$out:/o" "$image" sh -c \
        "cd /o && valac --pkg gee-0.8 $defines -X -O2 -X -w -o build/$name/tieredbench tieredbench.vala array-suite.vala tiered-suite.vala build/$name/TieredList.vala"
    [ -n "$first" ] || { first="$name"; subjects+=("$name/array"); }
    IFS=+ read -r -a mode_list <<< "$modes"
    for mode in "${mode_list[@]}"; do
        if [ "$mode" = base ]; then subjects+=("$name/tiered"); else subjects+=("$name/tiered:$mode"); fi
    done
done

{
    echo "# $(date -u +%FT%TZ) image=$image runs=$runs sizes=$sizes groups=$groups"
    cat "$out"/build/*/SOURCE
} >> "$out/RUNS"

count=${#subjects[@]}
for round in $(seq 1 "$runs"); do
    script=""
    for n in $sizes; do
        for i in $(seq 0 $((count - 1))); do
            s="${subjects[$(( (i + round) % count ))]}"
            name="${s%%/*}"; subject="${s#*/}"
            label="$name"; [ "$subject" = array ] && label=array
            script+="TIERED_GROW_MAX=${TIERED_GROW_MAX:-100000} /o/build/$name/tieredbench $label $subject $n $groups >> /o/raw.tsv || exit 1;"
        done
    done
    echo "round $round of $runs: load $(uptime | sed 's/.*load averages*: //')" | tee -a "$out/RUNS"
    locked docker run --rm -v "$out:/o" "$image" sh -c "$script"
done

/usr/bin/python3 -I "$here/summarize-tieredbench.py" "$out/raw.tsv" | tee "$out/summary.txt"
