#!/bin/sh
# Inside shotwell-bench:p8, with the scratch dir at /rb and the work volume at /work.
# Builds renamebench and runs each mode at an empty library and at 100,000 photos (claim and rename
# over, empty files), 3 rounds,
# the modes interleaved. Each run gets a fresh directory on the work volume.
set -eu
cd /rb
valac --pkg gio-2.0 --pkg posix -X -O2 -X -w -o /tmp/renamebench renamebench.vala
for round in 1 2 3; do
    for prefill in 0 100000; do
        for mode in jpeg pair rawdev; do
            dir=/work/renamebench-$$-$round-$prefill-$mode
            rm -rf "$dir"
            /tmp/renamebench "$dir" "$mode" 3000 "$prefill" replace 0 0
            rm -rf "$dir"
        done
    done
done
