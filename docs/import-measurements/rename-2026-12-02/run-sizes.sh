#!/bin/sh
# Inside shotwell-bench:p8: files of real sizes, not flushed, both ways of claiming the name, interleaved.
# jpeg: 4 MB masters, 400 files; pair and rawdev: 25 MB RAW files with a 4 MB second file, 100 files.
set -eu
cd /rb
mount | grep " /work " 
valac --pkg gio-2.0 --pkg posix -X -O2 -X -w -o /tmp/renamebench renamebench.vala
for round in 1 2 3; do
    for strategy in replace link; do
        for spec in "jpeg 400 4096 0" "pair 100 25600 4096" "rawdev 100 25600 4096"; do
            set -- $spec
            dir=/work/renamebench-$$-$round-$strategy-$1
            rm -rf "$dir"
            /tmp/renamebench "$dir" "$1" "$2" 0 "$strategy" "$3" "$4"
            rm -rf "$dir"
        done
    done
done
