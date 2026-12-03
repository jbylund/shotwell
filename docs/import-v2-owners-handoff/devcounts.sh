#!/bin/bash
# devcounts.sh BUILD OUT: one unthrottled run of each set x developer, then the counters
set -uo pipefail
build="$1"; out="$2"
cd ~/scratch/shotwell-owners
export SHOTWELL_BENCH_IMAGE=shotwell-bench:p8
mkdir -p "$out"
for set in raw600 rawjpeg600 s1-n99-pairs; do
  for dev in CAMERA EMBEDDED SHOTWELL; do
    d="$out/$set-$dev"; mkdir -p "$d"
    build-aux/bench/run.sh --mode unthrottled --no-decode-bound --developer "$dev" --set "$set" --out "$d" "$build" > "$d/log.txt" 2>&1
    echo "run $set $dev exit $?"
  done
done
python3 - "$out" <<'PY'
import json, sys, glob, os
out = sys.argv[1]
for d in sorted(glob.glob(out + "/*/")):
    files = [f for f in glob.glob(d + "*.json")]
    if not files:
        print(os.path.basename(d.rstrip("/")), "no json"); continue
    j = json.load(open(sorted(files)[-1]))
    def find(o, key, path=""):
        if isinstance(o, dict):
            for k, v in o.items():
                if key in k.lower():
                    yield path + "/" + k, v
                yield from find(v, key, path + "/" + k)
    gen = [(p, v.get("count") if isinstance(v, dict) else v) for p, v in find(j, "library_photo_generate_thumbnails")]
    rd = [(p, v.get("count") if isinstance(v, dict) else v) for p, v in find(j, "main_raw_development_read")]
    print(os.path.basename(d.rstrip("/")), j.get("default_raw_developer"), j.get("imported_files"), j.get("associated_files"), "wall", round(j.get("wall_s", 0), 2), "gen", gen, "mainread", rd)
PY
